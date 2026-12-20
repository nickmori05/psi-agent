use anyhow::{Context, Result};
use chrono::Utc;
use psi_core::memory::Playbook;
use rusqlite::{params, Connection, OptionalExtension};
use serde_json::{json, Value};
use std::path::Path;
use std::sync::Mutex;

use crate::episodes::Episode;

/// The durable personal profile. Lives on the VM data disk as SQLite.
/// This is intentionally local and cheap: no Cloud SQL, no external profile DB.
pub struct ProfileStore {
    conn: Mutex<Connection>,
}

impl ProfileStore {
    pub fn open(dir: &Path) -> Result<Self> {
        std::fs::create_dir_all(dir).ok();
        let path = dir.join("psi.db");
        let conn = Connection::open(&path)
            .with_context(|| format!("opening profile database {}", path.display()))?;
        Self::from_connection(conn)
    }

    pub fn in_memory() -> Self {
        let conn = Connection::open_in_memory().expect("in-memory sqlite");
        Self::from_connection(conn).expect("in-memory profile schema")
    }

    fn from_connection(conn: Connection) -> Result<Self> {
        conn.execute_batch(
            r#"
            PRAGMA journal_mode=WAL;
            PRAGMA foreign_keys=ON;
            CREATE TABLE IF NOT EXISTS profile_facts (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                category TEXT NOT NULL,
                key TEXT NOT NULL,
                value TEXT NOT NULL,
                confidence REAL NOT NULL DEFAULT 0.8,
                source TEXT NOT NULL DEFAULT 'agent',
                created_at TEXT NOT NULL,
                updated_at TEXT NOT NULL,
                UNIQUE(category, key)
            );
            CREATE TABLE IF NOT EXISTS profile_ventures (
                name TEXT PRIMARY KEY,
                role TEXT,
                description TEXT,
                goals TEXT,
                status TEXT,
                updated_at TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS profile_insights (
                topic TEXT PRIMARY KEY,
                observation TEXT NOT NULL,
                confidence REAL NOT NULL DEFAULT 0.5,
                evidence TEXT,
                updated_at TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS skills (
                name TEXT PRIMARY KEY,
                domain TEXT,
                goal TEXT,
                steps TEXT NOT NULL,
                uses INTEGER NOT NULL DEFAULT 0,
                updated_at TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS episodes (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                ts INTEGER NOT NULL,
                task TEXT NOT NULL,
                result TEXT NOT NULL,
                success INTEGER NOT NULL,
                steps INTEGER NOT NULL,
                duration_ms INTEGER NOT NULL,
                tools TEXT NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_episodes_ts ON episodes(ts DESC);
            "#,
        )?;
        Ok(Self { conn: Mutex::new(conn) })
    }

    pub fn upsert_fact(
        &self,
        category: &str,
        key: &str,
        value: &str,
        confidence: f64,
        source: &str,
    ) {
        let now = Utc::now().to_rfc3339();
        if let Ok(conn) = self.conn.lock() {
            let _ = conn.execute(
                r#"INSERT INTO profile_facts (category, key, value, confidence, source, created_at, updated_at)
                   VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?6)
                   ON CONFLICT(category, key) DO UPDATE SET
                     value=excluded.value, confidence=excluded.confidence,
                     source=excluded.source, updated_at=excluded.updated_at"#,
                params![category, key, value, confidence, source, now],
            );
        }
    }

    pub fn upsert_skill(&self, name: &str, domain: &str, goal: &str, steps: &[String], uses: u32) {
        let now = Utc::now().to_rfc3339();
        if let Ok(conn) = self.conn.lock() {
            let _ = conn.execute(
                r#"INSERT INTO skills (name, domain, goal, steps, uses, updated_at)
                   VALUES (?1, ?2, ?3, ?4, ?5, ?6)
                   ON CONFLICT(name) DO UPDATE SET
                     domain=excluded.domain, goal=excluded.goal,
                     steps=excluded.steps, uses=excluded.uses, updated_at=excluded.updated_at"#,
                params![name, domain, goal, serde_json::to_string(steps).unwrap_or_default(), uses, now],
            );
        }
    }

    pub fn delete_skill(&self, name: &str) {
        if let Ok(conn) = self.conn.lock() {
            let _ = conn.execute("DELETE FROM skills WHERE name = ?1", params![name]);
        }
    }

    pub fn upsert_venture(
        &self,
        name: &str,
        role: Option<&str>,
        description: Option<&str>,
        goals: Option<&str>,
        status: Option<&str>,
    ) {
        let now = Utc::now().to_rfc3339();
        if let Ok(conn) = self.conn.lock() {
            let _ = conn.execute(
                r#"INSERT INTO profile_ventures (name, role, description, goals, status, updated_at)
                   VALUES (?1, ?2, ?3, ?4, ?5, ?6)
                   ON CONFLICT(name) DO UPDATE SET
                     role=COALESCE(excluded.role, profile_ventures.role),
                     description=COALESCE(excluded.description, profile_ventures.description),
                     goals=COALESCE(excluded.goals, profile_ventures.goals),
                     status=COALESCE(excluded.status, profile_ventures.status),
                     updated_at=excluded.updated_at"#,
                params![name, role, description, goals, status, now],
            );
        }
    }

    pub fn upsert_insight(&self, topic: &str, observation: &str, confidence: f64, evidence: Option<&str>) {
        let now = Utc::now().to_rfc3339();
        if let Ok(conn) = self.conn.lock() {
            let _ = conn.execute(
                r#"INSERT INTO profile_insights (topic, observation, confidence, evidence, updated_at)
                   VALUES (?1, ?2, ?3, ?4, ?5)
                   ON CONFLICT(topic) DO UPDATE SET
                     observation=excluded.observation, confidence=excluded.confidence,
                     evidence=COALESCE(excluded.evidence, profile_insights.evidence),
                     updated_at=excluded.updated_at"#,
                params![topic, observation, confidence, evidence, now],
            );
        }
    }

    pub fn record_episode(&self, episode: &Episode) {
        if let Ok(conn) = self.conn.lock() {
            let _ = conn.execute(
                r#"INSERT INTO episodes (ts, task, result, success, steps, duration_ms, tools)
                   VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)"#,
                params![
                    episode.ts,
                    episode.task,
                    episode.result,
                    if episode.success { 1 } else { 0 },
                    episode.steps as i64,
                    episode.duration_ms as i64,
                    serde_json::to_string(&episode.tools).unwrap_or_else(|_| "[]".into())
                ],
            );
        }
    }

    pub fn import_memory(&self, facts: &[String], playbooks: &[Playbook], episodes: &[Episode]) {
        for fact in facts {
            self.upsert_fact("memory", fact, fact, 0.8, "memory.json");
        }
        for book in playbooks {
            self.upsert_skill(&book.title, &book.domain, &book.goal, &book.steps, book.uses);
        }
        let existing: i64 = self
            .conn
            .lock()
            .ok()
            .and_then(|c| c.query_row("SELECT COUNT(*) FROM episodes", [], |r| r.get(0)).ok())
            .unwrap_or(0);
        if existing == 0 {
            for episode in episodes {
                self.record_episode(episode);
            }
        }
    }

    pub fn summary(&self) -> String {
        let Ok(conn) = self.conn.lock() else { return String::new() };
        let mut out = String::new();

        if let Ok(mut rows) = conn.prepare(
            "SELECT category, key, value, confidence FROM profile_facts ORDER BY category, key LIMIT 120",
        ) {
            if let Ok(iter) = rows.query_map([], |r| {
                Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?, r.get::<_, String>(2)?, r.get::<_, f64>(3)?))
            }) {
                let mut any = false;
                for row in iter.flatten() {
                    if !any {
                        out.push_str("FACTS:\n");
                        any = true;
                    }
                    out.push_str(&format!("- [{}] {}: {} ({:.0}%)\n", row.0, row.1, row.2, row.3 * 100.0));
                }
            }
        }

        if let Ok(mut rows) = conn.prepare(
            "SELECT name, role, description, goals, status FROM profile_ventures ORDER BY name LIMIT 30",
        ) {
            if let Ok(iter) = rows.query_map([], |r| {
                Ok((
                    r.get::<_, String>(0)?,
                    r.get::<_, Option<String>>(1)?,
                    r.get::<_, Option<String>>(2)?,
                    r.get::<_, Option<String>>(3)?,
                    r.get::<_, Option<String>>(4)?,
                ))
            }) {
                let mut any = false;
                for row in iter.flatten() {
                    if !any {
                        out.push_str("\nVENTURES:\n");
                        any = true;
                    }
                    let detail = [row.1, row.2, row.3, row.4].into_iter().flatten().collect::<Vec<_>>().join(" | ");
                    out.push_str(&format!("- {}: {}\n", row.0, detail));
                }
            }
        }

        if let Ok(mut rows) = conn.prepare(
            "SELECT topic, observation, confidence, evidence FROM profile_insights ORDER BY confidence DESC, topic LIMIT 30",
        ) {
            if let Ok(iter) = rows.query_map([], |r| {
                Ok((
                    r.get::<_, String>(0)?,
                    r.get::<_, String>(1)?,
                    r.get::<_, f64>(2)?,
                    r.get::<_, Option<String>>(3)?,
                ))
            }) {
                let mut any = false;
                for row in iter.flatten() {
                    if !any {
                        out.push_str("\nPSYCHOLOGICAL / OPERATING HYPOTHESES:\n");
                        any = true;
                    }
                    out.push_str(&format!("- {} ({}%): {}\n", row.0, (row.2 * 100.0) as i64, row.1));
                    if let Some(evidence) = row.3 {
                        if !evidence.is_empty() {
                            out.push_str(&format!("  evidence: {}\n", evidence));
                        }
                    }
                }
            }
        }

        if let Ok(mut rows) = conn.prepare("SELECT name, domain, goal FROM skills ORDER BY uses DESC, name LIMIT 40") {
            if let Ok(iter) = rows.query_map([], |r| {
                Ok((r.get::<_, String>(0)?, r.get::<_, Option<String>>(1)?, r.get::<_, Option<String>>(2)?))
            }) {
                let mut any = false;
                for row in iter.flatten() {
                    if !any {
                        out.push_str("\nSKILLS:\n");
                        any = true;
                    }
                    out.push_str(&format!("- {} [{}]: {}\n", row.0, row.1.unwrap_or_default(), row.2.unwrap_or_default()));
                }
            }
        }

        out.chars().take(4500).collect()
    }

