use anyhow::{bail, Context, Result};
use axum::{
    extract::{Path, State},
    http::{HeaderMap, StatusCode},
    response::{IntoResponse, Response},
    routing::{delete, get, post},
    Json, Router,
};
use base64::Engine;
use serde::Deserialize;
use serde_json::{json, Value};
use std::sync::Arc;
use std::time::Duration;

struct Cfg {
    project: String,
    zone: String,
    instance: String,
    token: String,
    scheduler_location: String,
    self_url: String,
    public_base: String,
    cf_id: String,
    cf_secret: String,
}

struct App {
    cfg: Cfg,
    http: reqwest::Client,
}

#[tokio::main]
async fn main() -> Result<()> {
    tracing_subscriber::fmt()
        .with_env_filter(
            std::env::var("RUST_LOG").unwrap_or_else(|_| "info,psi_control=debug".into()),
        )
        .with_target(false)
        .compact()
        .init();

    let cfg = Cfg {
        project: env("PROJECT")?,
        zone: env("ZONE")?,
        instance: env("INSTANCE")?,
        token: env("CONTROL_TOKEN")?,
        scheduler_location: env_or("SCHEDULER_LOCATION", "us-west1"),
        self_url: env_or("SELF_URL", ""),
        public_base: env_or("PUBLIC_BASE", "https://psi.example.com"),
        cf_id: env_or("CF_ACCESS_CLIENT_ID", ""),
        cf_secret: env_or("CF_ACCESS_CLIENT_SECRET", ""),
    };
    let http = reqwest::Client::builder()
        .timeout(Duration::from_secs(20))
        .build()?;
    let app = Arc::new(App { cfg, http });

    let router = Router::new()
        .route("/healthz", get(|| async { Json(json!({ "ok": true })) }))
        .route("/status", get(status))
        .route("/wake", post(wake))
        .route("/sleep", post(sleep))
        .route("/schedules", get(list_schedules).post(create_schedule))
        .route("/schedules/{id}", delete(delete_schedule))
        .route("/schedules/{id}/append", post(append_schedule))
        .route("/run-task", post(run_task))
        .with_state(app);

    let port = std::env::var("PORT").unwrap_or_else(|_| "8080".into());
    let listener = tokio::net::TcpListener::bind(format!("0.0.0.0:{port}")).await?;
    tracing::info!("psi-control listening on :{port}");
    axum::serve(listener, router).await?;
    Ok(())
}

fn env(key: &str) -> Result<String> {
    std::env::var(key).with_context(|| format!("{key} is required"))
}

fn env_or(key: &str, default: &str) -> String {
    std::env::var(key).unwrap_or_else(|_| default.to_string())
}

fn authorized(app: &App, headers: &HeaderMap) -> bool {
    headers
        .get("authorization")
        .and_then(|v| v.to_str().ok())
        .map(|v| v == format!("Bearer {}", app.cfg.token))
        .unwrap_or(false)
}

async fn status(State(app): State<Arc<App>>, headers: HeaderMap) -> Response {
    if !authorized(&app, &headers) {
        return unauthorized();
    }
    match vm_status(&app).await {
        Ok(status) => Json(json!({ "ok": true, "status": status })).into_response(),
        Err(e) => bad_gateway(&e),
    }
}

async fn wake(State(app): State<Arc<App>>, headers: HeaderMap) -> Response {
    if !authorized(&app, &headers) {
        return unauthorized();
    }
    let current = match vm_status(&app).await {
        Ok(s) => s,
        Err(e) => return bad_gateway(&e),
    };
    let action = match current.as_str() {
        "RUNNING" | "STARTING" | "RESUMING" | "PROVISIONING" | "STAGING" | "SUSPENDING" => None,
        "SUSPENDED" => Some("resume"),
        "TERMINATED" | "STOPPED" | "STOPPING" => Some("start"),
        other => {
            tracing::warn!("unexpected instance status {other}; not acting");
            None
        }
    };
    if let Some(action) = action {
        if let Err(e) = vm_action(&app, action).await {
            return bad_gateway(&e);
        }
    }
    let eta = match action {
        Some("resume") => 20,
        Some("start") => 60,
        _ => 0,
    };
    Json(json!({ "ok": true, "status": current, "action": action, "eta_seconds": eta }))
        .into_response()
}

