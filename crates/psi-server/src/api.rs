use axum::{
    extract::{Path, Query, Request, State},
    http::{header, HeaderMap, StatusCode},
    middleware::Next,
    response::{
        sse::{Event as SseEvent, KeepAlive, Sse},
        IntoResponse, Redirect, Response,
    },
    routing::{delete, get, post},
    Json, Router,
};
use anyhow::Context;
use futures_util::StreamExt;
use serde::Deserialize;
use serde_json::{json, Value};
use std::{convert::Infallible, sync::Arc, time::Duration};
use tokio_stream::wrappers::BroadcastStream;
use tower_http::services::{ServeDir, ServeFile};

use crate::agent::Agent;
use crate::vault::Vault;
use psi_core::Config;

#[derive(Clone)]
pub struct AppState {
    pub agent: Arc<Agent>,
    pub cfg: Arc<Config>,
}

pub fn router(state: AppState) -> Router {
    let auth_cfg = state.cfg.clone();
    Router::new()
        .route("/api/health", get(health))
        .route("/api/state", get(get_state))
        .route("/api/task", post(create_task))
        .route("/api/command", post(execute_command))
        .route("/api/note", post(note))
        .route("/api/steer", post(steer))
        .route("/api/stop", post(stop))
        .route("/api/reset", post(reset))
        .route("/api/events", get(events))
        .route("/api/frame", get(frame))
        .route("/api/power", get(get_power).post(set_power))
        .route("/api/history", get(history))
        .route("/api/profile", get(profile))
        .route("/api/balance", get(balance))
        .route("/api/mail/accounts", get(mail_accounts))
        .route("/api/mail/accounts/{name}", delete(gmail_disconnect))
        .route("/api/oauth/gmail/start", get(gmail_start))
        .route("/api/oauth/gmail/callback", get(gmail_callback))
        .route("/api/desktop/frame", get(desktop_frame))
        .route("/api/desktop/input", post(desktop_input))
        .route("/api/me", get(me))
        .fallback_service(ServeDir::new("web").fallback(ServeFile::new("web/index.html")))
        .with_state(state)
        .layer(axum::middleware::from_fn_with_state(auth_cfg, auth))
}

async fn auth(State(cfg): State<Arc<Config>>, req: Request, next: Next) -> Response {
    let path = req.uri().path().to_string();
    if !path.starts_with("/api/")
        || path == "/api/health"
        || path == "/api/oauth/gmail/callback"
    {
        return next.run(req).await;
    }
    let Some(expected) = cfg.token.as_deref() else {
        return next.run(req).await;
    };

    let header_ok = req
        .headers()
        .get(header::AUTHORIZATION)
        .and_then(|v| v.to_str().ok())
        .and_then(|v| v.strip_prefix("Bearer "))
        .map(|t| t == expected)
        .unwrap_or(false);

    let query_ok = req
        .uri()
        .query()
        .map(|q| {
            q.split('&')
                .any(|kv| kv.strip_prefix("token=").map(|t| t == expected).unwrap_or(false))
        })
        .unwrap_or(false);

    if header_ok || query_ok {
        next.run(req).await
    } else {
        (StatusCode::UNAUTHORIZED, Json(json!({ "error": "unauthorized" }))).into_response()
    }
}

async fn health() -> Json<Value> {
    Json(json!({ "ok": true }))
}

async fn get_state(State(app): State<AppState>) -> Json<Value> {
    let status = *app.agent.status.read().await;
    let task = app.agent.task.read().await.clone();
    let url = app.agent.last_url.read().await.clone();
    let title = app.agent.last_title.read().await.clone();
    Json(json!({
        "status": status.as_str(),
        "task": task,
        "url": url,
        "title": title,
        "model": app.cfg.model,
        "mock": app.cfg.mock || app.agent.llm.is_none(),
        "last_activity_unix": app.agent.last_activity(),
    }))
}

