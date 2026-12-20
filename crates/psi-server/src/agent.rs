use anyhow::{bail, Context, Result};
use base64::Engine;
use serde_json::{json, Value};
use std::collections::VecDeque;
use std::sync::Mutex as StdMutex;
use std::process::Stdio;
use std::sync::atomic::{AtomicBool, AtomicI64, AtomicU32, Ordering};
use std::sync::Arc;
use std::time::Duration;
use tokio::io::AsyncWriteExt;
use tokio::sync::{broadcast, Mutex, RwLock};

use psi_browser::{Browser, PageInfo};
use psi_core::memory::{Memory, Playbook};
use psi_core::prompts::{system_prompt, DISTILL_PROMPT};
use psi_core::{Config, Event, Llm, Message, Status, ToolCall, ToolSpec};
use crate::episodes::{Episode, Episodes};
use crate::profile::ProfileStore;
use crate::vault::Vault;

pub struct Agent {
    pub cfg: Arc<Config>,
    pub browser: Arc<Browser>,
    pub llm: Option<Arc<Llm>>,
    pub tx: broadcast::Sender<Event>,
    pub status: RwLock<Status>,
    pub steer: Mutex<VecDeque<String>>,
    pub stop: AtomicBool,
    pub history: Mutex<Vec<Message>>,
    pub task: RwLock<Option<String>>,
    pub memory: Mutex<Memory>,
    pub last_url: RwLock<Option<String>>,
    pub last_title: RwLock<Option<String>>,
    pub last_activity: AtomicI64,
    pub history_file: std::path::PathBuf,
    vault: Vault,
    sensitive: AtomicBool,
    browser_restarts: AtomicU32,
    episodes: Episodes,
    profile: Arc<ProfileStore>,
    episode_tools: StdMutex<Vec<String>>,
    recent: StdMutex<VecDeque<Event>>,
}

impl Agent {
    pub fn new(cfg: Arc<Config>, browser: Arc<Browser>) -> Arc<Self> {
        let (tx, _) = broadcast::channel(1024);
        let llm = if cfg.mock { None } else { Llm::new(&cfg).map(Arc::new) };
        let memory = Memory::open(&cfg.data_dir);
        let history_file = cfg.history_file.clone();
        let data_dir = cfg.data_dir.clone();
        let episodes = Episodes::open(&data_dir);
        let profile = ProfileStore::open(&data_dir).unwrap_or_else(|e| {
            tracing::error!("profile db: {e:#}; using in-memory");
            ProfileStore::in_memory()
        });
        profile.import_memory(&memory.facts(), memory.all_playbooks(), &episodes.search("", 500));
        profile.seed_initial();
        let history = std::fs::read_to_string(&history_file)
            .ok()
            .and_then(|s| serde_json::from_str::<Vec<Message>>(&s).ok())
            .unwrap_or_default();
        let cookie_sync = crate::cookies::CookieSync::new(browser.clone());
        tokio::spawn(async move {
            cookie_sync.run().await;
        });
        Arc::new(Self {
            cfg,
            browser,
            llm,
            tx,
            status: RwLock::new(Status::Idle),
            steer: Mutex::new(VecDeque::new()),
            stop: AtomicBool::new(false),
            history: Mutex::new(history),
            task: RwLock::new(None),
            memory: Mutex::new(memory),
            last_url: RwLock::new(None),
            last_title: RwLock::new(None),
            last_activity: AtomicI64::new(chrono::Utc::now().timestamp()),
            history_file,
            vault: Vault::new(),
            sensitive: AtomicBool::new(false),
            browser_restarts: AtomicU32::new(0),
            episodes,
            profile: Arc::new(profile),
            episode_tools: StdMutex::new(Vec::new()),
            recent: StdMutex::new(VecDeque::new()),
        })
    }

    pub fn touch(&self) {
        self.last_activity.store(chrono::Utc::now().timestamp(), Ordering::Relaxed);
    }

    pub fn last_activity(&self) -> i64 {
        self.last_activity.load(Ordering::Relaxed)
    }

    pub fn emit(&self, event: Event) {
        if let Ok(mut recent) = self.recent.lock() {
            if recent.len() >= 800 {
                recent.pop_front();
            }
            recent.push_back(event.clone());
        }
        let _ = self.tx.send(event);
    }

    pub fn recent_events(&self) -> Vec<Event> {
        self.recent.lock().map(|r| r.iter().cloned().collect()).unwrap_or_default()
    }

    pub async fn is_busy(&self) -> bool {
        matches!(*self.status.read().await, Status::Running | Status::Waiting)
    }

    pub async fn submit(self: &Arc<Self>, text: String) -> std::result::Result<(), &'static str> {
        if self.is_busy().await {
            return Err("busy");
        }
        self.touch();
        self.sensitive.store(false, Ordering::Relaxed);
        if let Ok(mut tools) = self.episode_tools.lock() {
            tools.clear();
        }
        self.stop.store(false, Ordering::Relaxed);
        let task_id = crate::fastpath::task_marker_id(&text);
        let clean_text = crate::fastpath::strip_task_marker(&text);
        let text = if clean_text.is_empty() { text.trim().to_string() } else { clean_text };
        *self.task.write().await = Some(text.clone());
        *self.status.write().await = Status::Running;
        if let Some(id) = task_id {
            self.emit(Event::Task { id });
        }
        self.emit(Event::Status { status: Status::Running, detail: None });

