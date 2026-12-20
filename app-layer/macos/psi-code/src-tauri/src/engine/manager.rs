use std::{
    collections::HashMap,
    path::{Path, PathBuf},
    process::Stdio,
    sync::{atomic::{AtomicU64, Ordering}, Arc},
    time::Duration,
};

use serde::Deserialize;
use serde_json::{json, Value};
use tauri::{AppHandle, Emitter};
use tokio::{
    io::{AsyncBufReadExt, AsyncWriteExt, BufReader},
    process::{Child, ChildStdin, Command},
    sync::{oneshot, Mutex},
};

use super::harness;

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct EngineAttachment {
    pub mime_type: String,
    pub data: String,
}

pub struct EngineManager {
    process: Mutex<Option<EngineProcess>>,
    start_guard: Mutex<()>,
    side_process: Mutex<Option<EngineProcess>>,
    side_start_guard: Mutex<()>,
}

impl EngineManager {
    pub fn new() -> Self {
        Self {
            process: Mutex::new(None),
            start_guard: Mutex::new(()),
            side_process: Mutex::new(None),
            side_start_guard: Mutex::new(()),
        }
    }

    pub async fn ensure(&self, app: AppHandle, permission_mode: &str) -> Result<EngineProcess, String> {
        let _guard = self.start_guard.lock().await;
        let existing = { self.process.lock().await.clone() };
        if let Some(process) = existing {
            if process.permission_mode() == permission_mode {
                return Ok(process);
            }
            eprintln!("[engine] switching permission mode from {} to {}", process.permission_mode(), permission_mode);
            process.stop().await;
            *self.process.lock().await = None;
        }
        let process = EngineProcess::start(app, permission_mode).await.map_err(|error| {
            eprintln!("[engine] start failed: {error}");
            error
        })?;
        eprintln!("[engine] started in {} mode", permission_mode);
        *self.process.lock().await = Some(process.clone());
        Ok(process)
    }

    pub async fn current(&self) -> Option<EngineProcess> {
        self.process.lock().await.clone()
    }

    pub async fn current_side(&self) -> Option<EngineProcess> {
        self.side_process.lock().await.clone()
    }

    /// Start a separate, read-only engine for side chats. It inherits the
    /// model selected for the main chat but has no write permissions.
    pub async fn ensure_read_only(&self, app: AppHandle) -> Result<EngineProcess, String> {
        let _guard = self.side_start_guard.lock().await;
        if let Some(process) = self.side_process.lock().await.clone() {
            return Ok(process);
        }
        let process = EngineProcess::start(app, "read-only").await.map_err(|error| {
            eprintln!("[engine] side chat start failed: {error}");
            error
        })?;
        eprintln!("[engine] side chat started in read-only mode");
        *self.side_process.lock().await = Some(process.clone());
        Ok(process)
    }

    pub async fn stop(&self) {
        if let Some(process) = self.process.lock().await.take() {
            eprintln!("[engine] stopping engine");
            process.stop().await;
        }
        if let Some(process) = self.side_process.lock().await.take() {
            eprintln!("[engine] stopping side chat engine");
            process.stop().await;
        }
    }
}

#[derive(Clone)]
pub struct EngineProcess {
    inner: Arc<Inner>,
}

struct Inner {
    child: Mutex<Child>,
    stdin: Mutex<ChildStdin>,
    pending: Mutex<HashMap<u64, oneshot::Sender<Result<Value, String>>>>,
    next_id: AtomicU64,
    ui_sessions: Mutex<HashMap<String, String>>,
    session_creation: Mutex<()>,
    session_cwds: Mutex<HashMap<String, PathBuf>>,
    tools: Mutex<HashMap<String, Value>>,
    permissions: Mutex<HashMap<u64, oneshot::Sender<bool>>>,
    permission_mode: String,
    workspace: PathBuf,
    app: AppHandle,
}