#[derive(Deserialize)]
struct PowerBody {
    keep_awake: bool,
}

fn read_keep_awake(path: &std::path::Path) -> bool {
    std::fs::read_to_string(path)
        .map(|s| s.trim() == "1")
        .unwrap_or(false)
}

async fn get_power(State(app): State<AppState>) -> Json<Value> {
    let now = chrono::Local::now();
    let hour = chrono::Timelike::hour(&now);
    Json(json!({
        "keep_awake": read_keep_awake(&app.cfg.power_file),
        "in_window": hour >= app.cfg.schedule_start && hour < app.cfg.schedule_end,
        "schedule_start": app.cfg.schedule_start,
        "schedule_end": app.cfg.schedule_end,
        "idle_suspend_secs": app.cfg.idle_suspend_secs,
        "local_time": now.to_rfc3339(),
        "last_activity_unix": app.agent.last_activity(),
        "status": app.agent.status.read().await.as_str(),
    }))
}

async fn set_power(State(app): State<AppState>, Json(body): Json<PowerBody>) -> Json<Value> {
    let _ = body.keep_awake;
    // Keep-awake is intentionally disabled: the box must park after 5 minutes
    // without a task. The endpoint stays for compatibility but cannot pin it.
    let result = std::fs::write(&app.cfg.power_file, "0");
    Json(json!({
        "ok": result.is_ok(),
        "keep_awake": false,
        "message": "keep-awake is disabled; the VM suspends 5 minutes after the last task",
        "error": result.err().map(|e| e.to_string()),
    }))
}

#[derive(Deserialize)]
struct TextBody {
    text: String,
}

async fn create_task(State(app): State<AppState>, Json(body): Json<TextBody>) -> Response {
    let text = body.text.trim().to_string();
    if text.is_empty() {
        return (StatusCode::BAD_REQUEST, Json(json!({ "error": "empty task" }))).into_response();
    }
    match app.agent.submit(text).await {
        Ok(()) => (StatusCode::ACCEPTED, Json(json!({ "ok": true }))).into_response(),
        Err(e) => (StatusCode::CONFLICT, Json(json!({ "error": e }))).into_response(),
    }
}

async fn execute_command(State(app): State<AppState>, Json(body): Json<TextBody>) -> Response {
    let text = body.text.trim().to_string();
    if text.is_empty() {
        return (StatusCode::BAD_REQUEST, Json(json!({ "ok": false, "error": "empty command" }))).into_response();
    }
    if app.agent.is_busy().await {
        return (StatusCode::CONFLICT, Json(json!({ "ok": false, "error": "busy" }))).into_response();
    }
    let _ = app.agent.browser.ensure_healthy().await;
    match app.agent.fast_command(&text).await {
        Ok(Some(result)) => (StatusCode::OK, Json(json!({ "ok": true, "result": result }))).into_response(),
        Ok(None) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": "not a deterministic browser command" })),
        )
            .into_response(),
        Err(e) => (
            StatusCode::BAD_GATEWAY,
            Json(json!({ "ok": false, "error": format!("{e:#}") })),
        )
            .into_response(),
    }
}

async fn note(State(app): State<AppState>, Json(body): Json<TextBody>) -> Response {
    let text = body.text.trim().to_string();
    if text.is_empty() {
        return (StatusCode::BAD_REQUEST, Json(json!({ "error": "empty note" }))).into_response();
    }
    app.agent.note(&text).await;
    (StatusCode::OK, Json(json!({ "ok": true }))).into_response()
}

async fn steer(State(app): State<AppState>, Json(body): Json<TextBody>) -> Response {
    let text = body.text.trim().to_string();
    if text.is_empty() {
        return (StatusCode::BAD_REQUEST, Json(json!({ "error": "empty" }))).into_response();
    }
    app.agent.steer(text).await;
    (StatusCode::ACCEPTED, Json(json!({ "ok": true }))).into_response()
}

