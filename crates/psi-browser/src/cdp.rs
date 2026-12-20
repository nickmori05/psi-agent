use anyhow::{anyhow, bail, Context, Result};
use futures_util::{SinkExt, StreamExt};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Arc;
use std::time::Duration;
use tokio::sync::{mpsc, oneshot, Mutex, RwLock};
use tokio_tungstenite::tungstenite::Message as WsMessage;

type Pending = Arc<Mutex<HashMap<u64, oneshot::Sender<Result<Value>>>>>;

/// Minimal Chrome DevTools Protocol client. One websocket to the browser
/// endpoint; page-level commands are routed through a flat session.
pub struct Cdp {
    tx: mpsc::UnboundedSender<WsMessage>,
    pending: Pending,
    next: AtomicU64,
    session: RwLock<Option<String>>,
}

impl Cdp {
    pub async fn connect(ws_url: &str) -> Result<Arc<Self>> {
        let (ws, _) = tokio_tungstenite::connect_async(ws_url)
            .await
            .with_context(|| format!("connecting to {ws_url}"))?;
        let (mut sink, mut stream) = ws.split();

        let (tx, mut rx) = mpsc::unbounded_channel::<WsMessage>();
        tokio::spawn(async move {
            while let Some(msg) = rx.recv().await {
                if sink.send(msg).await.is_err() {
                    break;
                }
            }
        });

        let pending: Pending = Arc::new(Mutex::new(HashMap::new()));
        let pending_reader = pending.clone();
        tokio::spawn(async move {
            while let Some(msg) = stream.next().await {
                let text = match msg {
                    Ok(WsMessage::Text(t)) => t.to_string(),
                    Ok(WsMessage::Close(_)) | Err(_) => break,
                    Ok(_) => continue,
                };
                let Ok(v) = serde_json::from_str::<Value>(&text) else { continue };
                let Some(id) = v.get("id").and_then(|i| i.as_u64()) else { continue };
                let tx = pending_reader.lock().await.remove(&id);
                if let Some(tx) = tx {
                    if let Some(err) = v.get("error") {
                        let message = err.get("message").and_then(|m| m.as_str()).unwrap_or("cdp error");
                        let code = err.get("code").and_then(|c| c.as_i64()).unwrap_or(0);
                        let _ = tx.send(Err(anyhow!("cdp {code}: {message}")));
                    } else {
                        let _ = tx.send(Ok(v.get("result").cloned().unwrap_or(Value::Null)));
                    }
                }
            }
            let mut p = pending_reader.lock().await;
            for (_, tx) in p.drain() {
                let _ = tx.send(Err(anyhow!("cdp socket closed")));
            }
        });

        Ok(Arc::new(Self {
            tx,
            pending,
            next: AtomicU64::new(0),
            session: RwLock::new(None),
        }))
    }

    pub async fn session_id(&self) -> Option<String> {
        self.session.read().await.clone()
    }

    pub async fn call(&self, method: &str, params: Value) -> Result<Value> {
        let session = self.session.read().await.clone();
        self.call_session(session.as_deref(), method, params).await
    }

    pub async fn call_browser(&self, method: &str, params: Value) -> Result<Value> {
        self.call_session(None, method, params).await
    }

    async fn call_session(&self, session: Option<&str>, method: &str, params: Value) -> Result<Value> {
        let id = self.next.fetch_add(1, Ordering::Relaxed);
        let mut msg = json!({ "id": id, "method": method });
        if let Some(s) = session {
            msg["sessionId"] = json!(s);
        }
        if !params.is_null() {
            msg["params"] = params;
        }
        let (otx, orx) = oneshot::channel();
        self.pending.lock().await.insert(id, otx);
        if self.tx.send(WsMessage::Text(msg.to_string().into())).is_err() {
            self.pending.lock().await.remove(&id);
            bail!("cdp writer closed");
        }
        let result = tokio::time::timeout(Duration::from_secs(45), orx).await;
        let value = match result {
            Ok(Ok(v)) => v,
            Ok(Err(_)) => bail!("cdp call {method} dropped"),
            Err(_) => {
                self.pending.lock().await.remove(&id);
                bail!("cdp call {method} timed out");
            }
        };
        value
    }

    pub async fn attach(&self, target_id: &str) -> Result<()> {
        let res = self
            .call_browser("Target.attachToTarget", json!({ "targetId": target_id, "flatten": true }))
            .await?;
        let sid = res["sessionId"].as_str().context("attach returned no sessionId")?;
        *self.session.write().await = Some(sid.to_string());
        Ok(())
    }

    pub async fn detach(&self) -> Result<()> {
        let Some(sid) = self.session.write().await.take() else { return Ok(()) };
        let _ = self
            .call_browser("Target.detachFromTarget", json!({ "sessionId": sid }))
            .await;
        Ok(())
    }
}
