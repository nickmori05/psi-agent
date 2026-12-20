use aes_gcm::aead::{Aead, KeyInit};
use aes_gcm::{Aes256Gcm, Key, Nonce};
use anyhow::{bail, Context, Result};
use base64::Engine;
use chrono::Utc;
use rand::RngCore;
use serde_json::{json, Value};

use crate::vault::Vault;

const TOKEN_URL: &str = "https://oauth2.googleapis.com/token";
const REVOKE_URL: &str = "https://oauth2.googleapis.com/revoke";

#[derive(Clone)]
pub struct OAuthClient {
    pub client_id: String,
    pub client_secret: String,
    pub redirect_uri: String,
}

#[derive(Clone, Debug, Default)]
pub struct TokenRecord {
    pub name: String,
    pub email: String,
    pub sub: String,
    pub refresh_token: Option<String>,
    pub access_token: Option<String>,
    pub expires_at: i64,
    pub scopes: String,
    pub connected_at: String,
    pub needs_reconnect: bool,
    pub revoked: bool,
}

pub fn account_name(sub: &str) -> String {
    format!("psi-gmail-oauth-{}", sub.trim())
}

pub async fn oauth_client(vault: &Vault) -> Result<OAuthClient> {
    let body = vault.get("psi-google-oauth").await.context("psi-google-oauth is not configured")?;
    let v: Value = serde_json::from_str(&body).context("psi-google-oauth is not valid JSON")?;
    Ok(OAuthClient {
        client_id: v["client_id"].as_str().filter(|s| !s.is_empty()).context("missing client_id")?.to_string(),
        client_secret: v["client_secret"].as_str().filter(|s| !s.is_empty()).context("missing client_secret")?.to_string(),
        redirect_uri: v["redirect_uri"].as_str().filter(|s| !s.is_empty()).context("missing redirect_uri")?.to_string(),
    })
}

fn key() -> Result<Key<Aes256Gcm>> {
    let raw = std::env::var("PSI_OAUTH_KEY").context("PSI_OAUTH_KEY is not set")?;
    let bytes = base64::engine::general_purpose::STANDARD
        .decode(raw.trim())
        .context("PSI_OAUTH_KEY is not valid base64")?;
    if bytes.len() != 32 {
        bail!("PSI_OAUTH_KEY must decode to 32 bytes");
    }
    Ok(*Key::<Aes256Gcm>::from_slice(&bytes))
}

pub fn encrypt(plain: &str) -> Result<String> {
    let key = key()?;
    let cipher = Aes256Gcm::new(&key);
    let mut nonce = [0u8; 12];
    rand::thread_rng().fill_bytes(&mut nonce);
    let ct = cipher.encrypt(Nonce::from_slice(&nonce), plain.as_bytes())
        .map_err(|e| anyhow::anyhow!("encrypting token: {e:?}"))?;
    let mut joined = nonce.to_vec();
    joined.extend_from_slice(&ct);
    Ok(format!("v1:{}", base64::engine::general_purpose::STANDARD.encode(joined)))
}

pub fn decrypt(value: &str) -> Result<String> {
    let raw = value.strip_prefix("v1:").context("unsupported token ciphertext")?;
    let bytes = base64::engine::general_purpose::STANDARD.decode(raw).context("decoding token ciphertext")?;
    if bytes.len() <= 12 {
        bail!("token ciphertext too short");
    }
    let key = key()?;
    let cipher = Aes256Gcm::new(&key);
    let plain = cipher.decrypt(Nonce::from_slice(&bytes[..12]), &bytes[12..])
        .map_err(|e| anyhow::anyhow!("decrypting token: {e:?}"))?;
    Ok(String::from_utf8(plain).context("token is not UTF-8")?)
}

