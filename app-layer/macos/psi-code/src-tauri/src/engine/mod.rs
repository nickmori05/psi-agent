mod harness;
pub mod manager;

use serde::Serialize;
pub use manager::{workspace_root, EngineAttachment, EngineManager};

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct EngineStatus {
    pub id: &'static str,
    pub name: &'static str,
    pub available: bool,
    pub binary: Option<String>,
    pub detail: String,
}

pub fn status() -> EngineStatus {
    harness::status()
}