async fn sleep(State(app): State<Arc<App>>, headers: HeaderMap) -> Response {
    if !authorized(&app, &headers) {
        return unauthorized();
    }
    let current = match vm_status(&app).await {
        Ok(s) => s,
        Err(e) => return bad_gateway(&e),
    };
    if current == "RUNNING" {
        if let Err(e) = vm_action(&app, "suspend").await {
            return bad_gateway(&e);
        }
    }
    Json(json!({ "ok": true, "status": current, "action": "suspend" })).into_response()
}

// ---------------- schedules ----------------

#[derive(Deserialize)]
struct ScheduleReq {
    task: String,
    kind: String,
    time: String,
    #[serde(default)]
    weekday: Option<u32>,
    #[serde(default)]
    date: Option<String>,
    #[serde(default)]
    timezone: Option<String>,
}

async fn create_schedule(
    State(app): State<Arc<App>>,
    headers: HeaderMap,
    Json(req): Json<ScheduleReq>,
) -> Response {
    if !authorized(&app, &headers) {
        return unauthorized();
    }
    if app.cfg.self_url.is_empty() {
        return bad_request("SELF_URL is not configured");
    }
    let task = req.task.trim();
    if task.is_empty() || task.len() > 4000 {
        return bad_request("task must be 1-4000 characters");
    }
    let (cron, tz) = match build_cron(&req) {
        Ok(v) => v,
        Err(e) => return bad_request(&format!("{e:#}")),
    };
    let once = req.kind == "once";
    let id = format!("psi-task-{}", uuid::Uuid::new_v4().simple());
    let job_path = format!(
        "projects/{}/locations/{}/jobs/{}",
        app.cfg.project, app.cfg.scheduler_location, id
    );
    let payload = json!({ "task": task, "once": once, "job": id });
    let encoded = base64::engine::general_purpose::STANDARD.encode(payload.to_string());
    let body = json!({
        "name": job_path,
        "description": format!("Psi: {}", clip(task, 160)),
        "schedule": cron,
        "timeZone": tz,
        "httpTarget": {
            "uri": format!("{}/run-task", app.cfg.self_url.trim_end_matches('/')),
            "httpMethod": "POST",
            "headers": {
                "Authorization": format!("Bearer {}", app.cfg.token),
                "Content-Type": "application/json"
            },
            "body": encoded
        },
        "retryConfig": {
            "retryCount": 3,
            "minBackoffDuration": "30s",
            "maxBackoffDuration": "300s",
            "maxDoublings": 3
        },
        "attemptDeadline": "180s"
    });
    let token = match access_token(&app).await {
        Ok(t) => t,
        Err(e) => return bad_gateway(&e),
    };
    let url = format!(
        "https://cloudscheduler.googleapis.com/v1/projects/{}/locations/{}/jobs",
        app.cfg.project, app.cfg.scheduler_location
    );
    let resp = app.http.post(url).bearer_auth(token).json(&body).send().await;
    match resp {
        Ok(r) => {
            let status = r.status();
            let v: Value = r.json().await.unwrap_or(Value::Null);
            if !status.is_success() {
                return bad_gateway(anyhow::anyhow!("scheduler create {status}: {v}"));
            }
            Json(json!({
                "ok": true,
                "id": id,
                "schedule": cron,
                "timezone": tz,
                "next_run": v.get("scheduleTime").cloned().unwrap_or(Value::Null),
                "task": task
            }))
            .into_response()
        }
        Err(e) => bad_gateway(e),
    }
}

