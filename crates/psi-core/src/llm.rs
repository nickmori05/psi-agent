use anyhow::{Context, Result};
use futures_util::StreamExt;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::time::{Duration, Instant};

use crate::config::Config;

#[derive(Clone, Debug, Serialize, Deserialize, Default)]
pub struct FunctionCall {
    pub name: String,
    #[serde(default)]
    pub arguments: String,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct ToolCall {
    pub id: String,
    #[serde(rename = "type")]
    pub kind: String,
    pub function: FunctionCall,
}

#[derive(Clone, Debug, Serialize, Deserialize, Default)]
pub struct Message {
    pub role: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub content: Option<Value>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub tool_calls: Option<Vec<ToolCall>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub tool_call_id: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub name: Option<String>,
}

impl Message {
    pub fn system(text: impl Into<String>) -> Self {
        Self { role: "system".into(), content: Some(Value::String(text.into())), ..Default::default() }
    }
    pub fn user(text: impl Into<String>) -> Self {
        Self { role: "user".into(), content: Some(Value::String(text.into())), ..Default::default() }
    }
    pub fn assistant(text: impl Into<String>) -> Self {
        Self { role: "assistant".into(), content: Some(Value::String(text.into())), ..Default::default() }
    }
    pub fn tool(id: impl Into<String>, text: impl Into<String>) -> Self {
        Self {
            role: "tool".into(),
            content: Some(Value::String(text.into())),
            tool_call_id: Some(id.into()),
            ..Default::default()
        }
    }
    pub fn assistant_calls(content: String, calls: Vec<ToolCall>) -> Self {
        Self {
            role: "assistant".into(),
            content: if content.is_empty() { None } else { Some(Value::String(content)) },
            tool_calls: Some(calls),
            ..Default::default()
        }
    }

    /// A user turn carrying an image (data URL) plus a caption.
    pub fn image(caption: impl Into<String>, data_url: impl Into<String>) -> Self {
        Self {
            role: "user".into(),
            content: Some(json!([
                { "type": "text", "text": caption.into() },
                { "type": "image_url", "image_url": { "url": data_url.into() } }
            ])),
            ..Default::default()
        }
    }

    pub fn text(&self) -> &str {
        self.content.as_ref().and_then(|c| c.as_str()).unwrap_or("")
    }
}

#[derive(Clone, Debug)]
pub struct ToolSpec {
    pub name: &'static str,
    pub description: &'static str,
    pub parameters: Value,
}

#[derive(Clone, Debug, Default)]
pub struct Usage {
    pub prompt_tokens: u64,
    pub completion_tokens: u64,
    pub cache_hit_tokens: u64,
    pub cache_miss_tokens: u64,
}

#[derive(Clone, Debug, Default)]
pub struct AssistantTurn {
    pub content: String,
    pub tool_calls: Vec<ToolCall>,
    pub usage: Usage,
    pub ttft: Duration,
    pub elapsed: Duration,
}

pub struct Llm {
    http: reqwest::Client,
    base_url: String,
    api_key: String,
    thinking: bool,
}

impl Llm {
    pub fn new(cfg: &Config) -> Option<Self> {
        let api_key = cfg.api_key.clone()?;
        let http = reqwest::Client::builder()
            .timeout(Duration::from_secs(300))
            .build()
            .ok()?;
        Some(Self {
            http,
            base_url: cfg.base_url.trim_end_matches('/').to_string(),
            api_key,
            thinking: cfg.thinking,
        })
    }

    fn body(&self, messages: &[Message], tools: &[ToolSpec], model: &str, stream: bool) -> Value {
        let mut body = json!({
            "model": model,
            "messages": messages,
            "stream": stream,
            "thinking": { "type": if self.thinking { "enabled" } else { "disabled" } },
        });
        if !tools.is_empty() {
            body["tools"] = Value::Array(tools.iter().map(tool_json).collect());
            body["tool_choice"] = json!("auto");
        }
        if stream {
            body["stream_options"] = json!({ "include_usage": true });
        }
        body
    }

    async fn send(&self, body: &Value) -> Result<reqwest::Response> {
        let url = format!("{}/chat/completions", self.base_url);
        let mut last_error = String::new();
        for attempt in 0..3 {
            let resp = self
                .http
                .post(&url)
                .bearer_auth(&self.api_key)
                .header("Accept", "text/event-stream")
                .json(body)
                .send()
                .await;
            let resp = match resp {
                Ok(r) => r,
                Err(e) => {
                    last_error = format!("request failed: {e}");
                    if attempt < 2 {
                        tokio::time::sleep(Duration::from_millis(700 * (attempt + 1) as u64)).await;
                        continue;
                    }
                    anyhow::bail!(last_error);
                }
            };
            let status = resp.status();
            if status.is_success() {
                return Ok(resp);
            }
            let text = resp.text().await.unwrap_or_default();
            last_error = format!("deepseek {status}: {}", truncate(&text, 500));
            let retryable = status.as_u16() == 429 || status.is_server_error();
            if retryable && attempt < 2 {
                tokio::time::sleep(Duration::from_millis(900 * (attempt + 1) as u64)).await;
                continue;
            }
            anyhow::bail!(last_error);
        }
        anyhow::bail!(last_error)
    }

