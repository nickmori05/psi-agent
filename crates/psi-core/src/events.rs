use serde_json::{json, Value};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Status {
    Idle,
    Running,
    Waiting,
}

impl Status {
    pub fn as_str(&self) -> &'static str {
        match self {
            Status::Idle => "idle",
            Status::Running => "running",
            Status::Waiting => "waiting",
        }
    }
}

/// One unit of progress, broadcast to every connected client over SSE.
#[derive(Debug, Clone)]
pub enum Event {
    Task { id: String },
    Status { status: Status, detail: Option<String> },
    AssistantDelta { text: String },
    Assistant { text: String },
    ToolCall { id: String, name: String, args: Value },
    ToolResult { id: String, name: String, ok: bool, summary: String },
    Nav { url: String, title: String },
    Ask { question: String },
    Stats {
        tokens: u64,
        tps: f64,
        ttft_ms: u64,
        prompt_tokens: u64,
        cache_hit_tokens: u64,
        cache_miss_tokens: u64,
    },
    Error { message: String },
    Done { text: String, elapsed_ms: u64, steps: usize },
}

impl Event {
    pub fn name(&self) -> &'static str {
        match self {
            Event::Task { .. } => "task",
            Event::Status { .. } => "status",
            Event::AssistantDelta { .. } => "assistant_delta",
            Event::Assistant { .. } => "assistant",
            Event::ToolCall { .. } => "tool_call",
            Event::ToolResult { .. } => "tool_result",
            Event::Nav { .. } => "nav",
            Event::Ask { .. } => "ask",
            Event::Stats { .. } => "stats",
            Event::Error { .. } => "error",
            Event::Done { .. } => "done",
        }
    }

    pub fn data(&self) -> Value {
        match self {
            Event::Task { id } => json!({ "id": id }),
            Event::Status { status, detail } => json!({ "status": status.as_str(), "detail": detail }),
            Event::AssistantDelta { text } => json!({ "text": text }),
            Event::Assistant { text } => json!({ "text": text }),
            Event::ToolCall { id, name, args } => json!({ "id": id, "name": name, "args": args }),
            Event::ToolResult { id, name, ok, summary } => {
                json!({ "id": id, "name": name, "ok": ok, "summary": summary })
            }
            Event::Nav { url, title } => json!({ "url": url, "title": title }),
            Event::Ask { question } => json!({ "question": question }),
            Event::Stats {
                tokens,
                tps,
                ttft_ms,
                prompt_tokens,
                cache_hit_tokens,
                cache_miss_tokens,
            } => json!({
                "tokens": tokens,
                "tps": tps,
                "ttft_ms": ttft_ms,
                "prompt_tokens": prompt_tokens,
                "cache_hit_tokens": cache_hit_tokens,
                "cache_miss_tokens": cache_miss_tokens,
            }),
            Event::Error { message } => json!({ "message": message }),
            Event::Done { text, elapsed_ms, steps } => {
                json!({ "text": text, "elapsed_ms": elapsed_ms, "steps": steps })
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn task_event_has_a_stable_wire_name_and_id() {
        let event = Event::Task { id: "abc123".into() };
        assert_eq!(event.name(), "task");
        assert_eq!(event.data(), json!({ "id": "abc123" }));
    }
}
