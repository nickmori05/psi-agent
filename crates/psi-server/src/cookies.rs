use aes_gcm::aead::Aead;
use aes_gcm::{Aes256Gcm, KeyInit, Nonce};
use anyhow::{bail, Context, Result};
use base64::Engine;
use psi_browser::Browser;
use serde_json::Value;
use std::hash::{Hash, Hasher};
use std::sync::Arc;
use std::time::Duration;
use tokio::sync::Mutex;

const BUCKET: &str = "psi-cookies-your-gcp-project";
const OBJECT: &str = "sync%2Fcookies.bin";
const SECRET: &str = "psi-cookie-key";

pub struct CookieSync {
    browser: Arc<Browser>,
    last: Mutex<u64>,
}

impl CookieSync {
    pub fn new(browser: Arc<Browser>) -> Arc<Self> {
        Arc::new(Self { browser, last: Mutex::new(0) })
    }

    pub async fn run(self: Arc<Self>) {
        loop {
            if let Err(e) = self.sync().await {
                tracing::debug!("cookie sync: {e:#}");
            }
            tokio::time::sleep(Duration::from_secs(60)).await;
        }
    }

    async fn sync(&self) -> Result<()> {
        let token = metadata_token().await?;
        let blob = gcs_object(&token).await?;
        let mut hasher = std::collections::hash_map::DefaultHasher::new();
        blob.hash(&mut hasher);
        let digest = hasher.finish();
        {
            let last = self.last.lock().await;
            if *last == digest {
                return Ok(());
            }
        }
        if blob.len() < 13 {
            bail!("cookie bundle too short");
        }
        let key = secret_key(&token).await?;
        let cipher = Aes256Gcm::new_from_slice(&key).map_err(|_| anyhow::anyhow!("aes key length"))?;
        let plain = cipher
            .decrypt(Nonce::from_slice(&blob[..12]), &blob[12..])
            .map_err(|_| anyhow::anyhow!("cookie bundle decrypt failed"))?;
        let bundle: Value = serde_json::from_slice(&plain).context("cookie bundle json")?;
        let cookies = bundle["cookies"].as_array().cloned().unwrap_or_default();
        if cookies.is_empty() {
            return Ok(());
        }
        let applied = self.browser.set_cookies(&cookies).await?;
        tracing::info!("cookie sync: applied {applied}/{} cookies", cookies.len());
        *self.last.lock().await = digest;
        Ok(())
    }
}

async fn metadata_token() -> Result<String> {
    let url = "http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/token";
    let value: Value = reqwest::Client::new()
        .get(url)
        .header("Metadata-Flavor", "Google")
        .send()
        .await
        .context("metadata token")?
        .error_for_status()?
        .json()
        .await?;
    value["access_token"]
        .as_str()
        .map(|s| s.to_string())
        .context("metadata access_token")
}

async fn secret_key(token: &str) -> Result<Vec<u8>> {
    let url = format!(
        "https://secretmanager.googleapis.com/v1/projects/your-gcp-project/secrets/{SECRET}/versions/latest:access"
    );
    let value: Value = reqwest::Client::new()
        .get(&url)
        .bearer_auth(token)
        .send()
        .await?
        .error_for_status()?
        .json()
        .await?;
    let data = value["payload"]["data"].as_str().context("secret payload")?;
    // payload.data is base64 of the secret value; the value itself is the
    // base64-encoded 32-byte key.
    let inner = base64::engine::general_purpose::STANDARD
        .decode(data)
        .context("secret envelope base64")?;
    let text = String::from_utf8(inner).context("secret value utf8")?;
    let key = base64::engine::general_purpose::STANDARD
        .decode(text.trim())
        .context("cookie key base64")?;
    if key.len() != 32 {
        bail!("cookie key is not 32 bytes");
    }
    Ok(key)
}

async fn gcs_object(token: &str) -> Result<Vec<u8>> {
    let url = format!(
        "https://storage.googleapis.com/storage/v1/b/{BUCKET}/o/{OBJECT}?alt=media"
    );
    let resp = reqwest::Client::new()
        .get(&url)
        .bearer_auth(token)
        .send()
        .await?;
    if resp.status() == reqwest::StatusCode::NOT_FOUND {
        bail!("no cookie bundle uploaded yet");
    }
    let resp = resp.error_for_status()?;
    Ok(resp.bytes().await?.to_vec())
}