    pub fn json(&self) -> Value {
        let Ok(conn) = self.conn.lock() else { return json!({}) };
        let facts: Vec<Value> = conn
            .prepare("SELECT category, key, value, confidence, source, updated_at FROM profile_facts ORDER BY category, key")
            .and_then(|mut s| s.query_map([], |r| {
                Ok(json!({
                    "category": r.get::<_, String>(0)?,
                    "key": r.get::<_, String>(1)?,
                    "value": r.get::<_, String>(2)?,
                    "confidence": r.get::<_, f64>(3)?,
                    "source": r.get::<_, String>(4)?,
                    "updated_at": r.get::<_, String>(5)?,
                }))
            }).map(|i| i.flatten().collect()))
            .unwrap_or_default();
        let ventures: Vec<Value> = conn
            .prepare("SELECT name, role, description, goals, status FROM profile_ventures ORDER BY name")
            .and_then(|mut s| s.query_map([], |r| {
                Ok(json!({
                    "name": r.get::<_, String>(0)?,
                    "role": r.get::<_, Option<String>>(1)?,
                    "description": r.get::<_, Option<String>>(2)?,
                    "goals": r.get::<_, Option<String>>(3)?,
                    "status": r.get::<_, Option<String>>(4)?,
                }))
            }).map(|i| i.flatten().collect()))
            .unwrap_or_default();
        let insights: Vec<Value> = conn
            .prepare("SELECT topic, observation, confidence, evidence FROM profile_insights ORDER BY confidence DESC, topic")
            .and_then(|mut s| s.query_map([], |r| {
                Ok(json!({
                    "topic": r.get::<_, String>(0)?,
                    "observation": r.get::<_, String>(1)?,
                    "confidence": r.get::<_, f64>(2)?,
                    "evidence": r.get::<_, Option<String>>(3)?,
                }))
            }).map(|i| i.flatten().collect()))
            .unwrap_or_default();
        let skills: Vec<Value> = conn
            .prepare("SELECT name, domain, goal, steps, uses FROM skills ORDER BY uses DESC, name")
            .and_then(|mut s| s.query_map([], |r| {
                Ok(json!({
                    "name": r.get::<_, String>(0)?,
                    "domain": r.get::<_, Option<String>>(1)?,
                    "goal": r.get::<_, Option<String>>(2)?,
                    "steps": r.get::<_, String>(3)?,
                    "uses": r.get::<_, i64>(4)?,
                }))
            }).map(|i| i.flatten().collect()))
            .unwrap_or_default();
        let episode_count: i64 = conn
            .query_row("SELECT COUNT(*) FROM episodes", [], |r| r.get(0))
            .optional()
            .ok()
            .flatten()
            .unwrap_or(0);
        json!({
            "facts": facts,
            "ventures": ventures,
            "insights": insights,
            "skills": skills,
            "episodes": episode_count,
        })
    }

    pub fn seed_initial(&self) {
        // Neutral starter profile. Psi learns real facts about its user over time
        // through the `remember` tool and conversation history.
        self.upsert_fact("preference", "communication", "Direct and concise", 0.5, "default");
        self.upsert_fact("preference", "autonomy", "Act end-to-end on routine tasks; ask before irreversible actions", 0.5, "default");
        self.upsert_venture("Psi", Some("Owner"), Some("Personal AI operator that runs a cloud computer and browser on the user's behalf."), None, Some("active"));
    }
}