async fn stop(State(app): State<AppState>) -> Response {
    app.agent.request_stop();
    (StatusCode::ACCEPTED, Json(json!({ "ok": true }))).into_response()
}

async fn profile(State(app): State<AppState>) -> Json<Value> {
    Json(app.agent.profile_json())
}

async fn balance(State(app): State<AppState>) -> Response {
    let Some(key) = app.cfg.api_key.clone() else {
        return (StatusCode::SERVICE_UNAVAILABLE, Json(json!({
            "ok": false,
            "error": "DeepSeek API key is not configured on the VM."
        }))).into_response();
    };
    let url = format!("{}/user/balance", app.cfg.base_url.trim_end_matches('/'));
    let client = reqwest::Client::builder()
        .timeout(Duration::from_secs(12))
        .build()
        .unwrap_or_default();
    match client.get(url).bearer_auth(key).send().await {
        Ok(resp) => {
            let status = resp.status();
            let body: Value = resp.json().await.unwrap_or(Value::Null);
            if status.is_success() {
                (StatusCode::OK, Json(json!({ "ok": true, "balance": body }))).into_response()
            } else {
                (StatusCode::BAD_GATEWAY, Json(json!({
                    "ok": false,
                    "error": "DeepSeek balance request failed",
                    "status": status.as_u16()
                }))).into_response()
            }
        }
        Err(_) => (StatusCode::BAD_GATEWAY, Json(json!({
            "ok": false,
            "error": "Could not reach DeepSeek."
        }))).into_response(),
    }
}

async fn mail_accounts(State(_app): State<AppState>) -> Response {
    let vault = Vault::new();
    match crate::google::list_accounts(&vault).await {
        Ok(accounts) => Json(json!({
            "ok": true,
            "accounts": accounts.into_iter().map(|a| json!({
                "name": a.name,
                "email": a.email,
                "sub": a.sub,
                "service": "Gmail",
                "connected_at": a.connected_at,
                "needs_reconnect": a.needs_reconnect,
            })).collect::<Vec<_>>()
        })).into_response(),
        Err(_) => (StatusCode::BAD_GATEWAY, Json(json!({
            "ok": false, "error": "Could not read connected Gmail accounts."
        }))).into_response(),
    }
}

async fn gmail_disconnect(State(_app): State<AppState>, Path(name): Path<String>) -> Response {
    if !name.starts_with("psi-gmail-oauth-") {
        return (StatusCode::BAD_REQUEST, Json(json!({ "ok": false, "error": "Invalid account." }))).into_response();
    }
    let vault = Vault::new();
    match crate::google::revoke(&vault, &name).await {
        Ok(()) => Json(json!({ "ok": true })).into_response(),
        Err(e) => {
            tracing::warn!("gmail disconnect failed: {e:#}");
            (StatusCode::BAD_GATEWAY, Json(json!({ "ok": false, "error": "Disconnect failed." }))).into_response()
        }
    }
}

fn oauth_redirect(return_to: &str, status: &str, email: Option<&str>, reason: Option<&str>) -> Response {
    let mut url = format!("{}?status={}", return_to, urlencoding::encode(status));
    if let Some(email) = email.filter(|s| !s.is_empty()) {
        url.push_str(&format!("&email={}", urlencoding::encode(email)));
    }
    if let Some(reason) = reason.filter(|s| !s.is_empty()) {
        url.push_str(&format!("&reason={}", urlencoding::encode(reason)));
    }
    Redirect::temporary(&url).into_response()
}

#[derive(Deserialize)]
struct StartQuery {
    login_hint: Option<String>,
}

