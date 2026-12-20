use anyhow::Result;
use serde::{Deserialize, Serialize};
use std::io::Write;
use std::path::PathBuf;

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Episode {
    pub ts: i64,
    pub task: String,
    pub result: String,
    pub success: bool,
    pub steps: usize,
    pub duration_ms: u64,
    #[serde(default)]
    pub tools: Vec<String>,
}

pub struct Episodes {
    path: PathBuf,
}

impl Episodes {
    pub fn open(dir: &std::path::Path) -> Self {
        Self { path: dir.join("episodes.jsonl") }
    }

    pub fn append(&self, episode: &Episode) {
        if let Ok(line) = serde_json::to_string(episode) {
            if let Ok(mut file) = std::fs::OpenOptions::new()
                .create(true)
                .append(true)
                .open(&self.path)
            {
                let _ = writeln!(file, "{line}");
            }
        }
    }

    pub fn search(&self, query: &str, limit: usize) -> Vec<Episode> {
        let Ok(raw) = std::fs::read_to_string(&self.path) else {
            return Vec::new();
        };
        let tokens = tokens(query);
        let mut scored: Vec<(usize, Episode)> = raw
            .lines()
            .rev()
            .take(500)
            .filter_map(|line| serde_json::from_str::<Episode>(line).ok())
            .map(|episode| {
                let hay = format!("{} {}", episode.task, episode.result).to_lowercase();
                let score = if tokens.is_empty() {
                    0
                } else {
                    tokens.iter().filter(|t| hay.contains(*t)).count()
                };
                (score, episode)
            })
            .filter(|(score, _)| tokens.is_empty() || *score > 0)
            .collect();
        scored.sort_by(|a, b| b.0.cmp(&a.0).then_with(|| b.1.ts.cmp(&a.1.ts)));
        scored.into_iter().take(limit).map(|(_, e)| e).collect()
    }
}

fn tokens(s: &str) -> Vec<String> {
    const STOP: &[&str] = &[
        "the", "and", "for", "with", "that", "this", "from", "into", "your", "you", "are", "was",
        "have", "has", "not", "but", "can", "will", "just", "get", "got", "all", "out", "how",
        "what", "when", "where", "which", "please", "check", "run",
    ];
    s.to_lowercase()
        .split(|c: char| !c.is_alphanumeric())
        .filter(|t| t.len() > 2 && !STOP.contains(t))
        .map(|t| t.to_string())
        .collect()
}