    /// Streaming turn with live deltas. Calls `on_delta` for every content fragment.
    pub async fn stream(
        &self,
        messages: &[Message],
        tools: &[ToolSpec],
        model: &str,
        on_delta: &mut (dyn FnMut(&str) + Send),
    ) -> Result<AssistantTurn> {
        let started = Instant::now();
        let body = self.body(messages, tools, model, true);
        let resp = self.send(&body).await?;

        let mut content = String::new();
        let mut reasoning = String::new();
        let mut calls: Vec<(String, String, String)> = Vec::new();
        let mut usage = Usage::default();
        let mut ttft: Option<Duration> = None;

        let mut stream = resp.bytes_stream();
        let mut buf = String::new();
        while let Some(chunk) = stream.next().await {
            let chunk = chunk.context("reading stream")?;
            buf.push_str(&String::from_utf8_lossy(&chunk));
            while let Some(pos) = buf.find('\n') {
                let line: String = buf.drain(..=pos).collect();
                let line = line.trim();
                let Some(payload) = line.strip_prefix("data:") else { continue };
                let payload = payload.trim();
                if payload.is_empty() || payload == "[DONE]" {
                    continue;
                }
                let Ok(v) = serde_json::from_str::<Value>(payload) else { continue };

                if let Some(u) = v.get("usage").and_then(|u| u.as_object()) {
                    usage.prompt_tokens = u.get("prompt_tokens").and_then(|x| x.as_u64()).unwrap_or(0);
                    usage.completion_tokens =
                        u.get("completion_tokens").and_then(|x| x.as_u64()).unwrap_or(0);
                    usage.cache_hit_tokens = u
                        .get("prompt_cache_hit_tokens")
                        .and_then(|x| x.as_u64())
                        .unwrap_or(0);
                    usage.cache_miss_tokens = u
                        .get("prompt_cache_miss_tokens")
                        .and_then(|x| x.as_u64())
                        .unwrap_or(0);
                }

                let Some(choices) = v.get("choices").and_then(|c| c.as_array()) else { continue };
                for choice in choices {
                    let Some(delta) = choice.get("delta") else { continue };
                    if let Some(c) = delta.get("content").and_then(|c| c.as_str()) {
                        if !c.is_empty() {
                            if ttft.is_none() {
                                ttft = Some(started.elapsed());
                            }
                            content.push_str(c);
                            on_delta(c);
                        }
                    }
                    if let Some(r) = delta.get("reasoning_content").and_then(|c| c.as_str()) {
                        reasoning.push_str(r);
                    }
                    if let Some(tcs) = delta.get("tool_calls").and_then(|t| t.as_array()) {
                        for tc in tcs {
                            let idx = tc.get("index").and_then(|i| i.as_u64()).unwrap_or(0) as usize;
                            while calls.len() <= idx {
                                calls.push((String::new(), String::new(), String::new()));
                            }
                            if let Some(id) = tc.get("id").and_then(|i| i.as_str()) {
                                if !id.is_empty() {
                                    calls[idx].0 = id.to_string();
                                }
                            }
                            if let Some(f) = tc.get("function") {
                                if let Some(n) = f.get("name").and_then(|n| n.as_str()) {
                                    calls[idx].1.push_str(n);
                                }
                                if let Some(a) = f.get("arguments").and_then(|a| a.as_str()) {
                                    calls[idx].2.push_str(a);
                                    if ttft.is_none() {
                                        ttft = Some(started.elapsed());
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        let tool_calls = calls
            .into_iter()
            .filter(|(_, name, _)| !name.is_empty())
            .map(|(id, name, arguments)| {
                let id = if id.is_empty() { format!("call_{}", uuid::Uuid::new_v4().simple()) } else { id };
                ToolCall { id, kind: "function".into(), function: FunctionCall { name, arguments } }
            })
            .collect();

        Ok(AssistantTurn {
            content,
            tool_calls,
            usage,
            ttft: ttft.unwrap_or_else(|| started.elapsed()),
            elapsed: started.elapsed(),
        })
    }

    /// DeepSeek's server-side search. ~$0.00075/request, no bot walls.
    pub async fn search(&self, query: &str, count: u32) -> Result<Value> {
        let url = format!("{}/v1/tools/search", self.base_url);
        let resp = self
            .http
            .post(&url)
            .bearer_auth(&self.api_key)
            .json(&json!({ "query": query, "count": count.clamp(1, 10) }))
            .send()
            .await
            .context("search request")?;
        let status = resp.status();
        if !status.is_success() {
            let body = resp.text().await.unwrap_or_default();
            anyhow::bail!("search {status}: {}", truncate(&body, 400));
        }
        resp.json().await.context("decoding search response")
    }

    /// DeepSeek's page fetch, returned as Markdown.
    pub async fn fetch_page(&self, url: &str) -> Result<Value> {
        let endpoint = format!("{}/v1/tools/fetch", self.base_url);
        let resp = self
            .http
            .post(&endpoint)
            .bearer_auth(&self.api_key)
            .json(&json!({ "url": url }))
            .send()
            .await
            .context("fetch request")?;
        let status = resp.status();
        if !status.is_success() {
            let body = resp.text().await.unwrap_or_default();
            anyhow::bail!("fetch {status}: {}", truncate(&body, 400));
        }
        resp.json().await.context("decoding fetch response")
    }

    /// Non-streaming completion, used for memory distillation and summaries.
    pub async fn complete(&self, messages: &[Message], model: &str, max_tokens: u32) -> Result<String> {
        let mut body = self.body(messages, &[], model, false);
        body["max_tokens"] = json!(max_tokens);
        let resp = self.send(&body).await?;
        let v: Value = resp.json().await.context("decoding completion")?;
        Ok(v["choices"][0]["message"]["content"].as_str().unwrap_or_default().to_string())
    }
}

pub fn tool_json(t: &ToolSpec) -> Value {
    json!({
        "type": "function",
        "function": {
            "name": t.name,
            "description": t.description,
            "parameters": t.parameters,
        }
    })
}

fn truncate(s: &str, n: usize) -> String {
    if s.chars().count() <= n {
        s.to_string()
    } else {
        let mut out: String = s.chars().take(n).collect();
        out.push('…');
        out
    }
}
