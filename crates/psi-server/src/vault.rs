use anyhow::{bail, Context, Result};
use futures_util::future::join_all;
use base64::Engine;
use serde_json::Value;
use std::time::{Duration, Instant};
use tokio::sync::Mutex;

const METADATA: &str = "http://metadata.google.internal/computeMetadata/v1";
const SECRETS: &str = "https://secretmanager.googleapis.com/v1";

/// Credentials live in GCP Secret Manager, one secret per account, named
/// `psi-<slug>`. The VM's service account can only read them; the agent never
/// writes secrets and never persists them in chat history.
pub struct Vault {
    http: reqwest::Client,
    project: Mutex<Option<String>>,
    token: Mutex<Option<(String, Instant)>>,
}

impl Vault {
    pub fn new() -> Self {
        Self {
            http: reqwest::Client::builder()
                .timeout(Duration::from_secs(10))
                .build()
                .unwrap_or_default(),
            project: Mutex::new(None),
            token: Mutex::new(None),
        }
    }

    async fn project(&self) -> Result<String> {
        if let Some(p) = self.project.lock().await.clone() {
            return Ok(p);
        }
        let p = self.metadata("project/project-id").await?;
        *self.project.lock().await = Some(p.clone());
        Ok(p)
    }

    async fn access_token(&self) -> Result<String> {
        {
            let cached = self.token.lock().await;
            if let Some((token, at)) = cached.as_ref() {
                if at.elapsed() < Duration::from_secs(45 * 60) {
                    return Ok(token.clone());
                }
            }
        }
        let body = self
            .metadata("instance/service-accounts/default/token")
            .await?;
        let v: Value = serde_json::from_str(&body).context("metadata token json")?;
        let token = v["access_token"]
            .as_str()
            .context("metadata token missing access_token")?
            .to_string();
        *self.token.lock().await = Some((token.clone(), Instant::now()));
        Ok(token)
    }

    async fn metadata(&self, path: &str) -> Result<String> {
        let resp = self
            .http
            .get(format!("{METADATA}/{path}"))
            .header("Metadata-Flavor", "Google")
            .send()
            .await
            .with_context(|| format!("metadata {path}"))?;
        if !resp.status().is_success() {
            bail!("metadata {path} -> {}", resp.status());
        }
        Ok(resp.text().await?)
    }

    /// Names of the `psi-` secrets available to this box.
    pub async fn list(&self) -> Result<Vec<String>> {
        let project = self.project().await?;
        let token = self.access_token().await?;
        let resp = self
            .http
            .get(format!("{SECRETS}/projects/{project}/secrets?pageSize=100"))
            .bearer_auth(&token)
            .send()
            .await
            .context("listing secrets")?;
        let status = resp.status();
        let body: Value = resp.json().await.unwrap_or(Value::Null);
        if !status.is_success() {
            bail!("secret list {status}: {body}");
        }
        let mut names: Vec<String> = body["secrets"]
            .as_array()
            .map(|items| {
                items
                    .iter()
                    .filter_map(|s| s["name"].as_str())
                    .filter_map(|n| n.rsplit('/').next())
                    .filter(|n| n.starts_with("psi-"))
                    .map(|n| n.to_string())
                    .collect()
            })
            .unwrap_or_default();
        names.sort();
        Ok(names)
    }

    /// Latest version of one secret, as text (usually JSON).
    pub async fn get(&self, name: &str) -> Result<String> {
        let name = name.trim();
        if !valid_name(name) {
            bail!("invalid secret name");
        }
        let project = self.project().await?;
        let token = self.access_token().await?;
        let resp = self
            .http
            .get(format!(
                "{SECRETS}/projects/{project}/secrets/{name}/versions/latest:access"
            ))
            .bearer_auth(&token)
            .send()
            .await
            .with_context(|| format!("reading {name}"))?;
        let status = resp.status();
        let body: Value = resp.json().await.unwrap_or(Value::Null);
        if !status.is_success() {
            bail!("secret {name} {status}");
        }
        let data = body["payload"]["data"]
            .as_str()
            .context("secret payload missing data")?;
        let bytes = base64::engine::general_purpose::STANDARD
            .decode(data)
            .context("decoding secret payload")?;
        String::from_utf8(bytes).context("secret is not UTF-8")
    }