impl EngineProcess {
    async fn start(app: AppHandle, permission_mode: &str) -> Result<Self, String> {
        let workspace = workspace_root()?;
        let binary = harness::find_binary().ok_or_else(|| "DeepSeek Harness CLI not found".to_string())?;
        let key = deepseek_key(&workspace).ok_or_else(|| "No DeepSeek API key found".to_string())?;
        let home = std::env::var_os("HOME").map(PathBuf::from).unwrap_or_else(|| workspace.clone());
        let dsh_home = home.join("Library").join("Application Support").join("Psi Code").join("dsh");
        std::fs::create_dir_all(&dsh_home).map_err(|error| format!("could not create DSH home: {error}"))?;

        let mut command = Command::new(&binary);
        command
            .arg("--profile")
            .arg("acp")
            .current_dir(&workspace)
            .env("DSH_HOME", &dsh_home)
            .env("DEEPSEEK_API_KEY", &key)
            .env(
                "DSH_PERMISSION_MODE",
                match permission_mode {
                    "auto" => "danger-full-access",
                    "read-only" => "read-only",
                    _ => "workspace-write",
                },
            )
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .kill_on_drop(true);
        // Never let unrelated provider keys from the app environment reach the engine.
        for (name, _) in std::env::vars() {
            if name.ends_with("_API_KEY")
                || name.ends_with("_TOKEN")
                || name.ends_with("_SECRET")
                || name.ends_with("_PASSWORD")
                || name.starts_with("DSH_")
                || name == "GOOGLE_APPLICATION_CREDENTIALS"
            {
                command.env_remove(name);
            }
        }
        // Re-apply the three values we intentionally set after the scrub.
        let inherited_path = std::env::var("PATH").unwrap_or_default();
        let path = format!("/opt/homebrew/bin:/usr/local/bin:{inherited_path}");
        command
            .env("DSH_HOME", &dsh_home)
            .env("DEEPSEEK_API_KEY", &key)
            .env("PATH", path)
            .env(
                "DSH_PERMISSION_MODE",
                match permission_mode {
                    "auto" => "danger-full-access",
                    "read-only" => "read-only",
                    _ => "workspace-write",
                },
            );

        let mut child = command.spawn().map_err(|error| format!("could not start DeepSeek Harness: {error}"))?;
        let stdin = child.stdin.take().ok_or_else(|| "engine stdin unavailable".to_string())?;
        let stdout = child.stdout.take().ok_or_else(|| "engine stdout unavailable".to_string())?;
        let stderr = child.stderr.take().ok_or_else(|| "engine stderr unavailable".to_string())?;

        let inner = Arc::new(Inner {
            child: Mutex::new(child),
            stdin: Mutex::new(stdin),
            pending: Mutex::new(HashMap::new()),
            next_id: AtomicU64::new(1),
            ui_sessions: Mutex::new(HashMap::new()),
            session_creation: Mutex::new(()),
            session_cwds: Mutex::new(HashMap::new()),
            tools: Mutex::new(HashMap::new()),
            permissions: Mutex::new(HashMap::new()),
            permission_mode: permission_mode.to_string(),
            workspace,
            app: app.clone(),
        });
        let process = Self { inner };
        tokio::spawn(read_stdout(process.clone(), stdout));
        tokio::spawn(read_stderr(stderr));
        process
            .request("initialize", json!({ "protocolVersion": 1, "clientCapabilities": {} }))
            .await
            .map_err(|error| format!("DeepSeek Harness initialize failed: {error}"))?;
        Ok(process)
    }

    pub fn permission_mode(&self) -> &str {
        &self.inner.permission_mode
    }

    pub async fn stop(&self) {
        let mut child = self.inner.child.lock().await;
        let _ = child.start_kill();
        let _ = child.wait().await;
    }

    async fn write(&self, value: Value) -> Result<(), String> {
        let line = serde_json::to_string(&value).map_err(|error| error.to_string())? + "\n";
        let mut stdin = self.inner.stdin.lock().await;
        stdin.write_all(line.as_bytes()).await.map_err(|error| error.to_string())?;
        stdin.flush().await.map_err(|error| error.to_string())
    }

    async fn notify(&self, method: &str, params: Value) -> Result<(), String> {
        self.write(json!({ "jsonrpc": "2.0", "method": method, "params": params })).await
    }

