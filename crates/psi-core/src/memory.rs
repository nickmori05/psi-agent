use serde::{Deserialize, Serialize};
use std::path::PathBuf;

/// A learned, repeatable flow for a site. Refs and pixels are deliberately not
/// stored — those go stale. Stable semantic anchors + prose survive redesigns.
#[derive(Clone, Debug, Serialize, Deserialize, Default)]
pub struct Playbook {
    pub title: String,
    pub domain: String,
    pub goal: String,
    pub steps: Vec<String>,
    #[serde(default)]
    pub notes: String,
    #[serde(default)]
    pub uses: u32,
    #[serde(default)]
    pub updated: String,
}

#[derive(Clone, Debug, Serialize, Deserialize, Default)]
pub struct Store {
    #[serde(default)]
    pub facts: Vec<String>,
    #[serde(default)]
    pub playbooks: Vec<Playbook>,
}

pub struct Memory {
    path: PathBuf,
    store: Store,
}

impl Memory {
    pub fn open(dir: &std::path::Path) -> Self {
        let path = dir.join("memory.json");
        let store = std::fs::read_to_string(&path)
            .ok()
            .and_then(|s| serde_json::from_str(&s).ok())
            .unwrap_or_default();
        Self { path, store }
    }

    pub fn facts(&self) -> Vec<String> {
        self.store.facts.clone()
    }

    pub fn add_fact(&mut self, fact: &str) {
        let fact = fact.trim();
        if fact.is_empty() {
            return;
        }
        if self.store.facts.iter().any(|f| f.eq_ignore_ascii_case(fact)) {
            return;
        }
        // Keep the store bounded and newest-relevant.
        if self.store.facts.len() >= 200 {
            self.store.facts.remove(0);
        }
        self.store.facts.push(fact.to_string());
        self.save();
    }

    pub fn upsert_playbook(&mut self, mut p: Playbook) {
        if p.title.trim().is_empty() || p.steps.is_empty() {
            return;
        }
        p.updated = chrono::Utc::now().to_rfc3339();
        if let Some(existing) = self
            .store
            .playbooks
            .iter_mut()
            .find(|x| x.domain.eq_ignore_ascii_case(&p.domain) && x.title.eq_ignore_ascii_case(&p.title))
        {
            p.uses = existing.uses + 1;
            *existing = p;
        } else {
            if self.store.playbooks.len() >= 100 {
                self.store.playbooks.remove(0);
            }
            self.store.playbooks.push(p);
        }
        self.save();
    }

    pub fn all_playbooks(&self) -> &[Playbook] {
        &self.store.playbooks
    }

    pub fn remove_playbook(&mut self, title: &str) -> bool {
        let before = self.store.playbooks.len();
        self.store.playbooks.retain(|p| !p.title.eq_ignore_ascii_case(title));
        let removed = self.store.playbooks.len() != before;
        if removed {
            self.save();
        }
        removed
    }

    pub fn relevant(&self, query: &str, limit: usize) -> Vec<Playbook> {
        let q = tokens(query);
        if q.is_empty() {
            return Vec::new();
        }
        let mut scored: Vec<(usize, &Playbook)> = self
            .store
            .playbooks
            .iter()
            .map(|p| {
                let hay = format!("{} {} {} {}", p.title, p.domain, p.goal, p.steps.join(" "));
                let hay = tokens(&hay);
                let score = q.iter().filter(|t| hay.contains(t)).count() + p.uses as usize / 10;
                (score, p)
            })
            .filter(|(s, _)| *s > 0)
            .collect();
        scored.sort_by(|a, b| b.0.cmp(&a.0));
        scored.into_iter().take(limit).map(|(_, p)| p.clone()).collect()
    }

    fn save(&self) {
        if let Ok(json) = serde_json::to_string_pretty(&self.store) {
            let tmp = self.path.with_extension("json.tmp");
            if std::fs::write(&tmp, json).is_ok() {
                let _ = std::fs::rename(&tmp, &self.path);
            }
        }
    }
}

fn tokens(s: &str) -> Vec<String> {
    const STOP: &[&str] = &[
        "the", "and", "for", "with", "that", "this", "from", "into", "your", "you", "are", "was",
        "have", "has", "not", "but", "can", "will", "just", "get", "got", "all", "out", "his",
        "her", "its", "our", "their", "then", "than", "when", "what", "how", "who", "why",
    ];
    s.to_lowercase()
        .split(|c: char| !c.is_alphanumeric())
        .filter(|t| t.len() > 2 && !STOP.contains(t))
        .map(|t| t.to_string())
        .collect()
}