async fn gmail_start(State(app): State<AppState>, headers: HeaderMap, Query(q): Query<StartQuery>) -> Response {
    let vault = Vault::new();
    let client = match crate::google::oauth_client(&vault).await {
        Ok(client) => client,
        Err(e) => {
            tracing::warn!("gmail oauth config missing: {e:#}");
            return (StatusCode::SERVICE_UNAVAILABLE, Json(json!({
                "ok": false,
                "error": "Google OAuth is not configured yet."
            }))).into_response();
        }
    };
    // Keep the VM up while the user is in Google's consent screen.
    let _ = std::fs::write(app.cfg.data_dir.join("oauth_until"), format!("{}", chrono::Utc::now().timestamp() + 600));
    app.agent.touch();
    let (state, verifier) = crate::oauth::new_state("psi://oauth/gmail");
    let auth_url = crate::oauth::authorization_url(&client.client_id, &client.redirect_uri, &state, &verifier, q.login_hint.as_deref());
    let wants_json = headers.get("accept").and_then(|v| v.to_str().ok()).map(|s| s.contains("application/json")).unwrap_or(false);
    if wants_json {
        Json(json!({ "ok": true, "auth_url": auth_url })).into_response()
    } else {
        Redirect::temporary(&auth_url).into_response()
    }
}

#[derive(Deserialize)]
struct OAuthCallbackQuery {
    code: Option<String>,
    state: Option<String>,
    error: Option<String>,
}

async fn gmail_callback(State(app): State<AppState>, Query(q): Query<OAuthCallbackQuery>) -> Response {
    let _ = std::fs::remove_file(app.cfg.data_dir.join("oauth_until"));
    app.agent.touch();
    let Some(pending) = q.state.as_deref().and_then(crate::oauth::take_state) else {
        return oauth_redirect("psi://oauth/gmail", "error", None, Some("invalid_state"));
    };
    let return_to = pending.return_to;
    if let Some(error) = q.error {
        return oauth_redirect(&return_to, "error", None, Some(&error));
    }
    let Some(code) = q.code.filter(|s| !s.is_empty()) else {
        return oauth_redirect(&return_to, "error", None, Some("missing_code"));
    };
    let vault = Vault::new();
    let client = match crate::google::oauth_client(&vault).await {
        Ok(client) => client,
        Err(_) => return oauth_redirect(&return_to, "error", None, Some("oauth_not_configured")),
    };
    let token = match crate::oauth::exchange_code(&client.client_id, &client.client_secret, &client.redirect_uri, &code, &pending.verifier).await {
        Ok(t) => t,
        Err(e) => {
            tracing::warn!("gmail oauth token exchange failed: {e:#}");
            return oauth_redirect(&return_to, "error", None, Some("token_exchange_failed"));
        }
    };
    let Some(id_token) = token["id_token"].as_str().filter(|s| !s.is_empty()) else {
        return oauth_redirect(&return_to, "error", None, Some("missing_id_token"));
    };
    let claims = match crate::oauth::verify_id_token(id_token, &client.client_id).await {
        Ok(claims) => claims,
        Err(e) => {
            tracing::warn!("gmail oauth id_token failed: {e:#}");
            return oauth_redirect(&return_to, "error", None, Some("invalid_id_token"));
        }
    };
    let scope = token["scope"].as_str().unwrap_or("");
    if !scope.contains("gmail.readonly") || !scope.contains("gmail.send") {
        return oauth_redirect(&return_to, "error", Some(&claims.email), Some("missing_scopes"));
    }
    let Some(access_token) = token["access_token"].as_str().filter(|s| !s.is_empty()) else {
        return oauth_redirect(&return_to, "error", None, Some("missing_access_token"));
    };
    let name = crate::google::account_name(&claims.sub);
    let mut refresh = token["refresh_token"].as_str().unwrap_or("").to_string();
    if refresh.is_empty() {
        refresh = crate::google::existing_refresh(&vault, &name).await.unwrap_or_default();
    }
    if refresh.is_empty() {
        return oauth_redirect(&return_to, "error", Some(&claims.email), Some("missing_refresh_token"));
    }
    let expires_in = token["expires_in"].as_u64().unwrap_or(3600);
    match crate::google::store_new(&vault, &claims.email, &claims.sub, access_token, Some(&refresh), expires_in, scope).await {
        Ok(_) => {
            tracing::info!("gmail oauth connected: {}", claims.email);
            oauth_redirect(&return_to, "success", Some(&claims.email), None)
        }
        Err(e) => {
            tracing::error!("gmail oauth token store failed: {e:#}");
            oauth_redirect(&return_to, "error", None, Some("store_failed"))
        }
    }
}