    async fn request(&self, method: &str, params: Value) -> Result<Value, String> {
        let id = self.inner.next_id.fetch_add(1, Ordering::SeqCst);
        let (tx, rx) = oneshot::channel();
        self.inner.pending.lock().await.insert(id, tx);
        self.write(json!({ "jsonrpc": "2.0", "id": id, "method": method, "params": params })).await?;
        match rx.await {
            Ok(result) => result,
            Err(_) => Err("DeepSeek Harness stopped".to_string()),
        }
    }

    pub async fn prompt(
        &self,
        ui_session_id: &str,
        text: &str,
        model: &str,
        cwd: Option<&str>,
        attachments: Option<&[EngineAttachment]>,
    ) -> Result<Value, String> {
        let acp_session_id = self.ensure_session(ui_session_id, cwd).await?;
        let acp_model = model_value(model);
        self.request(
            "session/set_config_option",
            json!({ "sessionId": acp_session_id, "configId": "model", "value": acp_model }),
        )
        .await?;
        let mut prompt = vec![json!({ "type": "text", "text": text })];
        for attachment in attachments.unwrap_or(&[]) {
            if attachment.data.is_empty() { continue; }
            if !matches!(
                attachment.mime_type.as_str(),
                "image/png" | "image/jpeg" | "image/webp" | "image/gif"
            ) {
                continue;
            }
            prompt.push(json!({
                "type": "image",
                "data": attachment.data,
                "mimeType": attachment.mime_type,
            }));
        }
        self.request(
            "session/prompt",
            json!({
                "sessionId": acp_session_id,
                "prompt": prompt
            }),
        )
        .await
    }

    /// Deliver a user message directly to a delegated child chat.
    pub async fn message_subagent(&self, ui_session_id: &str, name: &str, text: &str) -> Result<Value, String> {
        let acp_session_id = self
            .inner
            .ui_sessions
            .lock()
            .await
            .get(ui_session_id)
            .cloned()
            .ok_or_else(|| "No active session for this chat".to_string())?;
        self.request(
            "psi/subagents/message",
            json!({ "sessionId": acp_session_id, "name": name, "text": text }),
        )
        .await
    }

    /// Interrupt every delegated child in this chat's subagent tree.
    pub async fn stop_all_subagents(&self, ui_session_id: &str) -> Result<Value, String> {
        let acp_session_id = self
            .inner
            .ui_sessions
            .lock()
            .await
            .get(ui_session_id)
            .cloned()
            .ok_or_else(|| "No active session for this chat".to_string())?;
        self.request(
            "psi/subagents/stop-all",
            json!({ "sessionId": acp_session_id }),
        )
        .await
    }

    /// Add a message to the next step of a starting, running, or autonomous ACP turn.
    pub async fn steer(&self, ui_session_id: &str, text: &str) -> Result<Value, String> {
        let acp_session_id = self
            .wait_for_session(ui_session_id, Duration::from_secs(10))
            .await
            .ok_or_else(|| "No active turn to steer; the prompt is not running".to_string())?;
        self.request(
            "dsh/session/steer",
            json!({
                "sessionId": acp_session_id,
                "prompt": [{ "type": "text", "text": text }]
            }),
        )
        .await
    }

    async fn ensure_session(&self, ui_session_id: &str, cwd: Option<&str>) -> Result<String, String> {
        if let Some(existing) = self.inner.ui_sessions.lock().await.get(ui_session_id).cloned() {
            return Ok(existing);
        }
        let _creation = self.inner.session_creation.lock().await;
        if let Some(existing) = self.inner.ui_sessions.lock().await.get(ui_session_id).cloned() {
            return Ok(existing);
        }
        let workspace = self.inner.workspace.clone();
        let session_cwd = cwd
            .map(PathBuf::from)
            .unwrap_or_else(|| workspace.clone());
        if !session_cwd.is_dir() {
            return Err(format!("repository folder not found: {}", session_cwd.display()));
        }
        let mcp_servers = if self.inner.permission_mode == "read-only" {
            json!([])
        } else {
            official_mcp_servers(&workspace, &session_cwd, ui_session_id)
        };
        let result = self
            .request("session/new", json!({ "cwd": session_cwd, "mcpServers": mcp_servers }))
            .await?;
        let acp_session_id = result
            .get("sessionId")
            .and_then(Value::as_str)
            .ok_or_else(|| "DeepSeek Harness did not return a session id".to_string())?
            .to_string();
        self.inner
            .ui_sessions
            .lock()
            .await
            .insert(ui_session_id.to_string(), acp_session_id.clone());
        self.inner
            .session_cwds
            .lock()
            .await
            .insert(acp_session_id.clone(), session_cwd);
        Ok(acp_session_id)
    }

