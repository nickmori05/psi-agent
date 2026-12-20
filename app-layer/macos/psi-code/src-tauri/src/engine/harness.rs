use super::EngineStatus;
use std::env;
use std::path::PathBuf;

const HARNESS_ID: &str = "deepseek-harness";
const HARNESS_NAME: &str = "DeepSeek Harness";

/// The harness is the agent engine. Today this only locates its CLI so the
/// native shell can report availability. The ACP session bridge comes next.
pub fn status() -> EngineStatus {
    match find_binary() {
        Some(path) => EngineStatus {
            id: HARNESS_ID,
            name: HARNESS_NAME,
            available: true,
            binary: Some(path.display().to_string()),
            detail: "Harness CLI found. ACP transport wiring is next.".into(),
        },
        None => EngineStatus {
            id: HARNESS_ID,
            name: HARNESS_NAME,
            available: false,
            binary: None,
            detail: "No `dsh` binary found. Set PSI_HARNESS_BIN to the DeepSeek Harness CLI path.".into(),
        },
    }
}

pub fn find_binary() -> Option<PathBuf> {
    env::var_os("PSI_HARNESS_BIN")
        .map(PathBuf::from)
        .or_else(|| env::var_os("DSH_BIN").map(PathBuf::from))
        .or_else(|| find_on_path("dsh"))
        .or_else(|| {
            let bundled = PathBuf::from("/Applications/DeepSeek Harness.app/Contents/Resources/runtime/cli/bin/dsh");
            bundled.is_file().then_some(bundled)
        })
        .filter(|path| path.is_file())
}

fn find_on_path(name: &str) -> Option<PathBuf> {
    let paths = env::var_os("PATH")?;
    env::split_paths(&paths)
        .map(|dir| dir.join(name))
        .find(|candidate| candidate.is_file())
}