        let me = Arc::clone(self);
        tokio::spawn(async move {
            if let Err(e) = me.run(text).await {
                me.emit(Event::Error { message: format!("{e:#}") });
            }
            me.stop.store(false, Ordering::Relaxed);
            *me.task.write().await = None;
            *me.status.write().await = Status::Idle;
            me.touch();
            me.emit(Event::Status { status: Status::Idle, detail: None });
        });
        Ok(())
    }

    pub async fn steer(&self, text: String) {
        self.touch();
        self.steer.lock().await.push_back(text);
    }

    pub fn request_stop(&self) {
        self.stop.store(true, Ordering::Relaxed);
    }

    async fn run(self: &Arc<Self>, task: String) -> Result<()> {
        self.browser.foreground().await;
        let started = std::time::Instant::now();
        let facts = { self.memory.lock().await.facts() };
        let playbooks = { self.memory.lock().await.relevant(&task, 4) };
        let profile_summary = self.profile.summary();
        let mut messages = vec![Message::system(system_prompt(&facts, &playbooks, &profile_summary))];
        {
            let history = self.history.lock().await;
            messages.extend(history.iter().cloned());
        }
        messages.push(Message::user(task.clone()));

        let mut final_text: Option<String> = None;
        let mut completed = false;
        let mut steps = 0usize;
        let mut last_progress = 0usize;
        let mut progress_hash = 0u64;
        let mut stalled = false;
        let mut hit_cap = false;
        let mut captcha_started: Option<std::time::Instant> = None;

        for step in 0..self.cfg.max_steps {
            if let Some(started_at) = captcha_started {
                if started_at.elapsed() > Duration::from_secs(180) {
                    final_text = Some("CAPTCHA did not clear within 180 seconds, so I stopped instead of looping. Tell me to retry or take over.".to_string());
                    break;
                }
            }
            if started.elapsed().as_secs() > self.cfg.max_task_secs {
                final_text = Some(format!(
                    "Stopped at the {}s task deadline instead of running indefinitely. Tell me to continue or narrow the target.",
                    self.cfg.max_task_secs
                ));
                break;
            }
            match self.browser.ensure_healthy().await {
                Ok(true) => {
                    let n = self.browser_restarts.fetch_add(1, Ordering::Relaxed) + 1;
                    if n > 3 {
                        final_text = Some("Chrome is crashing repeatedly on this task, so I stopped instead of looping forever. Tell me to retry or narrow the target.".to_string());
                        break;
                    }
                }
                Ok(false) => {}
                Err(e) => {
                    final_text = Some(format!("Browser connection lost and could not be restored: {e:#}"));
                    break;
                }
            }
            if self.stop.load(Ordering::Relaxed) {
                final_text = Some("Stopped.".into());
                break;
            }
            steps = step + 1;

            if step == 0 {
                match crate::fastpath::parse_task(&task) {
                    Some(command) => match self.exec_fast_command(command).await {
                        Ok(answer) => {
                            final_text = Some(answer);
                            completed = true;
                            break;
                        }
                        Err(e) => {
                            tracing::debug!("fast path failed; falling back to planner: {e:#}");
                        }
                    },
                    None => {}
                }
            }

            let steers: Vec<String> = { self.steer.lock().await.drain(..).collect() };
            for s in steers {
                messages.push(Message::user(format!("[from the user, mid-task] {s}")));
            }

            prune_images(&mut messages);
            compact(&mut messages);

            let turn = self.turn(&messages).await?;

            if turn.usage.completion_tokens > 0 {
                let secs = turn.elapsed.as_secs_f64().max(0.001);
                self.emit(Event::Stats {
                    tokens: turn.usage.completion_tokens,
                    tps: turn.usage.completion_tokens as f64 / secs,
                    ttft_ms: turn.ttft.as_millis() as u64,
                    prompt_tokens: turn.usage.prompt_tokens,
                    cache_hit_tokens: turn.usage.cache_hit_tokens,
                    cache_miss_tokens: turn.usage.cache_miss_tokens,
                });
            }

            if !turn.content.trim().is_empty() {
                self.emit(Event::Assistant { text: turn.content.clone() });
            }

            if turn.tool_calls.is_empty() {
                final_text = Some(if turn.content.trim().is_empty() {
                    "Done.".to_string()
                } else {
                    turn.content.trim().to_string()
                });
                completed = true;
                break;
            }

            messages.push(Message::assistant_calls(turn.content.clone(), turn.tool_calls.clone()));

            let mut finished = false;
            let mut round_hash = std::collections::hash_map::DefaultHasher::new();
            use std::hash::{Hash, Hasher};
            for call in &turn.tool_calls {
                if self.stop.load(Ordering::Relaxed) {
                    break;
                }
                let mut args = parse_args(&call.function.arguments);
                if self.sensitive.load(Ordering::Relaxed) {
                    args = redact_tool_args(&call.function.name, args);
                }
                self.emit(Event::ToolCall {
                    id: call.id.clone(),
                    name: call.function.name.clone(),
                    args,
                });

                if let Ok(mut tools) = self.episode_tools.lock() {
                    if !tools.iter().any(|t| t == &call.function.name) {
                        tools.push(call.function.name.clone());
                    }
                }
                let outcome = self.exec_tool(call).await;

                self.emit(Event::ToolResult {
                    id: call.id.clone(),
                    name: call.function.name.clone(),
                    ok: !outcome.text.starts_with("ERROR:"),
                    summary: outcome
                        .summary
                        .clone()
                        .unwrap_or_else(|| summarize(&outcome.text)),
                });

                call.function.name.hash(&mut round_hash);
                outcome.text.hash(&mut round_hash);
                if outcome.text.contains("CAPTCHA DETECTED") {
                    if captcha_started.is_none() {
                        captcha_started = Some(std::time::Instant::now());
                    }
                } else if outcome.text.starts_with("URL:") {
                    captcha_started = None;
                }
                let attached = outcome.image.clone();
                messages.push(Message::tool(call.id.clone(), outcome.text));
                if let Some(data) = attached {
                    messages.push(Message::image(
                        "Current desktop screenshot (1920x1080). Coordinates you click are in this same space.",
                        data,
                    ));
                }

                if outcome.done {
                    final_text = Some(outcome.answer.unwrap_or_default());
                    completed = true;
                    finished = true;
                    break;
                }
            }
            if finished {
                break;
            }

            let digest = round_hash.finish();
            if digest != progress_hash {
                progress_hash = digest;
                last_progress = step;
            } else if step.saturating_sub(last_progress) >= 12 {
                stalled = true;
                final_text = Some(format!(
                    "No measurable progress for {} steps, so I stopped instead of burning the budget. Tell me to keep going or give me a narrower target.",
                    step - last_progress
                ));
                break;
            }

            if self.stop.load(Ordering::Relaxed) {
                final_text = Some("Stopped.".into());
                break;
            }
        }

        let final_text = final_text.unwrap_or_else(|| {
            if stalled {
                "Stopped after a long run without measurable progress. Tell me to keep going or give me a narrower target.".to_string()
            } else {
                hit_cap = true;
                format!(
                    "Hit the {}-step safety limit before finishing. Tell me to keep going, or give me a narrower target.",
                    self.cfg.max_steps
                )
            }
        });
        let _ = hit_cap;

        self.touch();
        let elapsed_ms = started.elapsed().as_millis() as u64;
        let tools = self.episode_tools.lock().map(|t| t.clone()).unwrap_or_default();
        let episode = Episode {
            ts: chrono::Utc::now().timestamp(),
            task: task.clone(),
            result: final_text.chars().take(1200).collect(),
            success: completed,
            steps,
            duration_ms: elapsed_ms,
            tools,
        };
        self.episodes.append(&episode);
        self.profile.record_episode(&episode);
        self.emit(Event::Done {
            text: final_text.clone(),
            elapsed_ms,
            steps,
        });

        {
            let mut history = self.history.lock().await;
            history.push(Message::user(task.clone()));
            history.push(Message::assistant(final_text.clone()));
            if history.len() > 20 {
                let drain = history.len() - 20;
                history.drain(0..drain);
            }
        }
        self.persist_history().await;

        if steps >= 3 && completed && self.llm.is_some() {
            self.clone().spawn_distill(messages.clone(), task.clone());
        }
        let agent = Arc::clone(self);
        tokio::spawn(async move {
            tokio::time::sleep(Duration::from_secs(5)).await;
            if matches!(&*agent.status.read().await, Status::Idle) {
                if let Err(e) = agent.browser.cleanup_desktop().await {
                    tracing::debug!("desktop cleanup: {e:#}");
                }
            }
        });
        Ok(())
    }

    async fn turn(&self, messages: &[Message]) -> Result<psi_core::AssistantTurn> {
        match &self.llm {
            Some(llm) => {
                let tx = self.tx.clone();
                let mut on_delta = move |d: &str| {
                    let _ = tx.send(Event::AssistantDelta { text: d.to_string() });
                };
                llm.stream(messages, &tools(), &self.cfg.model, &mut on_delta).await
            }
            None => Ok(mock_turn(messages)),
        }
    }

    async fn refresh_nav(&self) -> Result<PageInfo> {
        let info = self.browser.page_info().await?;
        *self.last_url.write().await = Some(info.url.clone());
        *self.last_title.write().await = Some(info.title.clone());
        self.emit(Event::Nav { url: info.url.clone(), title: info.title.clone() });
        Ok(info)
    }

    async fn exec_tool(&self, call: &ToolCall) -> ToolOutcome {
        self.touch();
        let name = call.function.name.as_str();
        let args = parse_args(&call.function.arguments);
        let result = self.dispatch(name, &args).await;
        match result {
            Ok(o) => o,
            Err(e) => ToolOutcome {
                text: format!("ERROR: {e:#}"),
                done: false,
                answer: None,
                image: None,
                summary: None,
            },
        }
    }

    async fn dispatch(&self, name: &str, args: &Value) -> Result<ToolOutcome> {
        match name {
            "profile_get" => {
                let summary = self.profile.summary();
                Ok(ToolOutcome::text(if summary.is_empty() { "Profile is empty." } else { &summary }))
            }

            "profile_update" => {
                let category = arg_str(args, "category").context("profile_update requires category")?;
                let key = arg_str(args, "key").context("profile_update requires key")?;
                let value = arg_str(args, "value").context("profile_update requires value")?;
                let confidence = args.get("confidence").and_then(|v| v.as_f64()).unwrap_or(0.8);
                self.profile.upsert_fact(category, key, value, confidence.clamp(0.0, 1.0), "agent");
                Ok(ToolOutcome::text(format!("Profile updated: [{category}] {key}")))
            }

            "profile_insight" => {
                let topic = arg_str(args, "topic").context("profile_insight requires topic")?;
                let observation = arg_str(args, "observation").context("profile_insight requires observation")?;
                let confidence = args.get("confidence").and_then(|v| v.as_f64()).unwrap_or(0.5);
                let evidence = arg_str(args, "evidence");
                self.profile.upsert_insight(topic, observation, confidence.clamp(0.0, 1.0), evidence);
                Ok(ToolOutcome::text(format!("Insight recorded: {topic}")))
            }

            "profile_venture" => {
                let name = arg_str(args, "name").context("profile_venture requires name")?;
                self.profile.upsert_venture(
                    name,
                    arg_str(args, "role"),
                    arg_str(args, "description"),
                    arg_str(args, "goals"),
                    arg_str(args, "status"),
                );
                Ok(ToolOutcome::text(format!("Venture updated: {name}")))
            }

            "skill_list" => {
                let memory = self.memory.lock().await;
                let books = memory.all_playbooks();
                if books.is_empty() {
                    return Ok(ToolOutcome::text("No skills saved yet."));
                }
                let mut out = String::new();
                for p in books {
                    out.push_str(&format!("- {} ({}) — {}\n", p.title, p.domain, p.goal));
                    for (i, step) in p.steps.iter().enumerate().take(8) {
                        out.push_str(&format!("  {}. {}\n", i + 1, step));
                    }
                }
                Ok(ToolOutcome::text(out))
            }

            "skill_save" => {
                let name = arg_str(args, "name").context("skill_save requires name")?;
                let steps: Vec<String> = args["steps"]
                    .as_array()
                    .map(|a| a.iter().filter_map(|v| v.as_str().map(|s| s.to_string())).collect())
                    .unwrap_or_default();
                if steps.is_empty() {
                    bail!("skill_save requires steps");
                }
                let domain = arg_str(args, "domain").unwrap_or("general").to_string();
                let trigger = arg_str(args, "trigger").unwrap_or(name).to_string();
                let mut memory = self.memory.lock().await;
                let steps_for_db = steps.clone();
                memory.upsert_playbook(Playbook {
                    title: name.to_string(),
                    domain: domain.clone(),
                    goal: trigger.clone(),
                    steps,
                    ..Default::default()
                });
                self.profile.upsert_skill(name, &domain, &trigger, &steps_for_db, 0);
                Ok(ToolOutcome::text(format!("Saved skill {name}.")))
            }

            "skill_delete" => {
                let name = arg_str(args, "name").context("skill_delete requires name")?;
                let mut memory = self.memory.lock().await;
                let removed = memory.remove_playbook(name);
                self.profile.delete_skill(name);
                Ok(ToolOutcome::text(if removed { format!("Deleted skill {name}.") } else { format!("No skill named {name}.") }))
            }

            "recall" => {
                let query = arg_str(args, "query").unwrap_or("");
                let mut out = String::new();
                let episodes = self.episodes.search(query, 5);
                if !episodes.is_empty() {
                    out.push_str("PAST TASKS:\n");
                    for e in episodes {
                        let when = chrono::DateTime::from_timestamp(e.ts, 0)
                            .map(|d| d.format("%Y-%m-%d %H:%M").to_string())
                            .unwrap_or_default();
                        out.push_str(&format!(
                            "- [{}] {}{} → {}\n",
                            when,
                            e.task,
                            if e.success { "" } else { " (incomplete)" },
                            e.result.replace('\n', " ").chars().take(260).collect::<String>()
                        ));
                    }
                }
                let playbooks = self.memory.lock().await.relevant(query, 3);
                if !playbooks.is_empty() {
                    out.push_str("\nPLAYBOOKS:\n");
                    for p in playbooks {
                        out.push_str(&format!("- {} ({}): {}\n", p.title, p.domain, p.steps.join(" → ")));
                    }
                }
                if out.is_empty() {
                    out.push_str("Nothing relevant in memory yet.");
                }
                Ok(ToolOutcome::text(out))
            }

            "batch" => {
                let actions = args["actions"].as_array().context("batch requires actions")?;
                if actions.is_empty() || actions.len() > 12 {
                    bail!("batch needs 1-12 actions");
                }
                let mut log = String::new();
                for (i, action) in actions.iter().enumerate() {
                    let action_name = action["action"].as_str().context("each batch item needs action")?;
                    let mut sub = action.clone();
                    if let Some(obj) = sub.as_object_mut() {
                        obj.remove("action");
                    }
                    match self.batch_action(action_name, &sub).await {
                        Ok(text) => log.push_str(&format!("{}. {} ok — {}\n", i + 1, action_name, summarize(&text))),
                        Err(e) => {
                            log.push_str(&format!("{}. {} FAILED — {e:#}\n", i + 1, action_name));
                            break;
                        }
                    }
                }
                let snap = self.browser.snapshot().await?;
                Ok(ToolOutcome::text(format!("Batch complete.\n{}\n{}", log, snap.render())))
            }

            "schedule_task" => {
                let base = self.cfg.control_url.as_deref().context("scheduling is not configured")?;
                let token = self.cfg.control_token.as_deref().context("scheduling is not configured")?;
                let task = arg_str(args, "task").context("schedule_task requires task")?;
                let kind = arg_str(args, "kind").context("schedule_task requires kind")?;
                let time = arg_str(args, "time").context("schedule_task requires time")?;
                let mut body = json!({ "task": task, "kind": kind, "time": time });
                if let Some(day) = args.get("weekday").and_then(|v| v.as_u64()) {
                    body["weekday"] = json!(day);
                }
                if let Some(date) = arg_str(args, "date") {
                    body["date"] = json!(date);
                }
                let resp = reqwest::Client::new()
                    .post(format!("{}/schedules", base.trim_end_matches('/')))
                    .bearer_auth(token)
                    .json(&body)
                    .send()
                    .await
                    .context("calling scheduler")?;
                let status = resp.status();
                let text = resp.text().await.unwrap_or_default();
                if !status.is_success() {
                    bail!("scheduler {status}: {text}");
                }
                Ok(ToolOutcome::text(text))
            }

            "list_schedules" => {
                let base = self.cfg.control_url.as_deref().context("scheduling is not configured")?;
                let token = self.cfg.control_token.as_deref().context("scheduling is not configured")?;
                let resp = reqwest::Client::new()
                    .get(format!("{}/schedules", base.trim_end_matches('/')))
                    .bearer_auth(token)
                    .send()
                    .await
                    .context("calling scheduler")?;
                let status = resp.status();
                let text = resp.text().await.unwrap_or_default();
                if !status.is_success() {
                    bail!("scheduler {status}: {text}");
                }
                Ok(ToolOutcome::text(text))
            }

            "append_schedule" => {
                let base = self.cfg.control_url.as_deref().context("scheduling is not configured")?;
                let token = self.cfg.control_token.as_deref().context("scheduling is not configured")?;
                let id = arg_str(args, "id").context("append_schedule requires id")?;
                let task = arg_str(args, "task").context("append_schedule requires task")?;
                let resp = reqwest::Client::new()
                    .post(format!("{}/schedules/{}/append", base.trim_end_matches('/'), id))
                    .bearer_auth(token)
                    .json(&json!({ "task": task }))
                    .send()
                    .await
                    .context("calling scheduler")?;
                let status = resp.status();
                let text = resp.text().await.unwrap_or_default();
                if !status.is_success() {
                    bail!("scheduler {status}: {text}");
                }
                Ok(ToolOutcome::text(text))
            }

            "cancel_schedule" => {
                let base = self.cfg.control_url.as_deref().context("scheduling is not configured")?;
                let token = self.cfg.control_token.as_deref().context("scheduling is not configured")?;
                let id = arg_str(args, "id").context("cancel_schedule requires id")?;
                let resp = reqwest::Client::new()
                    .delete(format!("{}/schedules/{}", base.trim_end_matches('/'), id))
                    .bearer_auth(token)
                    .send()
                    .await
                    .context("calling scheduler")?;
                let status = resp.status();
                let text = resp.text().await.unwrap_or_default();
                if !status.is_success() {
                    bail!("scheduler {status}: {text}");
                }
                Ok(ToolOutcome::text(text))
            }

            "vault_list" => {
                let names = self.vault.list().await?;
                Ok(ToolOutcome::text(if names.is_empty() {
                    "The vault is empty.".to_string()
                } else {
                    names.join("\n")
                }))
            }

            "mail_accounts" => {
                let v = self.gmail_accounts().await?;
                Ok(ToolOutcome::text(serde_json::to_string_pretty(&v)?))
            }

            "mail_search" => {
                let mut a: Vec<String> = vec!["search".into()];
                if let Some(q) = arg_str(args, "query") {
                    a.push("--query".into()); a.push(q.into());
                }
                if let Some(limit) = args.get("limit").and_then(|v| v.as_u64()) {
                    a.push("--limit".into()); a.push(limit.to_string());
                }
                if let Some(mailbox) = arg_str(args, "mailbox") {
                    a.push("--mailbox".into()); a.push(mailbox.into());
                }
                let v = self.gmail(&a, arg_str(args, "account")).await?;
                Ok(ToolOutcome::text(serde_json::to_string_pretty(&v)?))
            }

            "mail_read" => {
                let uid = arg_str(args, "uid").context("mail_read requires uid")?;
                let mut a = vec!["read".to_string(), "--uid".to_string(), uid.to_string()];
                if let Some(mailbox) = arg_str(args, "mailbox") {
                    a.push("--mailbox".into()); a.push(mailbox.into());
                }
                let v = self.gmail(&a, arg_str(args, "account")).await?;
                Ok(ToolOutcome::text(serde_json::to_string_pretty(&v)?))
            }

            "mail_send" => {
                let to = arg_str(args, "to").context("mail_send requires to")?;
                let subject = arg_str(args, "subject").context("mail_send requires subject")?;
                let body = arg_str(args, "body").context("mail_send requires body")?;
                let a = vec![
                    "send".to_string(),
                    "--to".to_string(), to.to_string(),
                    "--subject".to_string(), subject.to_string(),
                    "--body".to_string(), body.to_string(),
                ];
                let v = self.gmail(&a, arg_str(args, "account")).await?;
                Ok(ToolOutcome::text(serde_json::to_string_pretty(&v)?))
            }

            "vault_find" => {
                let query = arg_str(args, "query").context("vault_find requires query")?;
                let hits = self.vault.find(query).await?;
                if hits.is_empty() {
                    let names = self.vault.list().await?;
                    Ok(ToolOutcome::text(format!(
                        "No match for \"{query}\". Known entries: {}",
                        if names.is_empty() { "(none)".to_string() } else { names.join(", ") }
                    )))
                } else {
                    let mut out = String::new();
                    for (i, c) in hits.iter().enumerate() {
                        out.push_str(&format!(
                            "[{}] {}  service=\"{}\"  url=\"{}\"  login={}  totp={}  score={}\n",
                            i + 1,
                            c.name,
                            c.service,
                            c.url,
                            c.login_kind,
                            if c.totp { "yes" } else { "no" },
                            c.score
                        ));
                    }
                    Ok(ToolOutcome::text(out))
                }
            }

            "vault_get" => {
                self.sensitive.store(true, Ordering::Relaxed);
                let name = arg_str(args, "name").context("vault_get requires name")?;
                let body = self.vault.get(name).await?;
                Ok(ToolOutcome {
                    text: body,
                    done: false,
                    answer: None,
                    image: None,
                    summary: Some(format!("credential for {name} retrieved (value hidden)")),
                })
            }

            "totp" => {
                self.sensitive.store(true, Ordering::Relaxed);
                let name = arg_str(args, "name").context("totp requires name")?;
                let body = self.vault.get(name).await?;
                let v: Value = serde_json::from_str(&body).context("credential is not JSON")?;
                let seed = v["totp"].as_str().context("no totp seed in this entry")?;
                let out = tokio::process::Command::new("oathtool")
                    .args(["--totp", "-b", seed])
                    .output()
                    .await
                    .context("running oathtool")?;
                if !out.status.success() {
                    bail!("oathtool: {}", String::from_utf8_lossy(&out.stderr));
                }
                let code = String::from_utf8_lossy(&out.stdout).trim().to_string();
                Ok(ToolOutcome {
                    text: format!("TOTP code: {code} (valid ~30s). Enter it now."),
                    done: false,
                    answer: None,
                    image: None,
                    summary: Some("2FA code generated (value hidden)".to_string()),
                })
            }

            "shell" => {
                let command = arg_str(args, "command").context("shell requires command")?;
                let cwd = arg_str(args, "cwd")
                    .map(|s| s.to_string())
                    .unwrap_or_else(|| self.cfg.workspace_dir.to_string_lossy().to_string());
                let cwd = cwd.as_str();
                let secs = args.get("timeout_secs").and_then(|v| v.as_u64()).unwrap_or(120).clamp(1, 600);
                let out = self.shell_cmd(command, cwd, secs).await?;
                Ok(ToolOutcome::text(out))
            }

            "desktop_screenshot" => {
                let (data, note) = if let (Some(x), Some(y), Some(w), Some(h)) = (
                    args.get("x").and_then(|v| v.as_i64()),
                    args.get("y").and_then(|v| v.as_i64()),
                    args.get("w").and_then(|v| v.as_i64()),
                    args.get("h").and_then(|v| v.as_i64()),
                ) {
                    (self.desktop_shot_region(x, y, w, h).await?, format!("Desktop crop {w}x{h} at {x},{y} attached (zoomed 2x; click coords remain full-screen)."))
                } else {
                    (self.desktop_shot().await?, "Desktop screenshot attached (1920x1080).".into())
                };
                Ok(ToolOutcome {
                    text: note,
                    done: false,
                    answer: None,
                    image: Some(data),
                    summary: None,
                })
            }

            "desktop_click" => {
                let x = args.get("x").and_then(|v| v.as_i64()).context("desktop_click requires x")?;
                let y = args.get("y").and_then(|v| v.as_i64()).context("desktop_click requires y")?;
                let button = args.get("button").and_then(|v| v.as_u64()).unwrap_or(1);
                self.xdotool(vec![
                    "mousemove".into(), x.to_string(), y.to_string(),
                    "click".into(), button.to_string(),
                ]).await?;
                tokio::time::sleep(Duration::from_millis(350)).await;
                Ok(ToolOutcome::text(format!("Clicked at {x},{y} (button {button}).")))
            }

            "desktop_type" => {
                let text = arg_str(args, "text").context("desktop_type requires text")?;
                self.xdotool(vec![
                    "type".into(), "--delay".into(), "22".into(), "--clearmodifiers".into(),
                    "--".into(), text.to_string(),
                ]).await?;
                Ok(ToolOutcome::text(format!("Typed {} characters.", text.chars().count())))
            }

            "desktop_key" => {
                let keys = arg_str(args, "keys").context("desktop_key requires keys")?;
                self.xdotool(vec!["key".into(), "--clearmodifiers".into(), keys.to_string()]).await?;
                tokio::time::sleep(Duration::from_millis(200)).await;
                Ok(ToolOutcome::text(format!("Pressed {keys}.")))
            }

            "windows" => {
                let out = self.wmctrl_list().await?;
                Ok(ToolOutcome::text(if out.trim().is_empty() { "No windows.".into() } else { out }))
            }

            "open_app" => {
                let app = arg_str(args, "app").context("open_app requires app")?;
                let cwd = self.cfg.workspace_dir.to_string_lossy().to_string();
                self.shell_cmd(
                    &format!("setsid {} >/dev/null 2>&1 &", app),
                    &cwd,
                    5,
                ).await.ok();
                tokio::time::sleep(Duration::from_millis(1200)).await;
                Ok(ToolOutcome::text(format!("Launched: {app}")))
            }

            "clipboard" => {
                if let Some(text) = arg_str(args, "text") {
                    self.set_clipboard(text).await?;
                    Ok(ToolOutcome::text("Clipboard updated."))
                } else {
                    let out = self.get_clipboard().await?;
                    Ok(ToolOutcome::text(out))
                }
            }

            "navigate" => {
                let url = arg_str(args, "url").context("navigate requires url")?;
                let snap = self.browser.navigate(url).await?;
                *self.last_url.write().await = Some(snap.url.clone());
                *self.last_title.write().await = Some(snap.title.clone());
                self.emit(Event::Nav { url: snap.url.clone(), title: snap.title.clone() });
                Ok(ToolOutcome::text(snap.render()))
            }

            "snapshot" => {
                let snap = self.browser.snapshot().await?;
                self.emit(Event::Nav { url: snap.url.clone(), title: snap.title.clone() });
                Ok(ToolOutcome::text(snap.render()))
            }

            "click" => {
                let before = self.last_url.read().await.clone();
                if let Some(r) = args.get("ref").and_then(|v| v.as_u64()) {
                    self.browser.click_ref(r as usize).await?;
                } else if let Some(t) = arg_str(args, "text") {
                    self.browser.click_text(t).await?;
                } else if let (Some(x), Some(y)) = (
                    args.get("x").and_then(|v| v.as_f64()),
                    args.get("y").and_then(|v| v.as_f64()),
                ) {
                    self.browser.click_xy(x, y).await?;
                } else {
                    anyhow::bail!("click requires ref, text, or x/y");
                }
                let info = self.refresh_nav().await?;
                if before.as_deref() != Some(info.url.as_str()) {
                    let snap = self.browser.snapshot().await?;
                    return Ok(ToolOutcome::text(format!(
                        "Clicked. Navigated to a new page.\n{}",
                        snap.render()
                    )));
                }
                Ok(ToolOutcome::text(format!(
                    "Clicked. url={} title={}",
                    info.url, info.title
                )))
            }

            "type" => {
                let text = arg_str(args, "text").context("type requires text")?;
                let r = args.get("ref").and_then(|v| v.as_u64()).map(|v| v as usize);
                let clear = args.get("clear").and_then(|v| v.as_bool()).unwrap_or(false);
                let submit = args.get("submit").and_then(|v| v.as_bool()).unwrap_or(false);
                self.browser.type_text(text, r, clear, submit).await?;
                let info = self.refresh_nav().await?;
                Ok(ToolOutcome::text(format!("Typed. url={} title={}", info.url, info.title)))
            }

            "press" => {
                let key = arg_str(args, "key").context("press requires key")?;
                self.browser.press(key).await?;
                let info = self.refresh_nav().await?;
                Ok(ToolOutcome::text(format!("Pressed {key}. url={} title={}", info.url, info.title)))
            }

            "fill" => {
                let r = args.get("ref").and_then(|v| v.as_u64()).context("fill requires ref")? as usize;
                let value = arg_str(args, "value").context("fill requires value")?;
                self.browser.fill_ref(r, value).await?;
                Ok(ToolOutcome::text(format!("Filled ref [{r}].")))
            }

            "dialog" => {
                let accept = args.get("accept").and_then(|v| v.as_bool()).unwrap_or(true);
                self.browser.dialog(accept).await?;
                Ok(ToolOutcome::text(if accept { "Accepted dialog." } else { "Dismissed dialog." }))
            }

            "upload" => {
                let r = args.get("ref").and_then(|v| v.as_u64()).context("upload requires ref")? as usize;
                let path = arg_str(args, "path").context("upload requires path")?;
                self.browser.upload_file(r, path).await?;
                Ok(ToolOutcome::text(format!("Uploaded {path} to ref [{r}]")))
            }

            "scroll" => {
                let dy = args.get("dy").and_then(|v| v.as_f64()).unwrap_or(600.0);
                self.browser.scroll(dy).await?;
                Ok(ToolOutcome::text(format!("Scrolled {dy}px.")))
            }

            "read_text" => {
                let text = self.browser.read_text().await?;
                Ok(ToolOutcome::text(text))
            }

            "web_search" => {
                let Some(llm) = &self.llm else {
                    anyhow::bail!("web_search needs an API key");
                };
                let query = arg_str(args, "query").context("web_search requires query")?;
                let count = args.get("count").and_then(|v| v.as_u64()).unwrap_or(6) as u32;
                let v = llm.search(query, count).await?;
                let mut out = String::new();
                for (i, r) in v["results"].as_array().cloned().unwrap_or_default().iter().enumerate() {
                    out.push_str(&format!(
                        "[{}] {}\n    {}\n    {}\n",
                        i + 1,
                        r["title"].as_str().unwrap_or(""),
                        r["url"].as_str().unwrap_or(""),
                        r["summary"].as_str().unwrap_or(r["snippet"].as_str().unwrap_or(""))
                    ));
                }
                if out.is_empty() {
                    out.push_str("No results.");
                }
                Ok(ToolOutcome::text(out))
            }

            "fetch_url" => {
                let Some(llm) = &self.llm else {
                    anyhow::bail!("fetch_url needs an API key");
                };
                let url = arg_str(args, "url").context("fetch_url requires url")?;
                let v = llm.fetch_page(url).await?;
                let content = v["content"].as_str().unwrap_or("");
                Ok(ToolOutcome::text(format!(
                    "TITLE: {}\n\n{}",
                    v["title"].as_str().unwrap_or(""),
                    content.chars().take(12_000).collect::<String>()
                )))
            }

            "screenshot" => {
                self.browser.screenshot().await?;
                Ok(ToolOutcome::text("Screenshot captured; the user can see the live browser."))
            }

            "tabs" => {
                let action = arg_str(args, "action").unwrap_or("list");
                match action {
                    "list" => {
                        let tabs = self.browser.tabs_list().await?;
                        Ok(ToolOutcome::text(
                            serde_json::to_string_pretty(&tabs).unwrap_or_default(),
                        ))
                    }
                    "new" => {
                        let url = arg_str(args, "url").unwrap_or("about:blank");
                        self.browser.tab_new(url).await?;
                        let snap = self.browser.snapshot().await?;
                        Ok(ToolOutcome::text(snap.render()))
                    }
                    "switch" => {
                        let i = args.get("index").and_then(|v| v.as_u64()).unwrap_or(0) as usize;
                        self.browser.tab_switch(i).await?;
                        let snap = self.browser.snapshot().await?;
                        Ok(ToolOutcome::text(snap.render()))
                    }
                    "close" => {
                        let i = args.get("index").and_then(|v| v.as_u64()).unwrap_or(0) as usize;
                        self.browser.tab_close(i).await?;
                        Ok(ToolOutcome::text("Tab closed."))
                    }
                    other => anyhow::bail!("unknown tabs action: {other}"),
                }
            }

            "wait" => {
                if let Some(text) = arg_str(args, "for_text") {
                    let ms = args.get("timeout_ms").and_then(|v| v.as_u64()).unwrap_or(10_000);
                    let found = self.browser.wait_for_text(text, Duration::from_millis(ms)).await?;
                    Ok(ToolOutcome::text(if found {
                        format!("Found \"{text}\".")
                    } else {
                        format!("Timed out after {ms}ms waiting for \"{text}\".")
                    }))
                } else {
                    let ms = args.get("ms").and_then(|v| v.as_u64()).unwrap_or(1000).min(30_000);
                    tokio::time::sleep(Duration::from_millis(ms)).await;
                    Ok(ToolOutcome::text(format!("Waited {ms}ms.")))
                }
            }

            "remember" => {
                let fact = arg_str(args, "fact").context("remember requires fact")?;
                self.memory.lock().await.add_fact(fact);
                self.profile.upsert_fact("memory", fact, fact, 0.9, "user");
                Ok(ToolOutcome::text("Noted."))
            }

            "ask_user" => {
                let question = arg_str(args, "question").context("ask_user requires question")?;
                self.emit(Event::Ask { question: question.to_string() });
                *self.status.write().await = Status::Waiting;
                self.emit(Event::Status { status: Status::Waiting, detail: Some(question.to_string()) });

                let deadline = tokio::time::Instant::now() + Duration::from_secs(300);
                let mut answer = None;
                while tokio::time::Instant::now() < deadline {
                    if self.stop.load(Ordering::Relaxed) {
                        break;
                    }
                    if let Some(a) = self.steer.lock().await.pop_front() {
                        answer = Some(a);
                        break;
                    }
                    tokio::time::sleep(Duration::from_millis(250)).await;
                }

                *self.status.write().await = Status::Running;
                self.emit(Event::Status { status: Status::Running, detail: None });

                Ok(ToolOutcome::text(match answer {
                    Some(a) => format!("User replied: {a}"),
                    None => "No reply from the user (timed out or stopped).".to_string(),
                }))
            }

            "done" => {
                let answer = arg_str(args, "answer").unwrap_or("Done.").to_string();
                Ok(ToolOutcome { text: "Task finished.".into(), done: true, answer: Some(answer), image: None, summary: None })
            }

            other => anyhow::bail!("unknown tool: {other}"),
        }
    }

    /// Execute an explicitly deterministic browser command without the model.
    /// Returns `Ok(None)` when the text is not a supported fast command.
    pub async fn fast_command(&self, text: &str) -> Result<Option<String>> {
        let Some(command) = crate::fastpath::parse_task(text) else {
            return Ok(None);
        };
        if self.is_busy().await {
            bail!("busy");
        }
        self.touch();
        self.exec_fast_command(command).await.map(Some)
    }

    async fn exec_fast_command(&self, command: crate::fastpath::FastCommand) -> Result<String> {
        let id = format!("fast-{}", chrono::Utc::now().timestamp_millis());
        let (name, args) = match &command {
            crate::fastpath::FastCommand::Navigate(url) => ("navigate", json!({ "url": url })),
            crate::fastpath::FastCommand::Back => ("go_back", json!({})),
            crate::fastpath::FastCommand::Forward => ("go_forward", json!({})),
            crate::fastpath::FastCommand::Reload => ("reload", json!({})),
            crate::fastpath::FastCommand::Scroll(dy) => ("scroll", json!({ "dy": dy })),
            crate::fastpath::FastCommand::NewTab => ("tabs", json!({ "action": "new" })),
            crate::fastpath::FastCommand::ListTabs => ("tabs", json!({ "action": "list" })),
        };
        self.emit(Event::ToolCall { id: id.clone(), name: name.to_string(), args });
        let result = match &command {
            crate::fastpath::FastCommand::Navigate(url) => {
                let snap = self.browser.navigate(url).await?;
                *self.last_url.write().await = Some(snap.url.clone());
                *self.last_title.write().await = Some(snap.title.clone());
                self.emit(Event::Nav { url: snap.url.clone(), title: snap.title.clone() });
                let title = if snap.title.trim().is_empty() { &snap.url } else { &snap.title };
                Ok(format!("Opened {title} — {}.", snap.url))
            }
            crate::fastpath::FastCommand::Back => {
                self.browser.go_back().await?;
                let info = self.refresh_nav().await?;
                Ok(format!("Went back to {} — {}.", info.title, info.url))
            }
            crate::fastpath::FastCommand::Forward => {
                self.browser.go_forward().await?;
                let info = self.refresh_nav().await?;
                Ok(format!("Went forward to {} — {}.", info.title, info.url))
            }
            crate::fastpath::FastCommand::Reload => {
                self.browser.reload().await?;
                let info = self.refresh_nav().await?;
                Ok(format!("Reloaded {} — {}.", info.title, info.url))
            }
            crate::fastpath::FastCommand::Scroll(dy) => {
                self.browser.scroll(*dy).await?;
                Ok(if *dy >= 0.0 { "Scrolled down.".to_string() } else { "Scrolled up.".to_string() })
            }
            crate::fastpath::FastCommand::NewTab => {
                self.browser.tab_new("about:blank").await?;
                let info = self.refresh_nav().await?;
                Ok(format!("Opened a new tab — {}.", info.url))
            }
            crate::fastpath::FastCommand::ListTabs => {
                let tabs = self.browser.tabs_list().await?;
                if tabs.is_empty() {
                    Ok("No tabs are open.".to_string())
                } else {
                    Ok(tabs.iter().enumerate().map(|(i, tab)| format!(
                        "{}. {} — {}",
                        i + 1,
                        tab["title"].as_str().unwrap_or(""),
                        tab["url"].as_str().unwrap_or("")
                    )).collect::<Vec<_>>().join("\n"))
                }
            }
        };
        match &result {
            Ok(text) => {
                self.emit(Event::ToolResult {
                    id,
                    name: name.to_string(),
                    ok: true,
                    summary: text.chars().take(160).collect(),
                });
                if let Ok(mut tools) = self.episode_tools.lock() {
                    if !tools.iter().any(|t| t == name) {
                        tools.push(name.to_string());
                    }
                }
            }
            Err(error) => {
                self.emit(Event::ToolResult {
                    id,
                    name: name.to_string(),
                    ok: false,
                    summary: format!("ERROR: {error:#}"),
                });
            }
        }
        result
    }

    pub async fn note(&self, text: &str) {
        {
            let mut history = self.history.lock().await;
            history.push(Message::user(text.to_string()));
            if history.len() > 20 {
                let drain = history.len() - 20;
                history.drain(0..drain);
            }
        }
        self.persist_history().await;
        self.touch();
    }

    pub fn profile_json(&self) -> serde_json::Value {
        self.profile.json()
    }

    pub async fn persist_history(&self) {
        let snapshot = self.history.lock().await.clone();
        if let Ok(json) = serde_json::to_string_pretty(&snapshot) {
            let _ = std::fs::write(&self.history_file, json);
        }
    }

    pub async fn clear_history(&self) {
        self.history.lock().await.clear();
        let _ = std::fs::remove_file(&self.history_file);
    }

    pub async fn history_json(&self) -> Value {
        let history = self.history.lock().await;
        Value::Array(
            history
                .iter()
                .map(|m| serde_json::json!({ "role": m.role, "text": m.text() }))
                .collect(),
        )
    }

    async fn batch_action(&self, name: &str, args: &Value) -> Result<String> {
        match name {
            "navigate" => {
                let url = arg_str(args, "url").context("navigate requires url")?;
                let snap = self.browser.navigate(url).await?;
                Ok(format!("navigated to {}", snap.url))
            }
            "click" => {
                if let Some(r) = args.get("ref").and_then(|v| v.as_u64()) {
                    self.browser.click_ref(r as usize).await?;
                } else if let Some(t) = arg_str(args, "text") {
                    self.browser.click_text(t).await?;
                } else if let (Some(x), Some(y)) = (
                    args.get("x").and_then(|v| v.as_f64()),
                    args.get("y").and_then(|v| v.as_f64()),
                ) {
                    self.browser.click_xy(x, y).await?;
                } else {
                    bail!("click requires ref, text, or x/y");
                }
                Ok("clicked".into())
            }
            "type" => {
                let text = arg_str(args, "text").context("type requires text")?;
                let r = args.get("ref").and_then(|v| v.as_u64()).map(|v| v as usize);
                let clear = args.get("clear").and_then(|v| v.as_bool()).unwrap_or(false);
                let submit = args.get("submit").and_then(|v| v.as_bool()).unwrap_or(false);
                self.browser.type_text(text, r, clear, submit).await?;
                Ok(format!("typed {} chars", text.chars().count()))
            }
            "fill" => {
                let r = args.get("ref").and_then(|v| v.as_u64()).context("fill requires ref")? as usize;
                let value = arg_str(args, "value").context("fill requires value")?;
                self.browser.fill_ref(r, value).await?;
                Ok(format!("filled {r}"))
            }
            "press" => {
                let key = arg_str(args, "key").context("press requires key")?;
                self.browser.press(key).await?;
                Ok(format!("pressed {key}"))
            }
            "upload" => {
                let r = args.get("ref").and_then(|v| v.as_u64()).context("upload requires ref")? as usize;
                let path = arg_str(args, "path").context("upload requires path")?;
                self.browser.upload_file(r, path).await?;
                Ok(format!("Uploaded {path} to ref [{r}]"))
            }

            "scroll" => {
                let dy = args.get("dy").and_then(|v| v.as_f64()).unwrap_or(600.0);
                self.browser.scroll(dy).await?;
                Ok(format!("scrolled {dy}"))
            }
            "wait" => {
                if let Some(text) = arg_str(args, "for_text") {
                    let ms = args.get("timeout_ms").and_then(|v| v.as_u64()).unwrap_or(10_000);
                    let found = self.browser.wait_for_text(text, Duration::from_millis(ms)).await?;
                    Ok(if found { format!("found {text}") } else { format!("timed out waiting for {text}") })
                } else {
                    let ms = args.get("ms").and_then(|v| v.as_u64()).unwrap_or(1000).min(30_000);
                    tokio::time::sleep(Duration::from_millis(ms)).await;
                    Ok(format!("waited {ms}ms"))
                }
            }
            "read_text" => self.browser.read_text().await,
            "snapshot" => {
                self.browser.snapshot().await?;
                Ok("snapshot taken".into())
            }
            other => bail!("batch does not support {other}"),
        }
    }

    async fn gmail_accounts(&self) -> Result<Value> {
        let accounts = crate::google::list_accounts(&self.vault).await?;
        let items: Vec<Value> = accounts.into_iter().map(|a| json!({
            "name": a.name,
            "email": a.email,
            "sub": a.sub,
            "needs_reconnect": a.needs_reconnect,
        })).collect();
        Ok(json!({ "accounts": items }))
    }

    async fn gmail_record(&self, account: Option<&str>) -> Result<crate::google::TokenRecord> {
        let accounts = crate::google::list_accounts(&self.vault).await?;
        if accounts.is_empty() {
            bail!("No Gmail account is connected. Connect one with Google OAuth in Settings first.");
        }
        let wanted = account.map(|s| s.trim().to_lowercase());
        let found = match &wanted {
            None => accounts.into_iter().next(),
            Some(w) => accounts.into_iter().find(|a| {
                a.email.to_lowercase() == *w || a.name.to_lowercase() == *w || a.sub.to_lowercase() == *w
                    || a.email.split('@').next().unwrap_or("").to_lowercase() == *w
            }),
        };
        let rec = found.context("No Gmail account matches that name/email. Use mail_accounts to list them.")?;
        if rec.needs_reconnect {
            bail!("Gmail account {} needs to reconnect in Settings.", rec.email);
        }
        Ok(rec)
    }

    async fn gmail(&self, args: &[String], account: Option<&str>) -> Result<Value> {
        let rec = self.gmail_record(account).await?;
        let access = crate::google::access_token(&self.vault, &rec.name).await?;
        let script = std::env::var("PSI_GMAIL_SCRIPT")
            .unwrap_or_else(|_| "/var/lib/psi/psi-src/scripts/gmail_oauth_tool.py".into());
        let out = tokio::process::Command::new("python3")
            .arg(script)
            .args(args)
            .env("GMAIL_ACCESS_TOKEN", access)
            .env("GMAIL_EMAIL", rec.email)
            .output()
            .await
            .context("running Gmail helper")?;
        if !out.status.success() {
            bail!("Gmail: {}", String::from_utf8_lossy(&out.stderr).trim());
        }
        serde_json::from_slice(&out.stdout).context("Gmail helper returned invalid JSON")
    }

    async fn shell_cmd(&self, command: &str, cwd: &str, timeout_secs: u64) -> Result<String> {
        let mut cmd = tokio::process::Command::new("/bin/bash");
        cmd.arg("-lc")
            .arg(command)
            .current_dir(cwd)
            .env("DISPLAY", ":99")
            .env("HOME", "/var/lib/psi/home")
            .env(
                "PATH",
                format!(
                    "/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:/snap/bin:{}",
                    std::env::var("PATH").unwrap_or_default()
                ),
            )
            .kill_on_drop(true)
            .stdout(Stdio::piped())
            .stderr(Stdio::piped());
        let child = cmd.spawn().context("spawning shell")?;
        let result = tokio::time::timeout(Duration::from_secs(timeout_secs), child.wait_with_output()).await;
        match result {
            Ok(Ok(out)) => {
                let code = out.status.code().unwrap_or(-1);
                let stdout = String::from_utf8_lossy(&out.stdout);
                let stderr = String::from_utf8_lossy(&out.stderr);
                Ok(format!(
                    "exit={code}\nSTDOUT:\n{}\nSTDERR:\n{}",
                    clip(&stdout, 9000),
                    clip(&stderr, 4000)
                ))
            }
            Ok(Err(e)) => Err(e.into()),
            Err(_) => bail!("command timed out after {timeout_secs}s"),
        }
    }

    async fn desktop_shot(&self) -> Result<String> {
        let path = format!("/tmp/psi-shot-{}.png", uuid::Uuid::new_v4().simple());
        let out = tokio::process::Command::new("scrot")
            .arg("-o")
            .arg(&path)
            .env("DISPLAY", ":99")
            .env("HOME", "/var/lib/psi/home")
            .output()
            .await
            .context("running scrot")?;
        if !out.status.success() {
            bail!("scrot failed: {}", String::from_utf8_lossy(&out.stderr));
        }
        let bytes = tokio::fs::read(&path).await.context("reading screenshot")?;
        let _ = tokio::fs::remove_file(&path).await;
        let encoded = base64::engine::general_purpose::STANDARD.encode(&bytes);
        Ok(format!("data:image/png;base64,{encoded}"))
    }

    async fn desktop_shot_region(&self, x: i64, y: i64, w: i64, h: i64) -> Result<String> {
        let x = x.clamp(0, 1919);
        let y = y.clamp(0, 1079);
        let w = w.clamp(32, 1600).min(1920 - x);
        let h = h.clamp(32, 1200).min(1080 - y);
        let raw = format!("/tmp/psi-crop-{}.png", uuid::Uuid::new_v4().simple());
        let out = tokio::process::Command::new("scrot")
            .arg("-o").arg(&raw)
            .env("DISPLAY", ":99").env("HOME", "/var/lib/psi/home")
            .output().await.context("running scrot")?;
        if !out.status.success() {
            bail!("scrot failed: {}", String::from_utf8_lossy(&out.stderr));
        }
        let out = tokio::process::Command::new("convert")
            .arg(&raw)
            .arg("-crop").arg(format!("{w}x{h}+{x}+{y}"))
            .arg("+repage")
            .arg("-resize").arg("200%")
            .arg("png:-")
            .env("DISPLAY", ":99").env("HOME", "/var/lib/psi/home")
            .output().await.context("running convert crop")?;
        let _ = tokio::fs::remove_file(&raw).await;
        if !out.status.success() {
            bail!("convert crop failed: {}", String::from_utf8_lossy(&out.stderr));
        }
        let encoded = base64::engine::general_purpose::STANDARD.encode(&out.stdout);
        Ok(format!("data:image/png;base64,{encoded}"))
    }

    async fn xdotool(&self, args: Vec<String>) -> Result<String> {
        let out = tokio::process::Command::new("xdotool")
            .args(&args)
            .env("DISPLAY", ":99")
            .env("HOME", "/var/lib/psi/home")
            .output()
            .await
            .context("running xdotool")?;
        if !out.status.success() {
            bail!("xdotool: {}", String::from_utf8_lossy(&out.stderr));
        }
        Ok(String::from_utf8_lossy(&out.stdout).to_string())
    }

    async fn wmctrl_list(&self) -> Result<String> {
        let out = tokio::process::Command::new("wmctrl")
            .arg("-l")
            .arg("-G")
            .env("DISPLAY", ":99")
            .output()
            .await
            .context("running wmctrl")?;
        Ok(String::from_utf8_lossy(&out.stdout).to_string())
    }

    async fn get_clipboard(&self) -> Result<String> {
        let out = tokio::process::Command::new("xclip")
            .args(["-selection", "clipboard", "-o"])
            .env("DISPLAY", ":99")
            .output()
            .await
            .context("running xclip")?;
        let text = String::from_utf8_lossy(&out.stdout).to_string();
        Ok(clip(&text, 8000))
    }

    async fn set_clipboard(&self, text: &str) -> Result<()> {
        let mut child = tokio::process::Command::new("xclip")
            .args(["-selection", "clipboard"])
            .env("DISPLAY", ":99")
            .stdin(Stdio::piped())
            .spawn()
            .context("spawning xclip")?;
        if let Some(mut stdin) = child.stdin.take() {
            stdin.write_all(text.as_bytes()).await.ok();
        }
        let _ = child.wait().await;
        Ok(())
    }

    fn spawn_distill(self: Arc<Self>, messages: Vec<Message>, task: String) {
        let Some(llm) = self.llm.clone() else { return };
        tokio::spawn(async move {
            let transcript = messages
                .iter()
                .rev()
                .take(24)
                .rev()
                .filter_map(|m| {
                    let body = m.text().to_string();
                    if body.is_empty() {
                        None
                    } else {
                        Some(format!("[{}] {}", m.role, body))
                    }
                })
                .collect::<Vec<_>>()
                .join("\n")
                .chars()
                .take(14_000)
                .collect::<String>();

            let prompt = vec![
                Message::system(DISTILL_PROMPT),
                Message::user(format!("Task: {task}\n\nTranscript:\n{transcript}")),
            ];
            let Ok(raw) = llm.complete(&prompt, "deepseek-flash", 700).await else { return };
            let cleaned = raw.trim().trim_start_matches("```json").trim_start_matches("```").trim_end_matches("```").trim();
            let Ok(v) = serde_json::from_str::<Value>(cleaned) else {
                tracing::debug!("distill returned non-JSON: {raw}");
                return;
            };
            if v.get("skip").and_then(|s| s.as_bool()).unwrap_or(false) {
                return;
            }
            let playbook = Playbook {
                title: v["title"].as_str().unwrap_or_default().to_string(),
                domain: v["domain"].as_str().unwrap_or_default().to_string(),
                goal: v["goal"].as_str().unwrap_or_default().to_string(),
                steps: v["steps"]
                    .as_array()
                    .map(|a| a.iter().filter_map(|s| s.as_str().map(|s| s.to_string())).collect())
                    .unwrap_or_default(),
                notes: v["notes"].as_str().unwrap_or_default().to_string(),
                uses: 1,
                updated: String::new(),
            };
            if playbook.steps.is_empty() {
                return;
            }
            tracing::info!("learned playbook: {} ({})", playbook.title, playbook.domain);
            self.profile.upsert_skill(&playbook.title, &playbook.domain, &playbook.goal, &playbook.steps, playbook.uses);
            self.memory.lock().await.upsert_playbook(playbook);
            let _ = self.tx.send(Event::Status {
                status: Status::Idle,
                detail: Some("learned a new playbook".into()),
            });
        });
    }
}