    pub async fn cancel(&self, ui_session_id: &str) -> Result<(), String> {
        let acp_session_id = self.inner.ui_sessions.lock().await.get(ui_session_id).cloned();
        let Some(acp_session_id) = acp_session_id else { return Ok(()); };
        self.notify("session/cancel", json!({ "sessionId": acp_session_id })).await
    }

    pub async fn answer_permission(&self, request_id: u64, allow: bool) -> Result<(), String> {
        let Some(sender) = self.inner.permissions.lock().await.remove(&request_id) else {
            return Ok(());
        };
        let _ = sender.send(allow);
        Ok(())
    }

    async fn wait_for_session(&self, ui_session_id: &str, timeout: Duration) -> Option<String> {
        let deadline = tokio::time::Instant::now() + timeout;
        loop {
            if let Some(existing) = self.inner.ui_sessions.lock().await.get(ui_session_id).cloned() {
                return Some(existing);
            }
            if tokio::time::Instant::now() >= deadline {
                return None;
            }
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
    }

    async fn ui_for_session(&self, acp_session_id: &str) -> Option<String> {
        let guard = self.inner.ui_sessions.lock().await;
        guard.iter().find_map(|(ui, acp)| (acp == acp_session_id).then(|| ui.clone()))
    }
}

async fn read_stdout(process: EngineProcess, stdout: tokio::process::ChildStdout) {
    let mut lines = BufReader::new(stdout).lines();
    while let Ok(Some(line)) = lines.next_line().await {
        if line.trim().is_empty() { continue; }
        let Ok(message) = serde_json::from_str::<Value>(&line) else { continue; };
        handle_message(&process, message).await;
    }
    fail_pending(&process, "DeepSeek Harness exited").await;
}

async fn read_stderr(stderr: tokio::process::ChildStderr) {
    let mut lines = BufReader::new(stderr).lines();
    while let Ok(Some(line)) = lines.next_line().await {
        if !line.trim().is_empty() {
            eprintln!("[dsh] {line}");
        }
    }
}

async fn fail_pending(process: &EngineProcess, reason: &str) {
    let mut pending = process.inner.pending.lock().await;
    for (_, sender) in pending.drain() {
        let _ = sender.send(Err(reason.to_string()));
    }
}

fn request_id(value: &Value) -> Option<u64> {
    value.as_u64().or_else(|| value.as_str()?.parse().ok())
}

async fn handle_message(process: &EngineProcess, message: Value) {
    let id = message.get("id").cloned();
    let method = message.get("method").and_then(Value::as_str);
    if let Some(method) = method {
        if let Some(id) = id {
            match method {
                "session/request_permission" => {
                    let params = message.get("params").cloned().unwrap_or(Value::Null);
                    handle_permission(process, id, params).await;
                }
                _ => {
                    let _ = process
                        .write(json!({
                            "jsonrpc": "2.0",
                            "id": id,
                            "error": { "code": -32601, "message": "method not supported by Psi Code" }
                        }))
                        .await;
                }
            }
            return;
        }
        if method == "session/update" {
            let params = message.get("params").cloned().unwrap_or(Value::Null);
            handle_update(process, params).await;
        }
        return;
    }
    let Some(id) = id.and_then(|value| request_id(&value)) else { return; };
    let Some(sender) = process.inner.pending.lock().await.remove(&id) else { return; };
    let result = if let Some(error) = message.get("error") {
        Err(error.get("message").and_then(Value::as_str).unwrap_or("engine error").to_string())
    } else {
        Ok(message.get("result").cloned().unwrap_or(Value::Null))
    };
    let _ = sender.send(result);
}

async fn handle_update(process: &EngineProcess, params: Value) {
    let session_id = params.get("sessionId").and_then(Value::as_str).unwrap_or("").to_string();
    let update = params.get("update").cloned().unwrap_or(Value::Null);
    let kind = update.get("sessionUpdate").and_then(Value::as_str).unwrap_or("");
    if kind == "tool_call" || kind == "tool_call_update" {
        if let (Some(call_id), true) = (update.get("toolCallId").and_then(Value::as_str), true) {
            let mut tools = process.inner.tools.lock().await;
            let entry = tools.entry(format!("{session_id}:{call_id}")).or_insert_with(|| json!({}));
            if let (Some(target), Some(source)) = (entry.as_object_mut(), update.as_object()) {
                for (key, value) in source {
                    target.insert(key.clone(), value.clone());
                }
            }
        }
    }
    let ui_session = process.ui_for_session(&session_id).await.or_else(|| Some(session_id.clone()));
    let payload = json!({
        "uiSessionId": ui_session,
        "sessionId": session_id,
        "update": update,
    });
    let _ = process.inner.app.emit("engine:update", payload);
}

async fn handle_permission(process: &EngineProcess, id: Value, params: Value) {
    let request_id = request_id(&id).unwrap_or(0);
    let tool_call_id = params
        .get("toolCall")
        .and_then(|tool| tool.get("toolCallId"))
        .and_then(Value::as_str)
        .unwrap_or("");
    let session_id = params.get("sessionId").and_then(Value::as_str).unwrap_or("");
    let tool = process
        .inner
        .tools
        .lock()
        .await
        .get(&format!("{session_id}:{tool_call_id}"))
        .cloned()
        .unwrap_or(Value::Null);

    if process.permission_mode() == "read-only" {
        let _ = respond_permission(process, id, if is_read_only_tool(&tool) { "allow-once" } else { "reject-once" }).await;
        return;
    }
    if process.permission_mode() == "auto" || is_safe_tool(&tool, &process.inner.workspace) {
        let _ = respond_permission(process, id, "allow-once").await;
        return;
    }

    let (tx, rx) = oneshot::channel();
    process.inner.permissions.lock().await.insert(request_id, tx);
    let ui_session = process.ui_for_session(session_id).await.or_else(|| Some(session_id.to_string()));
    let _ = process.inner.app.emit(
        "engine:permission",
        json!({
            "uiSessionId": ui_session,
            "requestId": request_id,
            "sessionId": session_id,
            "toolCall": tool,
        }),
    );
    let process_clone = process.clone();
    let id_clone = id.clone();
    tokio::spawn(async move {
        let selected = match rx.await {
            Ok(true) => "allow-once",
            _ => "reject-once",
        };
        let _ = respond_permission(&process_clone, id_clone, selected).await;
    });
}

fn is_safe_tool(tool: &Value, workspace: &Path) -> bool {
    let title = tool.get("title").and_then(Value::as_str).unwrap_or("");
    if matches!(title, "read" | "read_file" | "list" | "glob" | "search" | "grep") {
        return true;
    }
    if !matches!(title, "write" | "edit" | "write_file" | "edit_file" | "apply_patch") {
        return false;
    }
    let raw = tool.get("rawInput").cloned().unwrap_or(Value::Null);
    let candidates = ["file_path", "path", "filePath"];
    let path = candidates.iter().find_map(|key| raw.get(*key).and_then(Value::as_str));
    let Some(path) = path else { return false; };
    let path = PathBuf::from(path);
    let absolute = if path.is_absolute() { path } else { workspace.join(path) };
    absolute.starts_with(workspace)
}

fn is_read_only_tool(tool: &Value) -> bool {
    let title = tool.get("title").and_then(Value::as_str).unwrap_or("");
    matches!(
        title,
        "read" | "read_file" | "list" | "glob" | "search" | "grep" | "search_code" | "web_search"
    )
}

async fn respond_permission(process: &EngineProcess, id: Value, option_id: &str) -> Result<(), String> {
    process
        .write(json!({
            "jsonrpc": "2.0",
            "id": id,
            "result": { "outcome": { "outcome": "selected", "optionId": option_id } }
        }))
        .await
}

pub fn workspace_root() -> Result<PathBuf, String> {
    if let Some(value) = std::env::var_os("PSI_CODE_WORKSPACE") {
        return Ok(PathBuf::from(value));
    }
    let manifest = PathBuf::from(env!("CARGO_MANIFEST_DIR"));
    manifest
        .ancestors()
        .nth(4)
        .map(Path::to_path_buf)
        .ok_or_else(|| "could not find the Psi workspace root".to_string())
}

fn deepseek_key(workspace: &Path) -> Option<String> {
    if let Some(value) = std::env::var_os("DEEPSEEK_API_KEY").or_else(|| std::env::var_os("PSI_API_KEY")) {
        let value = value.to_string_lossy().trim().to_string();
        if !value.is_empty() { return Some(value); }
    }
    let text = std::fs::read_to_string(workspace.join(".env")).ok()?;
    for line in text.lines() {
        let line = line.trim();
        for prefix in ["DEEPSEEK_API_KEY=", "PSI_API_KEY="] {
            if let Some(value) = line.strip_prefix(prefix) {
                let value = value.trim().trim_matches(['"', '\'']).to_string();
                if !value.is_empty() { return Some(value); }
            }
        }
    }
    None
}

fn find_program(name: &str) -> Option<PathBuf> {
    for candidate in [format!("/opt/homebrew/bin/{name}"), format!("/usr/local/bin/{name}")] {
        let path = PathBuf::from(candidate);
        if path.is_file() { return Some(path); }
    }
    if let Some(paths) = std::env::var_os("PATH") {
        if let Some(found) = std::env::split_paths(&paths).map(|dir| dir.join(name)).find(|path| path.is_file()) {
            return Some(found);
        }
    }
    None
}

fn official_mcp_servers(workspace: &Path, session_cwd: &Path, ui_session_id: &str) -> Value {
    let Some(npx) = find_program("npx") else { return json!([]); };
    let home = std::env::var_os("HOME").map(PathBuf::from).unwrap_or_else(|| workspace.to_path_buf());
    let memory_dir = home.join(".psi").join("mcp");
    let _ = std::fs::create_dir_all(&memory_dir);
    let mut servers = vec![
        json!({
            "name": "filesystem",
            "command": npx,
            "args": ["-y", "@modelcontextprotocol/server-filesystem", session_cwd],
            "env": []
        }),
        json!({
            "name": "memory",
            "command": npx,
            "args": ["-y", "@modelcontextprotocol/server-memory"],
            "env": [{ "name": "MEMORY_FILE_PATH", "value": memory_dir.join("memory.json") }]
        }),
        json!({
            "name": "thinking",
            "command": npx,
            "args": ["-y", "@modelcontextprotocol/server-sequential-thinking"],
            "env": []
        }),
    ];
    if let Some(node) = find_program("node") {
        let knowledge_server = workspace.join("harness").join("psi-knowledge-mcp").join("index.js");
        if knowledge_server.is_file() {
            servers.push(json!({
                "name": "knowledge",
                "command": node,
                "args": [knowledge_server],
                "env": []
            }));
        }
        let questions_server = workspace.join("harness").join("psi-questions-mcp").join("index.js");
        if questions_server.is_file() {
            servers.push(json!({
                "name": "questions",
                "command": node,
                "args": [questions_server],
                "env": [{ "name": "PSI_PARENT_SESSION_ID", "value": ui_session_id }]
            }));
        }
    }
    json!(servers)
}

fn model_value(model: &str) -> String {
    let id = if model.to_lowercase().contains("pro") { "deepseek-v4-pro" } else { "deepseek-flash" };
    serde_json::to_string(&[ "deepseek-official", id ]).unwrap_or_else(|_| "[\"deepseek-official\",\"deepseek-flash\"]".to_string())
}