async fn list_schedules(State(app): State<Arc<App>>, headers: HeaderMap) -> Response {
    if !authorized(&app, &headers) {
        return unauthorized();
    }
    let token = match access_token(&app).await {
        Ok(t) => t,
        Err(e) => return bad_gateway(&e),
    };
    let url = format!(
        "https://cloudscheduler.googleapis.com/v1/projects/{}/locations/{}/jobs?pageSize=100",
        app.cfg.project, app.cfg.scheduler_location
    );
    let resp = match app.http.get(url).bearer_auth(token).send().await {
        Ok(r) => r,
        Err(e) => return bad_gateway(e),
    };
    let status = resp.status();
    let v: Value = resp.json().await.unwrap_or(Value::Null);
    if !status.is_success() {
        return bad_gateway(anyhow::anyhow!("scheduler list {status}: {v}"));
    }
    let mut out = Vec::new();
    for job in v["jobs"].as_array().cloned().unwrap_or_default() {
        let name = job["name"].as_str().unwrap_or("");
        if !name.contains("/jobs/psi-task-") {
            continue;
        }
        let id = name.rsplit('/').next().unwrap_or("").to_string();
        let (task, once) = decode_task(&job);
        out.push(json!({
            "id": id,
            "task": task,
            "once": once,
            "schedule": job["schedule"].as_str().unwrap_or(""),
            "timezone": job["timeZone"].as_str().unwrap_or(""),
            "next_run": job.get("scheduleTime").cloned().unwrap_or(Value::Null),
            "state": job["state"].as_str().unwrap_or("")
        }));
    }
    Json(json!({ "ok": true, "schedules": out })).into_response()
}

async fn delete_schedule(
    State(app): State<Arc<App>>,
    headers: HeaderMap,
    Path(id): Path<String>,
) -> Response {
    if !authorized(&app, &headers) {
        return unauthorized();
    }
    if !valid_job_id(&id) {
        return bad_request("invalid schedule id");
    }
    match delete_job(&app, &id).await {
        Ok(()) => Json(json!({ "ok": true, "id": id })).into_response(),
        Err(e) => bad_gateway(&e),
    }
}

#[derive(Deserialize)]
struct AppendReq {
    task: String,
}

async fn append_schedule(
    State(app): State<Arc<App>>,
    headers: HeaderMap,
    Path(id): Path<String>,
    Json(req): Json<AppendReq>,
) -> Response {
    if !authorized(&app, &headers) {
        return unauthorized();
    }
    if !valid_job_id(&id) {
        return bad_request("invalid schedule id");
    }
    let addition = req.task.trim();
    if addition.is_empty() {
        return bad_request("empty task");
    }
    let token = match access_token(&app).await {
        Ok(t) => t,
        Err(e) => return bad_gateway(e),
    };
    let base = format!(
        "https://cloudscheduler.googleapis.com/v1/projects/{}/locations/{}/jobs/{}",
        app.cfg.project, app.cfg.scheduler_location, id
    );
    let resp = match app.http.get(&base).bearer_auth(&token).send().await {
        Ok(r) => r,
        Err(e) => return bad_gateway(e),
    };
    let status = resp.status();
    let job: Value = resp.json().await.unwrap_or(Value::Null);
    if !status.is_success() {
        return bad_gateway(anyhow::anyhow!("scheduler get {status}: {job}"));
    }
    let (old, once) = decode_task(&job);
    let combined = if old.trim().is_empty() {
        addition.to_string()
    } else {
        format!("{}\n\nAlso: {}", old.trim(), addition)
    };
    if combined.len() > 4000 {
        return bad_request("combined schedule is too long");
    }
    let encoded = base64::engine::general_purpose::STANDARD.encode(
        json!({ "task": combined, "once": once, "job": id }).to_string(),
    );
    let patch = json!({ "httpTarget": { "body": encoded } });
    let resp = match app
        .http
        .patch(format!("{base}?updateMask=httpTarget.body"))
        .bearer_auth(&token)
        .json(&patch)
        .send()
        .await
    {
        Ok(r) => r,
        Err(e) => return bad_gateway(e),
    };
    let status = resp.status();
    let body: Value = resp.json().await.unwrap_or(Value::Null);
    if !status.is_success() {
        return bad_gateway(anyhow::anyhow!("scheduler append {status}: {body}"));
    }
    Json(json!({ "ok": true, "id": id, "task": combined })).into_response()
}

#[derive(Deserialize)]
struct RunReq {
    task: String,
    #[serde(default)]
    once: bool,
    #[serde(default)]
    job: String,
}