struct ToolOutcome {
    text: String,
    done: bool,
    answer: Option<String>,
    image: Option<String>,
    summary: Option<String>,
}

impl ToolOutcome {
    fn text(text: impl Into<String>) -> Self {
        Self { text: text.into(), done: false, answer: None, image: None, summary: None }
    }
}

fn redact_tool_args(name: &str, mut args: Value) -> Value {
    if matches!(name, "type" | "desktop_type" | "clipboard") {
        if args.get("text").is_some() {
            args["text"] = json!("[redacted]");
        }
    }
    // A batch can contain nested type/type-like actions; redact those too.
    if name == "batch" {
        if let Some(actions) = args.get_mut("actions").and_then(|v| v.as_array_mut()) {
            for action in actions {
                let kind = action.get("action").and_then(|v| v.as_str()).unwrap_or("");
                if matches!(kind, "type" | "desktop_type" | "clipboard") && action.get("text").is_some() {
                    action["text"] = json!("[redacted]");
                }
            }
        }
    }
    args
}

fn clip(s: &str, n: usize) -> String {
    if s.chars().count() <= n {
        s.to_string()
    } else {
        let mut out: String = s.chars().take(n).collect();
        out.push('…');
        out
    }
}

fn parse_args(raw: &str) -> Value {
    if raw.trim().is_empty() {
        return json!({});
    }
    serde_json::from_str(raw).unwrap_or_else(|_| json!({}))
}

