use std::{
    collections::HashMap,
    fs,
    io::{Read, Write},
    sync::{Arc, Mutex},
};

use portable_pty::{native_pty_system, Child, CommandBuilder, MasterPty, PtySize};
use serde_json::{json, Value};
use tauri::{AppHandle, Emitter};

const MAX_TERMINAL_BUFFER: usize = 512 * 1024;

pub struct TerminalManager {
    sessions: Mutex<HashMap<String, Arc<TerminalSession>>>,
}

impl TerminalManager {
    pub fn new() -> Self {
        Self {
            sessions: Mutex::new(HashMap::new()),
        }
    }

    pub fn ensure(&self, app: Option<AppHandle>, cwd: String) -> Result<Value, String> {
        let directory = fs::canonicalize(&cwd).map_err(|error| format!("could not open repo folder: {error}"))?;
        if !directory.is_dir() {
            return Err(format!("not a directory: {}", directory.display()));
        }
        let id = directory.to_string_lossy().to_string();
        let mut sessions = self.sessions.lock().map_err(|_| "terminal lock poisoned".to_string())?;
        if let Some(session) = sessions.get(&id) {
            let exited = session
                .child
                .lock()
                .ok()
                .and_then(|mut child| child.try_wait().ok())
                .flatten()
                .is_some();
            if !exited {
                return Ok(session.info());
            }
            sessions.remove(&id);
        }

        let shell = std::env::var("SHELL").unwrap_or_else(|_| "/bin/zsh".to_string());
        let pair = native_pty_system()
            .openpty(PtySize {
                rows: 24,
                cols: 80,
                pixel_width: 0,
                pixel_height: 0,
            })
            .map_err(|error| format!("could not create terminal: {error}"))?;
        let mut command = CommandBuilder::new(&shell);
        command.arg("-l");
        command.cwd(&directory);
        command.env("TERM", "xterm-256color");
        command.env("COLORTERM", "truecolor");
        let child = pair
            .slave
            .spawn_command(command)
            .map_err(|error| format!("could not start shell: {error}"))?;
        drop(pair.slave);

        let mut reader = pair
            .master
            .try_clone_reader()
            .map_err(|error| format!("could not read terminal: {error}"))?;
        let writer = pair
            .master
            .take_writer()
            .map_err(|error| format!("could not write terminal: {error}"))?;
        let buffer = Arc::new(Mutex::new(Vec::<u8>::new()));
        let session = Arc::new(TerminalSession {
            id: id.clone(),
            cwd: id.clone(),
            shell: shell.clone(),
            writer: Mutex::new(writer),
            master: Mutex::new(pair.master),
            child: Mutex::new(child),
            buffer: buffer.clone(),
        });

        let thread_id = id.clone();
        let thread_buffer = buffer;
        let thread_app = app;
        std::thread::Builder::new()
            .name("psi-code-terminal".to_string())
            .spawn(move || {
                let mut chunk = [0_u8; 8192];
                loop {
                    match reader.read(&mut chunk) {
                        Ok(0) | Err(_) => break,
                        Ok(count) => {
                            {
                                let mut stored = thread_buffer.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
                                stored.extend_from_slice(&chunk[..count]);
                                let excess = stored.len().saturating_sub(MAX_TERMINAL_BUFFER);
                                if excess > 0 {
                                    stored.drain(..excess);
                                }
                            }
                            if let Some(app) = thread_app.as_ref() {
                                let data = String::from_utf8_lossy(&chunk[..count]).to_string();
                                let _ = app.emit(
                                    "terminal:output",
                                    json!({ "id": thread_id, "data": data }),
                                );
                            }
                        }
                    }
                }
            })
            .map_err(|error| format!("could not start terminal reader: {error}"))?;

        sessions.insert(id, session.clone());
        Ok(session.info())
    }

    pub fn write(&self, id: &str, data: &str) -> Result<(), String> {
        let session = self.session(id)?;
        let mut writer = session.writer.lock().map_err(|_| "terminal writer poisoned".to_string())?;
        writer
            .write_all(data.as_bytes())
            .and_then(|_| writer.flush())
            .map_err(|error| format!("terminal write failed: {error}"))
    }

    pub fn resize(&self, id: &str, rows: u16, cols: u16) -> Result<(), String> {
        let session = self.session(id)?;
        let master = session.master.lock().map_err(|_| "terminal master poisoned".to_string())?;
        master
            .resize(PtySize {
                rows: rows.clamp(2, 500),
                cols: cols.clamp(2, 1000),
                pixel_width: 0,
                pixel_height: 0,
            })
            .map_err(|error| format!("terminal resize failed: {error}"))
    }

    pub fn close(&self, id: &str) -> Result<(), String> {
        let mut sessions = self.sessions.lock().map_err(|_| "terminal lock poisoned".to_string())?;
        if let Some(session) = sessions.remove(id) {
            if let Ok(mut child) = session.child.lock() {
                let _ = child.kill();
            }
        }
        Ok(())
    }

    #[cfg(test)]
    pub fn buffer(&self, id: &str) -> Option<String> {
        let session = self.session(id).ok()?;
        let buffer = session.buffer.lock().ok()?;
        Some(String::from_utf8_lossy(&buffer).to_string())
    }

    fn session(&self, id: &str) -> Result<Arc<TerminalSession>, String> {
        self.sessions
            .lock()
            .map_err(|_| "terminal lock poisoned".to_string())?
            .get(id)
            .cloned()
            .ok_or_else(|| "terminal session not found".to_string())
    }
}

impl Drop for TerminalManager {
    fn drop(&mut self) {
        if let Ok(sessions) = self.sessions.lock() {
            for session in sessions.values() {
                if let Ok(mut child) = session.child.lock() {
                    let _ = child.kill();
                }
            }
        }
    }
}

struct TerminalSession {
    id: String,
    cwd: String,
    shell: String,
    writer: Mutex<Box<dyn Write + Send>>,
    master: Mutex<Box<dyn MasterPty + Send>>,
    child: Mutex<Box<dyn Child + Send>>,
    buffer: Arc<Mutex<Vec<u8>>>,
}

impl TerminalSession {
    fn info(&self) -> Value {
        let buffer = self
            .buffer
            .lock()
            .map(|stored| String::from_utf8_lossy(&stored).to_string())
            .unwrap_or_default();
        json!({
            "id": self.id,
            "cwd": self.cwd,
            "shell": self.shell,
            "buffer": buffer,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::{Duration, Instant};

    #[test]
    fn terminal_runs_in_requested_directory() {
        let directory = std::env::temp_dir().join(format!("psi-code-terminal-test-{}", std::process::id()));
        fs::create_dir_all(&directory).expect("create temp repo");
        let manager = TerminalManager::new();
        let info = manager
            .ensure(None, directory.to_string_lossy().to_string())
            .expect("start terminal");
        let id = info.get("id").and_then(Value::as_str).expect("terminal id").to_string();
        manager
            .write(&id, "printf '__PSI_PWD__%s__\\n' \"$PWD\"\n")
            .expect("write command");
        let expected = format!("__PSI_PWD__{}__", fs::canonicalize(&directory).unwrap().display());
        let deadline = Instant::now() + Duration::from_secs(8);
        let mut transcript = String::new();
        while Instant::now() < deadline {
            transcript = manager.buffer(&id).unwrap_or_default();
            if transcript.contains(&expected) {
                break;
            }
            std::thread::sleep(Duration::from_millis(50));
        }
        manager.close(&id).expect("close terminal");
        let _ = fs::remove_dir_all(&directory);
        assert!(transcript.contains(&expected), "terminal transcript did not report requested cwd: {transcript}");
    }
}
