mod engine;
mod files;
mod terminal;

use engine::{EngineAttachment, EngineManager, EngineStatus};
use terminal::TerminalManager;
use serde::Serialize;
use serde_json::Value;
use std::{fs, path::PathBuf};
use tauri::{AppHandle, State};

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct CloudConfig {
    url: String,
    token: String,
}

#[tauri::command]
fn engine_status() -> EngineStatus {
    engine::status()
}

#[tauri::command]
fn workspace_root() -> Result<String, String> {
    engine::workspace_root().map(|path| path.to_string_lossy().to_string())
}

#[tauri::command]
fn cloud_config() -> Option<CloudConfig> {
    let home = std::env::var_os("HOME")?;
    let path = PathBuf::from(home).join(".psi").join("cloud").join("config.json");
    let value: Value = serde_json::from_str(&fs::read_to_string(path).ok()?).ok()?;
    let url = value.get("url")?.as_str()?.trim().trim_end_matches('/').to_string();
    let token = value.get("token")?.as_str()?.trim().to_string();
    if url.is_empty() || token.is_empty() {
        return None;
    }
    Some(CloudConfig { url, token })
}

#[tauri::command]
fn open_external(url: String) -> Result<(), String> {
    if !url.starts_with("http://") && !url.starts_with("https://") {
        return Err("Only http and https URLs can be opened".to_string());
    }
    #[cfg(target_os = "macos")]
    {
        std::process::Command::new("open")
            .arg(&url)
            .spawn()
            .map_err(|error| format!("Could not open browser: {error}"))?;
        Ok(())
    }
    #[cfg(not(target_os = "macos"))]
    {
        let _ = url;
        Err("Opening external URLs is only implemented on macOS".to_string())
    }
}

#[tauri::command]
async fn engine_start(
    app: AppHandle,
    state: State<'_, EngineManager>,
    permission_mode: String,
) -> Result<(), String> {
    state.ensure(app, &permission_mode).await.map(|_| ())
}

#[tauri::command]
async fn engine_prompt(
    app: AppHandle,
    state: State<'_, EngineManager>,
    permission_mode: String,
    ui_session_id: String,
    text: String,
    model: String,
    cwd: Option<String>,
    attachments: Option<Vec<EngineAttachment>>,
) -> Result<Value, String> {
    let process = state.ensure(app, &permission_mode).await?;
    process.prompt(&ui_session_id, &text, &model, cwd.as_deref(), attachments.as_deref()).await
}

#[tauri::command]
async fn engine_side_prompt(
    app: AppHandle,
    state: State<'_, EngineManager>,
    ui_session_id: String,
    text: String,
    model: String,
    cwd: Option<String>,
    attachments: Option<Vec<EngineAttachment>>,
) -> Result<Value, String> {
    let process = state.ensure_read_only(app).await?;
    process.prompt(&ui_session_id, &text, &model, cwd.as_deref(), attachments.as_deref()).await
}

#[tauri::command]
async fn engine_steer(
    state: State<'_, EngineManager>,
    ui_session_id: String,
    text: String,
) -> Result<Value, String> {
    let process = state
        .current()
        .await
        .ok_or_else(|| "DeepSeek Harness is not running".to_string())?;
    process.steer(&ui_session_id, &text).await
}

#[tauri::command]
async fn engine_cancel(state: State<'_, EngineManager>, ui_session_id: String) -> Result<(), String> {
    if let Some(process) = state.current().await {
        process.cancel(&ui_session_id).await?;
    }
    Ok(())
}

#[tauri::command]
async fn engine_subagent_message(state: State<'_, EngineManager>, ui_session_id: String, name: String, text: String) -> Result<Value, String> {
    let process = state.current().await.ok_or_else(|| "DeepSeek Harness is not running".to_string())?;
    process.message_subagent(&ui_session_id, &name, &text).await
}

#[tauri::command]
async fn engine_subagents_stop_all(state: State<'_, EngineManager>, ui_session_id: String) -> Result<Value, String> {
    let process = state.current().await.ok_or_else(|| "DeepSeek Harness is not running".to_string())?;
    process.stop_all_subagents(&ui_session_id).await
}