async fn history(State(app): State<AppState>) -> Json<Value> {
    Json(json!({ "messages": app.agent.history_json().await }))
}

#[derive(Deserialize)]
struct FrameQuery {
    w: Option<u32>,
}

async fn desktop_frame(Query(q): Query<FrameQuery>) -> Response {
    match crate::desktop::frame(q.w.unwrap_or(960)).await {
        Ok(bytes) => (
            [
                (header::CONTENT_TYPE, "image/jpeg"),
                (header::CACHE_CONTROL, "no-store"),
            ],
            bytes,
        )
            .into_response(),
        Err(e) => {
            tracing::warn!("desktop frame failed: {e:#}");
            StatusCode::NO_CONTENT.into_response()
        }
    }
}

async fn desktop_input(Json(event): Json<Value>) -> Response {
    match crate::desktop::input(&event).await {
        Ok(()) => (StatusCode::OK, Json(json!({ "ok": true }))).into_response(),
        Err(e) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "ok": false, "error": format!("{e:#}") })),
        )
            .into_response(),
    }
}

async fn me(headers: HeaderMap) -> Json<Value> {
    let email = headers
        .get("cf-access-authenticated-user-email")
        .and_then(|v| v.to_str().ok())
        .unwrap_or("");
    Json(json!({ "email": email }))
}

async fn reset(State(app): State<AppState>) -> Response {
    app.agent.clear_history().await;
    app.agent.steer.lock().await.clear();
    app.agent.request_stop();
    let _ = app.agent.browser.navigate("about:blank").await;
    *app.agent.last_url.write().await = None;
    *app.agent.last_title.write().await = None;
    (StatusCode::ACCEPTED, Json(json!({ "ok": true }))).into_response()
}

#[derive(Deserialize)]
struct ReplayQuery {
    replay: Option<String>,
}

async fn events(State(app): State<AppState>, Query(q): Query<ReplayQuery>) -> Response {
    let rx = app.agent.tx.subscribe();
    let live = BroadcastStream::new(rx).filter_map(|result| async move {
        let event = result.ok()?;
        Some(Ok::<SseEvent, Infallible>(sse(event)))
    });
    let backlog = if q.replay.as_deref() == Some("0") {
        Vec::new()
    } else {
        app.agent.recent_events()
    };
    let replay = futures_util::stream::iter(backlog.into_iter().map(|e| Ok::<SseEvent, Infallible>(sse(e))));
    let stream = replay.chain(live);
    let mut response = Sse::new(stream)
        .keep_alive(KeepAlive::new().interval(Duration::from_secs(15)).text("ping"))
        .into_response();
    // Cloudflare and other proxies must not buffer the token stream.
    response
        .headers_mut()
        .insert("x-accel-buffering", header::HeaderValue::from_static("no"));
    response
        .headers_mut()
        .insert(header::CACHE_CONTROL, header::HeaderValue::from_static("no-cache"));
    response
}

async fn frame(State(app): State<AppState>) -> Response {
    match app.agent.browser.screenshot().await {
        Ok(bytes) => (
            [
                (header::CONTENT_TYPE, "image/jpeg"),
                (header::CACHE_CONTROL, "no-store"),
            ],
            bytes,
        )
            .into_response(),
        Err(_) => StatusCode::NO_CONTENT.into_response(),
    }
}

fn sse(event: psi_core::Event) -> SseEvent {
    SseEvent::default().event(event.name()).data(event.data().to_string())
}