async fn save(vault: &Vault, rec: &TokenRecord) -> Result<()> {
    let mut v = json!({
        "provider": "google",
        "email": rec.email,
        "sub": rec.sub,
        "expires_at": rec.expires_at,
        "scopes": rec.scopes,
        "connected_at": rec.connected_at,
        "needs_reconnect": rec.needs_reconnect,
        "revoked": rec.revoked,
    });
    if let Some(refresh) = &rec.refresh_token {
        if !refresh.is_empty() {
            v["refresh_token_enc"] = json!(encrypt(refresh)?);
        }
    }
    if let Some(access) = &rec.access_token {
        if !access.is_empty() {
            v["access_token_enc"] = json!(encrypt(access)?);
        }
    }
    vault.upsert(&rec.name, &v.to_string()).await?;
    Ok(())
}

async fn load(vault: &Vault, name: &str) -> Result<TokenRecord> {
    let body = vault.get(name).await?;
    let v: Value = serde_json::from_str(&body).context("token record is not valid JSON")?;
    let mut rec = TokenRecord {
        name: name.to_string(),
        email: v["email"].as_str().unwrap_or("").to_string(),
        sub: v["sub"].as_str().unwrap_or_else(|| name.strip_prefix("psi-gmail-oauth-").unwrap_or("")).to_string(),
        expires_at: v["expires_at"].as_i64().unwrap_or(0),
        scopes: v["scopes"].as_str().unwrap_or("").to_string(),
        connected_at: v["connected_at"].as_str().unwrap_or("").to_string(),
        needs_reconnect: v["needs_reconnect"].as_bool().unwrap_or(false),
        revoked: v["revoked"].as_bool().unwrap_or(false),
        ..Default::default()
    };
    // Migration from the early plaintext token-record format.
    let mut migrated = false;
    let refresh = match v["refresh_token_enc"].as_str() {
        Some(enc) if !enc.is_empty() => Some(decrypt(enc)?),
        _ => {
            let legacy = v["refresh_token"].as_str().filter(|s| !s.is_empty()).map(|s| s.to_string());
            if legacy.is_some() { migrated = true; }
            legacy
        }
    };
    let access = match v["access_token_enc"].as_str() {
        Some(enc) if !enc.is_empty() => Some(decrypt(enc)?),
        _ => {
            let legacy = v["access_token"].as_str().filter(|s| !s.is_empty()).map(|s| s.to_string());
            if legacy.is_some() { migrated = true; }
            legacy
        }
    };
    rec.refresh_token = refresh;
    rec.access_token = access;
    if migrated {
        let _ = save(vault, &rec).await;
    }
    Ok(rec)
}

pub async fn list_accounts(vault: &Vault) -> Result<Vec<TokenRecord>> {
    let mut out = Vec::new();
    let mut names = vault.list().await?;
    names.retain(|n| n.starts_with("psi-gmail-oauth-"));
    names.sort();
    for name in names {
        if let Ok(body) = vault.get(&name).await {
            if let Ok(v) = serde_json::from_str::<Value>(&body) {
                if v["revoked"].as_bool().unwrap_or(false) { continue; }
                out.push(TokenRecord {
                    name: name.clone(),
                    email: v["email"].as_str().unwrap_or("").to_string(),
                    sub: v["sub"].as_str().unwrap_or("").to_string(),
                    expires_at: v["expires_at"].as_i64().unwrap_or(0),
                    scopes: v["scopes"].as_str().unwrap_or("").to_string(),
                    connected_at: v["connected_at"].as_str().unwrap_or("").to_string(),
                    needs_reconnect: v["needs_reconnect"].as_bool().unwrap_or(false),
                    ..Default::default()
                });
            }
        }
    }
    Ok(out)
}