    /// Create a secret if needed, then add a new version. Used for OAuth
    /// refresh tokens and OAuth client configuration.
    pub async fn upsert(&self, name: &str, value: &str) -> Result<()> {
        let name = name.trim();
        if !valid_name(name) {
            bail!("invalid secret name");
        }
        let project = self.project().await?;
        let token = self.access_token().await?;
        let create_url = format!("{SECRETS}/projects/{project}/secrets?secretId={name}");
        let resp = self
            .http
            .post(&create_url)
            .bearer_auth(&token)
            .json(&serde_json::json!({ "replication": { "automatic": {} } }))
            .send()
            .await
            .context("creating secret")?;
        if !resp.status().is_success() && resp.status().as_u16() != 409 {
            let status = resp.status();
            let body = resp.text().await.unwrap_or_default();
            bail!("secret create {status}: {}", body.chars().take(300).collect::<String>());
        }
        let encoded = base64::engine::general_purpose::STANDARD.encode(value.as_bytes());
        let version_url = format!("{SECRETS}/projects/{project}/secrets/{name}:addVersion");
        let resp = self
            .http
            .post(&version_url)
            .bearer_auth(&token)
            .json(&serde_json::json!({ "payload": { "data": encoded } }))
            .send()
            .await
            .context("adding secret version")?;
        let status = resp.status();
        if !status.is_success() {
            let body = resp.text().await.unwrap_or_default();
            bail!("secret version {status}: {}", body.chars().take(300).collect::<String>());
        }
        Ok(())
    }
}

#[derive(Debug, Clone)]
pub struct Candidate {
    pub name: String,
    pub service: String,
    pub url: String,
    pub login_kind: &'static str,
    pub totp: bool,
    pub score: i32,
}

impl Vault {
    /// Resolve a URL, hostname, app name, or service name to the best entries.
    /// Reads the small metadata JSON of each `psi-` secret; never returns
    /// passwords, only which fields exist.
    pub async fn find(&self, query: &str) -> Result<Vec<Candidate>> {
        let names = self.list().await?;
        let q = normalize_query(query);
        let mut out = Vec::new();

        let tasks = names.iter().take(200).cloned().map(|name| async move {
            let body = self.get(&name).await;
            (name, body)
        });
        for (name, body) in join_all(tasks).await {
            let Ok(body) = body else { continue };
            let v: Value = serde_json::from_str(&body).unwrap_or(Value::Null);
            let service = v["service"].as_str().unwrap_or("").to_string();
            let url = v["url"].as_str().unwrap_or("").to_string();
            let username = v["username"].as_str().unwrap_or("");
            let email = v["email"].as_str().unwrap_or("");
            let login_kind = if !username.is_empty() {
                "username"
            } else if !email.is_empty() {
                "email"
            } else {
                "none"
            };
            let totp = !v["totp"].as_str().unwrap_or("").is_empty();
            let score = score_candidate(&q, &name, &service, &url);
            if score > 0 || q.is_empty() {
                out.push(Candidate {
                    name: name.clone(),
                    service,
                    url,
                    login_kind,
                    totp,
                    score,
                });
            }
        }

        out.sort_by(|a, b| b.score.cmp(&a.score).then_with(|| a.name.cmp(&b.name)));
        out.truncate(5);
        Ok(out)
    }
}

fn normalize_query(query: &str) -> String {
    let s = query.trim().to_lowercase();
    let s = s
        .trim_start_matches("https://")
        .trim_start_matches("http://")
        .trim_start_matches("www.");
    s.split('/').next().unwrap_or("").to_string()
}

fn tokens(s: &str) -> Vec<&str> {
    const STOP: &[&str] = &["www", "com", "edu", "org", "net", "app", "the", "login", "auth"];
    s.split(|c: char| !c.is_alphanumeric())
        .filter(|t| t.len() > 2 && !STOP.contains(t))
        .collect()
}

fn score_candidate(query: &str, name: &str, service: &str, url: &str) -> i32 {
    if query.is_empty() {
        return 0;
    }
    let name = name.to_lowercase();
    let service = service.to_lowercase();
    let url = url.to_lowercase();
    let host = url
        .trim_start_matches("https://")
        .trim_start_matches("http://")
        .trim_start_matches("www.")
        .split('/')
        .next()
        .unwrap_or("");

    let mut score = 0;
    if !host.is_empty() && (host == query || host.contains(query) || query.contains(host)) {
        score += 12;
    }
    if service.contains(query) || name.contains(query) {
        score += 8;
    }
    for token in tokens(query) {
        if url.contains(token) || service.contains(token) || name.contains(token) {
            score += 2;
        }
    }
    score
}

fn valid_name(name: &str) -> bool {
    name.starts_with("psi-")
        && name.len() <= 120
        && name
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_')
}
