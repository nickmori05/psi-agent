use anyhow::{bail, Context, Result};
use base64::Engine;
use std::collections::HashMap;
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, Instant};
use uuid::Uuid;

const AUTH_URL: &str = "https://accounts.google.com/o/oauth2/v2/auth";
const TOKEN_URL: &str = "https://oauth2.googleapis.com/token";
const TOKENINFO_URL: &str = "https://oauth2.googleapis.com/tokeninfo";

struct StoredState {
    created: Instant,
    return_to: String,
    verifier: String,
}

pub struct Pending {
    pub return_to: String,
    pub verifier: String,
}

fn states() -> &'static Mutex<HashMap<String, StoredState>> {
    static STATES: OnceLock<Mutex<HashMap<String, StoredState>>> = OnceLock::new();
    STATES.get_or_init(|| Mutex::new(HashMap::new()))
}

fn random_token() -> String {
    format!("{}{}", Uuid::new_v4().simple(), Uuid::new_v4().simple())
}

pub fn code_challenge(verifier: &str) -> String {
    use sha2::{Digest, Sha256};
    let digest = Sha256::digest(verifier.as_bytes());
    base64::engine::general_purpose::URL_SAFE_NO_PAD.encode(digest)
}

/// One-time CSRF state + PKCE verifier created only by an authenticated start.
pub fn new_state(return_to: &str) -> (String, String) {
    let state = Uuid::new_v4().simple().to_string();
    let verifier = random_token();
    if let Ok(mut map) = states().lock() {
        map.retain(|_, p| p.created.elapsed() < Duration::from_secs(600));
        map.insert(state.clone(), StoredState {
            created: Instant::now(),
            return_to: return_to.to_string(),
            verifier: verifier.clone(),
        });
    }
    (state, verifier)
}

/// Consume a state; returns its app return URL + PKCE verifier if fresh.
pub fn take_state(state: &str) -> Option<Pending> {
    let mut map = states().lock().ok()?;
    let pending = map.remove(state)?;
    if pending.created.elapsed() > Duration::from_secs(600) {
        return None;
    }
    Some(Pending { return_to: pending.return_to, verifier: pending.verifier })
}

pub fn authorization_url(client_id: &str, redirect_uri: &str, state: &str, verifier: &str, login_hint: Option<&str>) -> String {
    let scopes = "openid email https://www.googleapis.com/auth/gmail.readonly https://www.googleapis.com/auth/gmail.send";
    let mut url = format!(
        "{AUTH_URL}?client_id={}&redirect_uri={}&response_type=code&scope={}&access_type=offline&prompt=consent&include_granted_scopes=true&state={}&code_challenge={}&code_challenge_method=S256",
        urlencoding::encode(client_id),
        urlencoding::encode(redirect_uri),
        urlencoding::encode(scopes),
        urlencoding::encode(state),
        urlencoding::encode(&code_challenge(verifier)),
    );
    if let Some(hint) = login_hint.filter(|s| !s.is_empty()) {
        url.push_str(&format!("&login_hint={}", urlencoding::encode(hint)));
    }
    url
}

pub async fn exchange_code(
    client_id: &str,
    client_secret: &str,
    redirect_uri: &str,
    code: &str,
    verifier: &str,
) -> Result<serde_json::Value> {
    let body = format!(
        "code={}&client_id={}&client_secret={}&redirect_uri={}&grant_type=authorization_code&code_verifier={}",
        urlencoding::encode(code),
        urlencoding::encode(client_id),
        urlencoding::encode(client_secret),
        urlencoding::encode(redirect_uri),
        urlencoding::encode(verifier),
    );
    let resp = reqwest::Client::new()
        .post(TOKEN_URL)
        .header("Content-Type", "application/x-www-form-urlencoded")
        .body(body)
        .send()
        .await
        .context("Google token exchange")?;
    let status = resp.status();
    let value: serde_json::Value = resp.json().await.unwrap_or(serde_json::Value::Null);
    if !status.is_success() {
        bail!("Google token exchange {status}: {}", value["error"].as_str().unwrap_or("unknown"));
    }
    Ok(value)
}

pub struct IdClaims {
    pub email: String,
    pub sub: String,
}

/// Verify the ID token through Google's tokeninfo endpoint, then enforce
/// audience, issuer and expiry claims locally.
pub async fn verify_id_token(id_token: &str, client_id: &str) -> Result<IdClaims> {
    let url = format!("{TOKENINFO_URL}?id_token={}", urlencoding::encode(id_token));
    let resp = reqwest::Client::new()
        .get(&url)
        .send()
        .await
        .context("Google id_token verification")?;
    let status = resp.status();
    let value: serde_json::Value = resp.json().await.unwrap_or(serde_json::Value::Null);
    if !status.is_success() {
        bail!("Google id_token rejected");
    }
    let aud_ok = match &value["aud"] {
        serde_json::Value::String(s) => s == client_id,
        serde_json::Value::Array(a) => a.iter().any(|v| v.as_str() == Some(client_id)),
        _ => false,
    };
    if !aud_ok {
        bail!("Google id_token audience mismatch");
    }
    let iss = value["iss"].as_str().unwrap_or("");
    if iss != "accounts.google.com" && iss != "https://accounts.google.com" {
        bail!("Google id_token issuer mismatch");
    }
    if let Some(exp) = value["exp"].as_i64() {
        if exp <= chrono::Utc::now().timestamp() {
            bail!("Google id_token expired");
        }
    }
    let email = value["email"].as_str().filter(|s| !s.is_empty()).context("Google id_token missing email")?.to_string();
    let sub = value["sub"].as_str().filter(|s| !s.is_empty()).context("Google id_token missing sub")?.to_string();
    Ok(IdClaims { email, sub })
}