async fn run_task(State(app): State<Arc<App>>, headers: HeaderMap, Json(req): Json<RunReq>) -> Response {
    if !authorized(&app, &headers) {
        return unauthorized();
    }
    if req.task.trim().is_empty() {
        return bad_request("empty task");
    }
    if app.cfg.cf_id.is_empty() || app.cfg.cf_secret.is_empty() {
        return bad_gateway(anyhow::anyhow!("Cloudflare Access service token is not configured"));
    }

    if let Err(e) = ensure_awake(&app).await {
        return bad_gateway(&e);
    }
    if let Err(e) = wait_health(&app).await {
        return bad_gateway(&e);
    }

    let mut last_error = String::new();
    for attempt in 0..5 {
        let resp = app
            .http
            .post(format!("{}/api/task", app.cfg.public_base.trim_end_matches('/')))
            .header("CF-Access-Client-Id", &app.cfg.cf_id)
            .header("CF-Access-Client-Secret", &app.cfg.cf_secret)
            .json(&json!({ "text": req.task }))
            .send()
            .await;
        match resp {
            Ok(r) => {
                let status = r.status();
                if status == StatusCode::ACCEPTED {
                    if req.once && !req.job.is_empty() {
                        let _ = delete_job(&app, &req.job).await;
                    }
                    return Json(json!({ "ok": true, "submitted": true })).into_response();
                }
                let body = r.text().await.unwrap_or_default();
                last_error = format!("task {status}: {body}");
                if status == StatusCode::CONFLICT {
                    tokio::time::sleep(Duration::from_secs(10)).await;
                    continue;
                }
                break;
            }
            Err(e) => {
                last_error = format!("{e}");
                tokio::time::sleep(Duration::from_secs(5)).await;
            }
        }
        tracing::warn!("run-task attempt {} failed: {}", attempt + 1, last_error);
    }
    bad_gateway(anyhow::anyhow!("could not submit task: {last_error}"))
}

async fn ensure_awake(app: &App) -> Result<()> {
    for _ in 0..90 {
        let status = vm_status(app).await?;
        match status.as_str() {
            "RUNNING" => return Ok(()),
            "SUSPENDED" => {
                vm_action(app, "resume").await?;
            }
            "TERMINATED" => {
                vm_action(app, "start").await?;
            }
            "STOPPING" | "SUSPENDING" | "STAGING" | "PROVISIONING" | "STARTING" | "RESUMING" => {}
            other => bail!("unexpected instance status: {other}"),
        }
        tokio::time::sleep(Duration::from_secs(2)).await;
    }
    bail!("instance did not reach RUNNING")
}

async fn wait_health(app: &App) -> Result<()> {
    let url = format!("{}/api/health", app.cfg.public_base.trim_end_matches('/'));
    for _ in 0..120 {
        if let Ok(r) = app
            .http
            .get(&url)
            .header("CF-Access-Client-Id", &app.cfg.cf_id)
            .header("CF-Access-Client-Secret", &app.cfg.cf_secret)
            .send()
            .await
        {
            if r.status().is_success() {
                return Ok(());
            }
        }
        tokio::time::sleep(Duration::from_secs(1)).await;
    }
    bail!("agent health did not come up")
}

fn build_cron(req: &ScheduleReq) -> Result<(String, String)> {
    let mut parts = req.time.split(':');
    let hour: u32 = parts.next().context("time hour")?.trim().parse()?;
    let minute: u32 = parts.next().context("time minute")?.trim().parse()?;
    if hour > 23 || minute > 59 {
        bail!("time must be HH:MM");
    }
    let tz = req
        .timezone
        .clone()
        .unwrap_or_else(|| "America/Los_Angeles".to_string());
    let cron = match req.kind.as_str() {
        "daily" => format!("{minute} {hour} * * *"),
        "weekly" => {
            let weekday = req.weekday.context("weekly schedules require weekday 0-6")?;
            if weekday > 6 {
                bail!("weekday must be 0-6");
            }
            format!("{minute} {hour} * * {weekday}")
        }
        "once" => {
            let date = req.date.as_deref().context("once schedules require date YYYY-MM-DD")?;
            let mut d = date.split('-');
            let year: i32 = d.next().context("date year")?.parse()?;
            let month: u32 = d.next().context("date month")?.parse()?;
            let day: u32 = d.next().context("date day")?.parse()?;
            if !(2024..=2100).contains(&year) || !(1..=12).contains(&month) || !(1..=31).contains(&day) {
                bail!("invalid date");
            }
            format!("{minute} {hour} {day} {month} *")
        }
        other => bail!("kind must be daily, weekly, or once (got {other})"),
    };
    Ok((cron, tz))
}