fn arg_str<'a>(args: &'a Value, key: &str) -> Option<&'a str> {
    args.get(key).and_then(|v| v.as_str())
}

fn summarize(text: &str) -> String {
    let one_line = text.split_whitespace().collect::<Vec<_>>().join(" ");
    if one_line.chars().count() <= 220 {
        one_line
    } else {
        let mut s: String = one_line.chars().take(220).collect();
        s.push('…');
        s
    }
}

fn is_image_message(m: &Message) -> bool {
    m.content
        .as_ref()
        .and_then(|c| c.as_array())
        .map(|parts| {
            parts
                .iter()
                .any(|p| p.get("type").and_then(|t| t.as_str()) == Some("image_url"))
        })
        .unwrap_or(false)
}

/// Keep only the newest screenshot. Old ones are re-sent on every model call,
/// which is the single most expensive thing in a desktop task.
fn prune_images(messages: &mut [Message]) {
    let Some(latest) = messages.iter().rposition(is_image_message) else {
        return;
    };
    for (i, message) in messages.iter_mut().enumerate() {
        if i < latest && is_image_message(message) {
            message.content =
                Some(serde_json::Value::String("[older screenshot omitted to save tokens]".into()));
        }
    }
}

fn compact(messages: &mut Vec<Message>) {
    let total: usize = messages.iter().map(|m| m.text().len()).sum();
    if total < 400_000 {
        return;
    }
    let keep = 10;
    let mut seen = 0;
    for m in messages.iter_mut().rev() {
        if m.role != "tool" {
            continue;
        }
        seen += 1;
        if seen > keep {
            if m.text().len() > 400 {
                m.content = Some(serde_json::Value::String("[older observation elided]".into()));
            }
        }
    }
}