#[tauri::command]
async fn engine_side_cancel(state: State<'_, EngineManager>, ui_session_id: String) -> Result<(), String> {
    if let Some(process) = state.current_side().await {
        process.cancel(&ui_session_id).await?;
    }
    Ok(())
}

#[tauri::command]
async fn engine_permission_response(
    state: State<'_, EngineManager>,
    request_id: u64,
    allow: bool,
) -> Result<(), String> {
    if let Some(process) = state.current().await {
        process.answer_permission(request_id, allow).await?;
    }
    Ok(())
}

#[tauri::command]
fn terminal_ensure(app: AppHandle, state: State<'_, TerminalManager>, cwd: String) -> Result<Value, String> {
    state.ensure(Some(app), cwd)
}

#[tauri::command]
fn terminal_write(state: State<'_, TerminalManager>, id: String, data: String) -> Result<(), String> {
    state.write(&id, &data)
}

#[tauri::command]
fn terminal_resize(state: State<'_, TerminalManager>, id: String, rows: u16, cols: u16) -> Result<(), String> {
    state.resize(&id, rows, cols)
}

#[tauri::command]
fn terminal_close(state: State<'_, TerminalManager>, id: String) -> Result<(), String> {
    state.close(&id)
}

#[tauri::command]
async fn engine_stop(state: State<'_, EngineManager>) -> Result<(), String> {
    state.stop().await;
    Ok(())
}


fn questions_dir() -> Result<PathBuf, String> {
    let home = std::env::var_os("HOME").map(PathBuf::from).ok_or_else(|| "no home directory".to_string())?;
    let dir = home.join(".psi").join("questions");
    fs::create_dir_all(&dir).map_err(|error| error.to_string())?;
    Ok(dir)
}

#[tauri::command]
fn list_agent_questions() -> Result<Vec<Value>, String> {
    let dir = questions_dir()?;
    let mut questions = Vec::new();
    for entry in fs::read_dir(&dir).map_err(|error| error.to_string())?.flatten() {
        let name = entry.file_name().to_string_lossy().to_string();
        if !name.ends_with(".json") || name.ends_with(".answer.json") { continue; }
        let id = name.trim_end_matches(".json").to_string();
        if dir.join(format!("{id}.answer.json")).exists() { continue; }
        let Ok(text) = fs::read_to_string(entry.path()) else { continue; };
        if let Ok(value) = serde_json::from_str::<Value>(&text) {
            questions.push(value);
        }
    }
    questions.sort_by_key(|value| value.get("createdAt").and_then(Value::as_u64).unwrap_or(0));
    Ok(questions)
}

#[tauri::command]
fn answer_agent_question(id: String, answers: Value) -> Result<(), String> {
    if id.is_empty() || !id.chars().all(|character| character.is_ascii_alphanumeric() || character == '-' || character == '_') {
        return Err("invalid question id".to_string());
    }
    let dir = questions_dir()?;
    let body = serde_json::json!({ "id": id, "answers": answers });
    fs::write(dir.join(format!("{id}.answer.json")), serde_json::to_vec(&body).map_err(|error| error.to_string())?)
        .map_err(|error| error.to_string())?;
    Ok(())
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    tauri::Builder::default()
        .plugin(tauri_plugin_dialog::init())
        .manage(EngineManager::new())
        .manage(TerminalManager::new())
        .invoke_handler(tauri::generate_handler![
            engine_status,
            workspace_root,
            cloud_config,
            open_external,
            engine_start,
            engine_prompt,
            engine_side_prompt,
            engine_side_cancel,
            engine_steer,
            engine_subagents_stop_all,
            engine_subagent_message,
            engine_cancel,
            engine_permission_response,
            terminal_ensure,
            terminal_write,
            terminal_resize,
            terminal_close,
            files::list_repo_files,
            files::read_repo_file,
            engine_stop,
            list_agent_questions,
            answer_agent_question
        ])
        .run(tauri::generate_context!())
        .expect("error while running Psi Code");
}