fn decode_task(job: &Value) -> (String, bool) {
    let encoded = job["httpTarget"]["body"].as_str().unwrap_or("");
    let Ok(bytes) = base64::engine::general_purpose::STANDARD.decode(encoded) else {
        return (String::new(), false);
    };
    let Ok(v) = serde_json::from_slice::<Value>(&bytes) else {
        return (String::new(), false);
    };
    (
        v["task"].as_str().unwrap_or("").to_string(),
        v["once"].as_bool().unwrap_or(false),
    )
}

async fn delete_job(app: &App, id: &str) -> Result<()> {
    if !valid_job_id(id) {
        bail!("invalid job id");
    }
    let token = access_token(app).await?;
    let url = format!(
        "https://cloudscheduler.googleapis.com/v1/projects/{}/locations/{}/jobs/{}",
        app.cfg.project, app.cfg.scheduler_location, id
    );
    let mut last = String::new();
    for attempt in 0..6 {
        let resp = app.http.delete(&url).bearer_auth(&token).send().await?;
        let status = resp.status();
        if status.is_success() || status == StatusCode::NOT_FOUND {
            return Ok(());
        }
        let body = resp.text().await.unwrap_or_default();
        last = format!("scheduler delete {status}: {body}");
        if status == StatusCode::CONFLICT
            || status == StatusCode::TOO_MANY_REQUESTS
            || status.is_server_error()
        {
            tokio::time::sleep(Duration::from_millis(800 * (attempt + 1) as u64)).await;
            continue;
        }
        bail!("{last}");
    }
    bail!("{last}")
}

fn valid_job_id(id: &str) -> bool {
    id.starts_with("psi-task-")
        && id.len() < 200
        && id.chars().all(|c| c.is_ascii_alphanumeric() || c == '-')
}

// ---------------- GCP plumbing ----------------

async fn vm_status(app: &App) -> Result<String> {
    let token = access_token(app).await?;
    let url = format!(
        "https://compute.googleapis.com/compute/v1/projects/{}/zones/{}/instances/{}",
        app.cfg.project, app.cfg.zone, app.cfg.instance
    );
    let resp = app.http.get(url).bearer_auth(token).send().await?;
    let code = resp.status();
    let body: Value = resp.json().await.unwrap_or(json!({}));
    if !code.is_success() {
        bail!("compute get {code}: {body}");
    }
    Ok(body["status"].as_str().unwrap_or("UNKNOWN").to_string())
}

async fn vm_action(app: &App, action: &str) -> Result<Value> {
    let token = access_token(app).await?;
    let url = format!(
        "https://compute.googleapis.com/compute/v1/projects/{}/zones/{}/instances/{}/{}",
        app.cfg.project, app.cfg.zone, app.cfg.instance, action
    );
    let resp = app
        .http
        .post(url)
        .bearer_auth(token)
        .header("Content-Length", "0")
        .send()
        .await?;
    let code = resp.status();
    let body: Value = resp.json().await.unwrap_or(json!({}));
    if !code.is_success() {
        bail!("compute {action} {code}: {body}");
    }
    Ok(body)
}

async fn access_token(app: &App) -> Result<String> {
    let resp = app
        .http
        .get("http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/token")
        .header("Metadata-Flavor", "Google")
        .send()
        .await
        .context("metadata token request")?;
    let body: Value = resp.json().await.context("metadata token json")?;
    Ok(body["access_token"]
        .as_str()
        .context("metadata token missing access_token")?
        .to_string())
}

fn unauthorized() -> Response {
    (StatusCode::UNAUTHORIZED, Json(json!({ "error": "unauthorized" }))).into_response()
}

fn bad_request(message: &str) -> Response {
    (StatusCode::BAD_REQUEST, Json(json!({ "error": message }))).into_response()
}

fn bad_gateway(e: impl std::fmt::Display) -> Response {
    (
        StatusCode::BAD_GATEWAY,
        Json(json!({ "ok": false, "error": e.to_string() })),
    )
        .into_response()
}

fn clip(s: &str, n: usize) -> String {
    if s.chars().count() <= n {
        s.to_string()
    } else {
        let mut out: String = s.chars().take(n).collect();
        out.push('…');
        out
    }
}