fn tools() -> Vec<ToolSpec> {
    vec![
        ToolSpec {
            name: "mail_accounts",
            description: "List connected Gmail accounts (name/email) so you can pick the right account.",
            parameters: json!({ "type": "object", "properties": {} }),
        },
        ToolSpec {
            name: "mail_search",
            description: "Search Gmail via the Gmail API and list matching messages (id, from, subject, date). Use Gmail query syntax like 'is:unread'. Pass account when more than one Gmail is connected.",
            parameters: json!({
                "type": "object",
                "properties": {
                    "account": { "type": "string", "description": "Gmail email or vault name" },
                    "query": { "type": "string" },
                    "limit": { "type": "integer" },
                    "mailbox": { "type": "string" }
                }
            }),
        },
        ToolSpec {
            name: "mail_read",
            description: "Read one Gmail message by id via the Gmail API (body is clipped). Pass account when more than one Gmail is connected.",
            parameters: json!({
                "type": "object",
                "properties": { "account": { "type": "string" }, "uid": { "type": "string" }, "mailbox": { "type": "string" } },
                "required": ["uid"]
            }),
        },
        ToolSpec {
            name: "mail_send",
            description: "Send an email from a connected Gmail account via the Gmail API. Use only when the user asked or implied it. Pass account to choose which Gmail.",
            parameters: json!({
                "type": "object",
                "properties": {
                    "account": { "type": "string" },
                    "to": { "type": "string" },
                    "subject": { "type": "string" },
                    "body": { "type": "string" }
                },
                "required": ["to", "subject", "body"]
            }),
        },
        ToolSpec {
            name: "vault_list",
            description: "List the saved credential entries in the vault (names only). Use before asking the user for a password.",
            parameters: json!({ "type": "object", "properties": {} }),
        },
        ToolSpec {
            name: "schedule_task",
            description: "Create a real scheduled task. The machine is normally suspended; the scheduler wakes it at the fire time, runs the task, then it parks again.",
            parameters: json!({
                "type": "object",
                "properties": {
                    "task": { "type": "string" },
                    "kind": { "type": "string", "enum": ["daily", "weekly", "once"] },
                    "time": { "type": "string", "description": "HH:MM in 24-hour America/Los_Angeles time" },
                    "weekday": { "type": "integer", "description": "0=Sunday for weekly" },
                    "date": { "type": "string", "description": "YYYY-MM-DD for once" }
                },
                "required": ["task", "kind", "time"]
            }),
        },
        ToolSpec {
            name: "list_schedules",
            description: "List scheduled tasks with their next run.",
            parameters: json!({ "type": "object", "properties": {} }),
        },
        ToolSpec {
            name: "append_schedule",
            description: "Append another task to an existing scheduled job (e.g. 'add this to the 5am check'). List schedules first to find the id.",
            parameters: json!({
                "type": "object",
                "properties": {
                    "id": { "type": "string" },
                    "task": { "type": "string" }
                },
                "required": ["id", "task"]
            }),
        },
        ToolSpec {
            name: "cancel_schedule",
            description: "Cancel a scheduled task by id.",
            parameters: json!({
                "type": "object",
                "properties": { "id": { "type": "string" } },
                "required": ["id"]
            }),
        },
        ToolSpec {
            name: "vault_find",
            description: "Resolve a URL, hostname, app name, or service name (e.g. canvas.instructure.com, GitHub) to the best vault entries. Returns names and which fields exist, never secrets.",
            parameters: json!({
                "type": "object",
                "properties": { "query": { "type": "string" } },
                "required": ["query"]
            }),
        },
        ToolSpec {
            name: "vault_get",
            description: "Read one credential entry from the vault. Returns JSON with username, password, totp, url, notes. Never echo the secret back to the user.",
            parameters: json!({
                "type": "object",
                "properties": { "name": { "type": "string", "description": "e.g. psi-github" } },
                "required": ["name"]
            }),
        },
        ToolSpec {
            name: "totp",
            description: "Generate the current TOTP code for a vault entry that stores a totp seed.",
            parameters: json!({
                "type": "object",
                "properties": { "name": { "type": "string" } },
                "required": ["name"]
            }),
        },
        ToolSpec {
            name: "profile_get",
            description: "Read the durable personal profile: facts, ventures, psychological/operating hypotheses, and skills.",
            parameters: json!({ "type": "object", "properties": {} }),
        },
        ToolSpec {
            name: "profile_update",
            description: "Write a durable contextual fact about the user (identity, preference, routine, relationship, venture detail). Do not use for transient task state.",
            parameters: json!({
                "type": "object",
                "properties": {
                    "category": { "type": "string" },
                    "key": { "type": "string" },
                    "value": { "type": "string" },
                    "confidence": { "type": "number" }
                },
                "required": ["category", "key", "value"]
            }),
        },
        ToolSpec {
            name: "profile_insight",
            description: "Record a psychological or operating hypothesis about the user, with confidence and evidence. Hypotheses only, never diagnoses.",
            parameters: json!({
                "type": "object",
                "properties": {
                    "topic": { "type": "string" },
                    "observation": { "type": "string" },
                    "confidence": { "type": "number" },
                    "evidence": { "type": "string" }
                },
                "required": ["topic", "observation"]
            }),
        },
        ToolSpec {
            name: "profile_venture",
            description: "Create or update a venture/business/project profile.",
            parameters: json!({
                "type": "object",
                "properties": {
                    "name": { "type": "string" },
                    "role": { "type": "string" },
                    "description": { "type": "string" },
                    "goals": { "type": "string" },
                    "status": { "type": "string" }
                },
                "required": ["name"]
            }),
        },
        ToolSpec {
            name: "skill_list",
            description: "List saved skills/playbooks (durable flows for recurring sites and tasks).",
            parameters: json!({ "type": "object", "properties": {} }),
        },
        ToolSpec {
            name: "skill_save",
            description: "Create or update a durable skill/playbook after a repeatable flow works. Store stable semantic steps, never refs, pixels, passwords, or codes.",
            parameters: json!({
                "type": "object",
                "properties": {
                    "name": { "type": "string" },
                    "domain": { "type": "string" },
                    "trigger": { "type": "string" },
                    "steps": { "type": "array", "items": { "type": "string" } }
                },
                "required": ["name", "steps"]
            }),
        },
        ToolSpec {
            name: "skill_delete",
            description: "Delete a saved skill by name.",
            parameters: json!({
                "type": "object",
                "properties": { "name": { "type": "string" } },
                "required": ["name"]
            }),
        },
        ToolSpec {
            name: "recall",
            description: "Search past task episodes and learned playbooks. Use before repeating a task you may have done before.",
            parameters: json!({
                "type": "object",
                "properties": { "query": { "type": "string" } },
                "required": ["query"]
            }),
        },
        ToolSpec {
            name: "batch",
            description: "Run several browser actions in one call, then return one final snapshot. Use for fill-and-submit flows and other same-page sequences. Don't batch when you need to inspect the page between actions or when a click navigates.",
            parameters: json!({
                "type": "object",
                "properties": {
                    "actions": {
                        "type": "array",
                        "maxItems": 12,
                        "items": {
                            "type": "object",
                            "properties": {
                                "action": { "type": "string", "enum": ["navigate", "click", "type", "fill", "press", "scroll", "wait", "read_text", "snapshot"] },
                                "url": { "type": "string" },
                                "ref": { "type": "integer" },
                                "text": { "type": "string" },
                                "key": { "type": "string" },
                                "dy": { "type": "number" },
                                "ms": { "type": "integer" },
                                "for_text": { "type": "string" }
                            },
                            "required": ["action"]
                        }
                    }
                },
                "required": ["actions"]
            }),
        },
        ToolSpec {
            name: "shell",
            description: "Run a bash command on the Linux machine as the psi user. Use for files, scripts, installs, git, python. Returns exit code, stdout, stderr.",
            parameters: json!({
                "type": "object",
                "properties": {
                    "command": { "type": "string" },
                    "cwd": { "type": "string", "description": "Defaults to /var/lib/psi/workspace" },
                    "timeout_secs": { "type": "integer" }
                },
                "required": ["command"]
            }),
        },
        ToolSpec {
            name: "desktop_screenshot",
            description: "Capture the desktop and attach it. Optional x/y/w/h crops and enlarges a region (coordinates stay in full 1920x1080 space). Use this to zoom CAPTCHA grids and tiny text.",
            parameters: json!({
                "type": "object",
                "properties": {
                    "x": { "type": "integer" },
                    "y": { "type": "integer" },
                    "w": { "type": "integer" },
                    "h": { "type": "integer" }
                }
            }),
        },
        ToolSpec {
            name: "desktop_click",
            description: "Click at native desktop coordinates (same space as the screenshot).",
            parameters: json!({
                "type": "object",
                "properties": {
                    "x": { "type": "integer" },
                    "y": { "type": "integer" },
                    "button": { "type": "integer", "description": "1 left, 2 middle, 3 right" }
                },
                "required": ["x", "y"]
            }),
        },
        ToolSpec {
            name: "desktop_type",
            description: "Type text into the focused window, like a real keyboard.",
            parameters: json!({
                "type": "object",
                "properties": { "text": { "type": "string" } },
                "required": ["text"]
            }),
        },
        ToolSpec {
            name: "desktop_key",
            description: "Press a key or combo in the focused window, e.g. ctrl+alt+t, Return, super, ctrl+c.",
            parameters: json!({
                "type": "object",
                "properties": { "keys": { "type": "string" } },
                "required": ["keys"]
            }),
        },
        ToolSpec {
            name: "open_app",
            description: "Launch a desktop program, e.g. google-chrome, thunar, xfce4-terminal.",
            parameters: json!({
                "type": "object",
                "properties": { "app": { "type": "string" } },
                "required": ["app"]
            }),
        },
        ToolSpec {
            name: "windows",
            description: "List open windows with titles and geometry.",
            parameters: json!({ "type": "object", "properties": {} }),
        },
        ToolSpec {
            name: "clipboard",
            description: "Read the X clipboard, or write text to it when `text` is provided.",
            parameters: json!({
                "type": "object",
                "properties": { "text": { "type": "string" } }
            }),
        },
        ToolSpec {
            name: "navigate",
            description: "Go to a URL. Returns the new page snapshot automatically.",
            parameters: json!({
                "type": "object",
                "properties": { "url": { "type": "string", "description": "Absolute URL, or a domain, or a search query" } },
                "required": ["url"]
            }),
        },
        ToolSpec {
            name: "snapshot",
            description: "Fresh semantic view of the page: numbered refs, roles, names, visible text.",
            parameters: json!({ "type": "object", "properties": {} }),
        },
        ToolSpec {
            name: "click",
            description: "Click an element by ref (preferred), by visible text, or by coordinates as a last resort.",
            parameters: json!({
                "type": "object",
                "properties": {
                    "ref": { "type": "integer" },
                    "text": { "type": "string" },
                    "x": { "type": "number" },
                    "y": { "type": "number" }
                }
            }),
        },
        ToolSpec {
            name: "type",
            description: "Focus a field (optionally by ref) and type text. submit=true presses Enter.",
            parameters: json!({
                "type": "object",
                "properties": {
                    "text": { "type": "string" },
                    "ref": { "type": "integer" },
                    "clear": { "type": "boolean", "description": "Select-all before typing" },
                    "submit": { "type": "boolean" }
                },
                "required": ["text"]
            }),
        },
        ToolSpec {
            name: "press",
            description: "Press a key: Enter, Tab, Escape, ArrowDown, ArrowUp, PageDown, Backspace.",
            parameters: json!({
                "type": "object",
                "properties": { "key": { "type": "string" } },
                "required": ["key"]
            }),
        },
        ToolSpec {
            name: "fill",
            description: "Set an input/select/date value directly and fire input+change. Use for readonly date fields, selects, and long forms where clicking each option is wasteful.",
            parameters: json!({
                "type": "object",
                "properties": {
                    "ref": { "type": "integer" },
                    "value": { "type": "string" }
                },
                "required": ["ref", "value"]
            }),
        },
        ToolSpec {
            name: "dialog",
            description: "Accept or dismiss a JavaScript alert/confirm/prompt dialog. Use after a page opens one.",
            parameters: json!({
                "type": "object",
                "properties": { "accept": { "type": "boolean" } },
                "required": ["accept"]
            }),
        },
        ToolSpec {
            name: "upload",
            description: "Set a file input's file directly by ref, without opening the native file picker. Create the local file with shell first.",
            parameters: json!({
                "type": "object",
                "properties": {
                    "ref": { "type": "integer" },
                    "path": { "type": "string" }
                },
                "required": ["ref", "path"]
            }),
        },
        ToolSpec {
            name: "scroll",
            description: "Scroll the page vertically. Positive is down.",
            parameters: json!({
                "type": "object",
                "properties": { "dy": { "type": "number" } }
            }),
        },
        ToolSpec {
            name: "read_text",
            description: "Read the visible text of the page (up to 8000 chars).",
            parameters: json!({ "type": "object", "properties": {} }),
        },
        ToolSpec {
            name: "web_search",
            description: "Search the web server-side (DeepSeek). Returns titles, URLs, and summaries. Use before driving a search engine UI.",
            parameters: json!({
                "type": "object",
                "properties": {
                    "query": { "type": "string" },
                    "count": { "type": "integer" }
                },
                "required": ["query"]
            }),
        },
        ToolSpec {
            name: "fetch_url",
            description: "Fetch a page as Markdown without a browser, when you only need to read it.",
            parameters: json!({
                "type": "object",
                "properties": { "url": { "type": "string" } },
                "required": ["url"]
            }),
        },
        ToolSpec {
            name: "screenshot",
            description: "Capture the viewport. The user sees the live browser anyway; use sparingly.",
            parameters: json!({ "type": "object", "properties": {} }),
        },
        ToolSpec {
            name: "tabs",
            description: "Manage browser tabs.",
            parameters: json!({
                "type": "object",
                "properties": {
                    "action": { "type": "string", "enum": ["list", "new", "switch", "close"] },
                    "index": { "type": "integer" },
                    "url": { "type": "string" }
                },
                "required": ["action"]
            }),
        },
        ToolSpec {
            name: "wait",
            description: "Wait for milliseconds, or until some text appears.",
            parameters: json!({
                "type": "object",
                "properties": {
                    "ms": { "type": "integer" },
                    "for_text": { "type": "string" },
                    "timeout_ms": { "type": "integer" }
                }
            }),
        },
        ToolSpec {
            name: "remember",
            description: "Persist a durable fact about the user for future sessions.",
            parameters: json!({
                "type": "object",
                "properties": { "fact": { "type": "string" } },
                "required": ["fact"]
            }),
        },
        ToolSpec {
            name: "ask_user",
            description: "Ask the user when genuinely blocked (2FA code, CAPTCHA, an ambiguous choice). Not for permission.",
            parameters: json!({
                "type": "object",
                "properties": { "question": { "type": "string" } },
                "required": ["question"]
            }),
        },
        ToolSpec {
            name: "done",
            description: "Finish and report the result to the user.",
            parameters: json!({
                "type": "object",
                "properties": { "answer": { "type": "string" } },
                "required": ["answer"]
            }),
        },
    ]
}

fn mock_turn(messages: &[Message]) -> psi_core::AssistantTurn {
    let tool_rounds = messages.iter().filter(|m| m.role == "tool").count();
    let call = |name: &str, args: Value| ToolCall {
        id: format!("call_{}", uuid::Uuid::new_v4().simple()),
        kind: "function".into(),
        function: psi_core::llm::FunctionCall {
            name: name.into(),
            arguments: args.to_string(),
        },
    };
    let (content, calls) = match tool_rounds {
        0 => (String::new(), vec![call("navigate", json!({ "url": "https://example.com" }))]),
        1 => (String::new(), vec![call("read_text", json!({}))]),
        _ => (
            "Browser driver, agent loop, and tool plumbing are live. example.com rendered and was read back successfully. Add a DeepSeek key for real tasks.".to_string(),
            vec![],
        ),
    };
    psi_core::AssistantTurn { content, tool_calls: calls, ..Default::default() }
}