pub async fn store_new(
    vault: &Vault,
    email: &str,
    sub: &str,
    access_token: &str,
    refresh_token: Option<&str>,
    expires_in: u64,
    scopes: &str,
) -> Result<TokenRecord> {
    let name = account_name(sub);
    if refresh_token.is_none() {
        if let Ok(old) = load(vault, &name).await {
            let mut rec = old;
            rec.email = email.to_string();
            rec.access_token = Some(access_token.to_string());
            rec.expires_at = Utc::now().timestamp() + expires_in as i64;
            rec.scopes = scopes.to_string();
            rec.connected_at = if rec.connected_at.is_empty() { Utc::now().to_rfc3339() } else { rec.connected_at };
            rec.needs_reconnect = false;
            save(vault, &rec).await?;
            return Ok(rec);
        }
    }
    let rec = TokenRecord {
        name,
        email: email.to_string(),
        sub: sub.to_string(),
        refresh_token: refresh_token.map(|s| s.to_string()),
        access_token: Some(access_token.to_string()),
        expires_at: Utc::now().timestamp() + expires_in as i64,
        scopes: scopes.to_string(),
        connected_at: Utc::now().to_rfc3339(),
        needs_reconnect: false,
        revoked: false,
    };
    save(vault, &rec).await?;
    Ok(rec)
}

pub async fn access_token(vault: &Vault, name: &str) -> Result<String> {
    let mut rec = load(vault, name).await?;
    if rec.revoked || rec.needs_reconnect {
        bail!("Gmail account needs to reconnect");
    }
    let now = Utc::now().timestamp();
    if let Some(access) = rec.access_token.as_ref() {
        if !access.is_empty() && rec.expires_at > now + 60 {
            return Ok(access.clone());
        }
    }
    let some_refresh = rec.refresh_token.clone().filter(|s| !s.is_empty());
    let Some(refresh) = some_refresh else {
        rec.needs_reconnect = true;
        let _ = save(vault, &rec).await;
        bail!("Gmail account has no refresh token; reconnect it");
    };
    let client = oauth_client(vault).await?;
    let body = format!(
        "client_id={}&client_secret={}&refresh_token={}&grant_type=refresh_token",
        urlencoding::encode(&client.client_id),
        urlencoding::encode(&client.client_secret),
        urlencoding::encode(&refresh),
    );
    let resp = reqwest::Client::new()
        .post(TOKEN_URL)
        .header("Content-Type", "application/x-www-form-urlencoded")
        .body(body)
        .send()
        .await
        .context("Gmail token refresh")?;
    let status = resp.status();
    let value: Value = resp.json().await.unwrap_or(Value::Null);
    if !status.is_success() {
        let error = value["error"].as_str().unwrap_or("refresh_failed").to_string();
        if error == "invalid_grant" {
            rec.needs_reconnect = true;
            let _ = save(vault, &rec).await;
        }
        bail!("Gmail token refresh failed: {error}");
    }
    let Some(access) = value["access_token"].as_str().filter(|s| !s.is_empty()) else {
        bail!("Gmail token refresh returned no access token");
    };
    rec.access_token = Some(access.to_string());
    rec.expires_at = now + value["expires_in"].as_u64().unwrap_or(3600) as i64;
    if let Some(scope) = value["scope"].as_str() {
        rec.scopes = scope.to_string();
    }
    if let Some(new_refresh) = value["refresh_token"].as_str().filter(|s| !s.is_empty()) {
        rec.refresh_token = Some(new_refresh.to_string());
    }
    save(vault, &rec).await?;
    Ok(access.to_string())
}

pub async fn revoke(vault: &Vault, name: &str) -> Result<()> {
    let mut rec = load(vault, name).await?;
    if let Some(refresh) = rec.refresh_token.clone().filter(|s| !s.is_empty()) {
        let url = format!("{REVOKE_URL}?token={}", urlencoding::encode(&refresh));
        let _ = reqwest::Client::new().post(&url).send().await;
    }
    rec.refresh_token = None;
    rec.access_token = None;
    rec.expires_at = 0;
    rec.revoked = true;
    rec.needs_reconnect = false;
    save(vault, &rec).await?;
    Ok(())
}

pub async fn existing_refresh(vault: &Vault, name: &str) -> Option<String> {
    load(vault, name).await.ok().and_then(|r| r.refresh_token)
}
