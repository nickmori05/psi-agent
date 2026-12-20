use anyhow::{bail, Context, Result};
use base64::Engine;
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};
use std::path::PathBuf;
use std::process::{Child, Command, Stdio};
use std::sync::Arc;
use std::time::Duration;
use tokio::sync::{Mutex, RwLock};

use crate::cdp::Cdp;
use psi_core::ChromeConfig;

#[derive(Clone, Debug)]
pub struct Element {
    pub r: usize,
    pub role: String,
    pub name: String,
    pub value: Option<String>,
    pub backend: i64,
    pub flags: Vec<String>,
}

#[derive(Clone, Debug)]
pub struct Snapshot {
    pub url: String,
    pub title: String,
    pub scroll_y: f64,
    pub viewport: (i64, i64),
    pub elements: Vec<Element>,
    pub headings: Vec<String>,
    pub structure: String,
    pub captcha: Option<String>,
    pub text: String,
}

impl Snapshot {
    pub fn render(&self) -> String {
        let mut s = format!(
            "URL: {}\nTITLE: {}\nVIEWPORT: {}x{} scrollY={}\nINTERACTIVE ({}):\n",
            self.url,
            self.title,
            self.viewport.0,
            self.viewport.1,
            self.scroll_y as i64,
            self.elements.len()
        );
        if let Some(c) = &self.captcha {
            s.push_str(&format!("CAPTCHA DETECTED: {c}\n"));
        }
        for e in &self.elements {
            s.push_str(&format!("[{}] {} \"{}\"", e.r, e.role, e.name));
            if let Some(v) = &e.value {
                if !v.is_empty() {
                    s.push_str(&format!(" = \"{}\"", v));
                }
            }
            if !e.flags.is_empty() {
                s.push_str(&format!(" ({})", e.flags.join(",")));
            }
            s.push('\n');
        }
        if self.elements.is_empty() {
            s.push_str("(no interactive elements found — the page may still be loading)\n");
        }
        s.push_str("\nSTRUCTURE:\n");
        if self.structure.is_empty() {
            s.push_str("(no forms or tables detected)\n");
        } else {
            s.push_str(&self.structure);
            s.push('\n');
        }
        s.push_str("\nHEADINGS (h1-h3):\n");
        if self.headings.is_empty() {
            s.push_str("(none — do not claim a heading)\n");
        } else {
            for h in &self.headings {
                s.push_str("- ");
                s.push_str(h);
                s.push('\n');
            }
        }
        s.push_str("\nPAGE TEXT:\n");
        s.push_str(&self.text);
        s
    }
}

#[derive(Clone, Debug, Default)]
pub struct PageInfo {
    pub url: String,
    pub title: String,
    pub text: String,
    pub headings: Vec<String>,
    pub structure: String,
    pub captcha: Option<String>,
    pub scroll_y: f64,
    pub viewport: (i64, i64),
}

pub struct Browser {
    cdp: RwLock<Arc<Cdp>>,
    chrome: ChromeConfig,
    target: RwLock<String>,
    child: Mutex<Option<Child>>,
    last: RwLock<Option<(String, Vec<Element>)>>,
}

impl Browser {
    pub async fn launch_or_connect(cfg: &ChromeConfig) -> Result<Self> {
        let http = reqwest::Client::builder()
            .timeout(Duration::from_secs(3))
            .build()
            .context("http client")?;
        let base = format!("http://127.0.0.1:{}", cfg.port);
        let mut child = None;

        let version = match fetch_json(&http, &base, "/json/version").await {
            Ok(v) => v,
            Err(_) => {
                if cfg.connect_only {
                    bail!("Chrome is not reachable on port {} (connect-only mode)", cfg.port);
                }
                child = Some(spawn_chrome(cfg)?);
                wait_for_version(&http, &base, Duration::from_secs(25)).await?
            }
        };

        let ws = version["webSocketDebuggerUrl"]
            .as_str()
            .context("chrome exposed no webSocketDebuggerUrl")?
            .to_string();
        let cdp = Cdp::connect(&ws).await?;

        let browser = Self {
            cdp: RwLock::new(cdp),
            chrome: cfg.clone(),
            target: RwLock::new(String::new()),
            child: Mutex::new(child),
            last: RwLock::new(None),
        };
        browser.pick_target().await?;
        browser.enable_domains().await;
        Ok(browser)
    }

    async fn cdp_handle(&self) -> Arc<Cdp> {
        self.cdp.read().await.clone()
    }

    pub async fn ensure_healthy(&self) -> Result<bool> {
        let cdp = self.cdp_handle().await;
        if cdp.call_browser("Browser.getVersion", json!({})).await.is_ok() {
            return Ok(false);
        }
        self.reconnect().await?;
        Ok(true)
    }

    pub async fn reconnect(&self) -> Result<()> {
        let fresh = Self::launch_or_connect(&self.chrome).await?;
        let cdp = fresh.cdp_handle().await;
        let target = fresh.target.read().await.clone();
        *self.cdp.write().await = cdp;
        *self.target.write().await = target;
        *self.last.write().await = None;
        self.enable_domains().await;
        Ok(())
    }

    async fn pick_target(&self) -> Result<()> {
        let targets = self.cdp_handle().await.call_browser("Target.getTargets", json!({})).await?;
        let list = targets["targetInfos"].as_array().cloned().unwrap_or_default();
        let page = list
            .iter()
            .find(|t| t["type"].as_str() == Some("page"))
            .and_then(|t| t["targetId"].as_str())
            .map(|s| s.to_string());

        let target_id = match page {
            Some(id) => id,
            None => {
                let created = self.cdp_handle().await.call_browser("Target.createTarget", json!({ "url": "about:blank" }))
                    .await?;
                created["targetId"].as_str().context("createTarget returned no id")?.to_string()
            }
        };
        self.cdp_handle().await.attach(&target_id).await?;
        *self.target.write().await = target_id;
        Ok(())
    }

    async fn enable_domains(&self) {
        for method in ["Page.enable", "Runtime.enable", "DOM.enable", "Accessibility.enable"] {
            if let Err(e) = self.cdp_handle().await.call(method, json!({})).await {
                tracing::warn!("{method} failed: {e}");
            }
        }
    }

    // ---------- observation ----------

    pub async fn page_info(&self) -> Result<PageInfo> {
        let v = self
            .eval(
                r#"(() => {
                    const b = document.body;
                    return {
                        url: location.href,
                        title: document.title || '',
                        text: b ? (b.innerText || '') : '',
                        scroll_y: Math.round(window.scrollY),
                        w: window.innerWidth,
                        h: window.innerHeight,
                        captcha: (() => {
                            const sels = ['iframe[src*="recaptcha"]','iframe[src*="hcaptcha"]','iframe[src*="turnstile"]','iframe[src*="challenges.cloudflare.com"]','iframe[title*="challenge"]','.g-recaptcha','.h-captcha','.cf-turnstile','[data-sitekey]','#challenge-form','#challenge-stage','[class*="captcha"]','#captcha','[id*="captcha"]'];
                            for (const s of sels) { if (document.querySelector(s)) return s; }
                            const t = (document.body ? document.body.innerText : '').toLowerCase();
                            if (t.includes('verify you are human') || t.includes('checking your browser') || t.includes('complete the security check') || t.includes('are you a robot')) return 'text challenge';
                            return null;
                        })(),
                        headings: Array.from(document.querySelectorAll('h1,h2,h3'))
                            .map(e => e.tagName.toLowerCase() + ': ' + (e.innerText || '').trim())
                            .filter(t => t.length > 4)
                            .slice(0, 12)
                    };
                })()"#,
            )
            .await?;
        Ok(PageInfo {
            url: v["url"].as_str().unwrap_or_default().to_string(),
            title: v["title"].as_str().unwrap_or_default().to_string(),
            text: v["text"].as_str().unwrap_or_default().to_string(),
            headings: v["headings"]
                .as_array()
                .map(|a| a.iter().filter_map(|x| x.as_str().map(|s| s.to_string())).collect())
                .unwrap_or_default(),
            structure: v["structure"].as_str().unwrap_or("").to_string(),
            captcha: v["captcha"].as_str().map(|s| s.to_string()),
            scroll_y: v["scroll_y"].as_f64().unwrap_or(0.0),
            viewport: (
                v["w"].as_i64().unwrap_or(1440),
                v["h"].as_i64().unwrap_or(900),
            ),
        })
    }

    pub async fn snapshot(&self) -> Result<Snapshot> {
        let info = self.page_info().await?;
        let ax = self.cdp_handle().await.call("Accessibility.getFullAXTree", json!({})).await?;
        let elements = collect_elements(&ax);
        let snap = Snapshot {
            url: info.url.clone(),
            title: info.title.clone(),
            scroll_y: info.scroll_y,
            viewport: info.viewport,
            elements: elements.clone(),
            headings: info.headings.clone(),
            structure: clip(&info.structure, 1400),
            captcha: info.captcha.clone(),
            text: clip(&normalize_text(&info.text), 2000),
        };
        *self.last.write().await = Some((info.url, elements));
        Ok(snap)
    }

    pub async fn screenshot(&self) -> Result<Vec<u8>> {
        let v = self.cdp_handle().await.call(
                "Page.captureScreenshot",
                json!({ "format": "jpeg", "quality": 62, "fromSurface": true, "captureBeyondViewport": false }),
            )
            .await?;
        let data = v["data"].as_str().context("screenshot returned no data")?;
        base64::engine::general_purpose::STANDARD
            .decode(data)
            .context("decoding screenshot")
    }

    // ---------- navigation ----------


    pub async fn set_cookies(&self, cookies: &[Value]) -> Result<usize> {
        let now = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_secs() as i64).unwrap_or(0);
        let mut ok = 0;
        for c in cookies {
            let name = c["name"].as_str().unwrap_or("");
            let value = c["value"].as_str().unwrap_or("");
            let domain = c["domain"].as_str().unwrap_or("");
            if name.is_empty() || domain.is_empty() {
                continue;
            }
            if let Some(exp) = c["expires"].as_i64() {
                if exp <= now {
                    continue;
                }
            }
            let mut params = json!({
                "name": name,
                "value": value,
                "domain": domain,
                "path": c["path"].as_str().unwrap_or("/"),
                "secure": c["secure"].as_bool().unwrap_or(false),
                "httpOnly": c["http_only"].as_bool().unwrap_or(false),
            });
            if let Some(exp) = c["expires"].as_i64() {
                params["expires"] = json!(exp);
            }
            match c["same_site"].as_i64().unwrap_or(-1) {
                0 => {
                    params["sameSite"] = json!("None");
                    params["secure"] = json!(true);
                }
                1 => params["sameSite"] = json!("Lax"),
                2 => params["sameSite"] = json!("Strict"),
                _ => {}
            }
            if self.cdp_handle().await.call("Network.setCookie", params).await.is_ok() {
                ok += 1;
            }
        }
        Ok(ok)
    }

    pub async fn navigate(&self, url: &str) -> Result<Snapshot> {
        let normalized = normalize_url(url);
        let res = self.cdp_handle().await.call("Page.navigate", json!({ "url": normalized })).await?;
        if let Some(err) = res.get("errorText").and_then(|e| e.as_str()) {
            if !err.is_empty() {
                bail!("navigation failed: {err}");
            }
        }
        self.wait_ready(Duration::from_secs(25)).await;
        self.snapshot().await
    }

    pub async fn go_back(&self) -> Result<()> {
        self.navigate_history(-1).await
    }

    pub async fn go_forward(&self) -> Result<()> {
        self.navigate_history(1).await
    }

    pub async fn reload(&self) -> Result<()> {
        self.cdp_handle().await.call("Page.reload", json!({ "ignoreCache": true })).await?;
        self.wait_ready(Duration::from_secs(20)).await;
        *self.last.write().await = None;
        Ok(())
    }

    async fn navigate_history(&self, delta: i64) -> Result<()> {
        let history = self.cdp_handle().await.call("Page.getNavigationHistory", json!({})).await?;
        let current = history["currentIndex"].as_i64().unwrap_or(0);
        let entries = history["entries"].as_array().cloned().unwrap_or_default();
        let target = current + delta;
        if target < 0 || target as usize >= entries.len() {
            bail!("no browser history entry in that direction");
        }
        let entry_id = entries[target as usize]["id"].as_i64().context("history entry has no id")?;
        self.cdp_handle().await.call("Page.navigateToHistoryEntry", json!({ "entryId": entry_id })).await?;
        self.wait_ready(Duration::from_secs(20)).await;
        *self.last.write().await = None;
        Ok(())
    }

    pub async fn wait_ready(&self, timeout: Duration) {
        let deadline = tokio::time::Instant::now() + timeout;
        loop {
            if tokio::time::Instant::now() > deadline {
                return;
            }
            let state = self.eval("document.readyState").await;
            if matches!(state, Ok(Value::String(ref s)) if s == "complete") {
                tokio::time::sleep(Duration::from_millis(160)).await;
                return;
            }
            tokio::time::sleep(Duration::from_millis(150)).await;
        }
    }

    pub async fn wait_for_text(&self, needle: &str, timeout: Duration) -> Result<bool> {
        let needle = needle.to_lowercase();
        let deadline = tokio::time::Instant::now() + timeout;
        loop {
            if let Ok(info) = self.page_info().await {
                if info.text.to_lowercase().contains(&needle) {
                    return Ok(true);
                }
            }
            if tokio::time::Instant::now() > deadline {
                return Ok(false);
            }
            tokio::time::sleep(Duration::from_millis(400)).await;
        }
    }

    // ---------- interaction ----------




    pub async fn fill_ref(&self, r: usize, value: &str) -> Result<()> {
        let backend = {
            let last = self.last.read().await;
            let (_, elements) = last.as_ref().context("no snapshot yet — call snapshot first")?;
            elements
                .iter()
                .find(|e| e.r == r)
                .with_context(|| format!("ref [{r}] is not in the latest snapshot"))?
                .backend
        };
        let cdp = self.cdp_handle().await;
        let resolved = cdp.call("DOM.resolveNode", json!({ "backendNodeId": backend })).await?;
        let object_id = resolved["object"]["objectId"].as_str().context("no object id for ref")?;
        cdp.call(
            "Runtime.callFunctionOn",
            json!({
                "objectId": object_id,
                "functionDeclaration": "function(v){ this.focus(); if ('value' in this) { this.value = v; } else { this.innerText = v; } this.dispatchEvent(new Event('input',{bubbles:true})); this.dispatchEvent(new Event('change',{bubbles:true})); this.blur(); }",
                "arguments": [{ "value": value }],
                "awaitPromise": false
            }),
        ).await?;
        Ok(())
    }

    pub async fn dialog(&self, accept: bool) -> Result<()> {
        self.cdp_handle().await
            .call("Page.handleJavaScriptDialog", json!({ "accept": accept }))
            .await?;
        Ok(())
    }

    pub async fn upload_file(&self, r: usize, path: &str) -> Result<()> {
        let backend = {
            let last = self.last.read().await;
            let (_, elements) = last.as_ref().context("no snapshot yet — call snapshot first")?;
            elements
                .iter()
                .find(|e| e.r == r)
                .with_context(|| format!("ref [{r}] is not in the latest snapshot; take a fresh snapshot"))?
                .backend
        };
        self.cdp_handle().await.call(
                "DOM.setFileInputFiles",
                json!({ "files": [path], "backendNodeId": backend }),
            )
            .await?;
        Ok(())
    }

    pub async fn click_ref(&self, r: usize) -> Result<()> {
        let backend = {
            let last = self.last.read().await;
            let (_, elements) = last.as_ref().context("no snapshot yet — call snapshot first")?;
            elements
                .iter()
                .find(|e| e.r == r)
                .with_context(|| format!("ref [{r}] is not in the latest snapshot; take a fresh snapshot"))?
                .backend
        };
        self.scroll_into_view(backend).await;
        let (x, y) = self.box_center(backend).await.with_context(|| {
            format!(
                "ref [{r}] has no input point — usually an element inside a cross-origin iframe. \
                 Take a screenshot and use click {{x,y}} with the coordinates instead."
            )
        })?;
        self.mouse_click(x, y).await?;
        tokio::time::sleep(Duration::from_millis(220)).await;
        self.wait_ready(Duration::from_secs(10)).await;
        Ok(())
    }

    pub async fn click_text(&self, text: &str) -> Result<()> {
        let needle = text.to_lowercase();
        let find = |elements: &[Element]| {
            elements
                .iter()
                .find(|e| e.name.to_lowercase().contains(&needle))
                .map(|e| e.r)
        };
        let existing = {
            let last = self.last.read().await;
            last.as_ref().and_then(|(_, e)| find(e))
        };
        let r = match existing {
            Some(r) => r,
            None => {
                let snap = self.snapshot().await?;
                find(&snap.elements).with_context(|| format!("no clickable element containing \"{text}\""))?
            }
        };
        self.click_ref(r).await
    }

    pub async fn click_xy(&self, x: f64, y: f64) -> Result<()> {
        self.mouse_click(x, y).await?;
        tokio::time::sleep(Duration::from_millis(320)).await;
        self.wait_ready(Duration::from_secs(12)).await;
        Ok(())
    }

    pub async fn type_text(
        &self,
        text: &str,
        r: Option<usize>,
        clear: bool,
        submit: bool,
    ) -> Result<()> {
        if let Some(r) = r {
            self.click_ref(r).await?;
        }
        if clear {
            self.select_all().await?;
        }
        for ch in text.chars() {
            self.type_char(ch).await?;
        }
        if submit {
            tokio::time::sleep(Duration::from_millis(120)).await;
            self.press("Enter").await?;
        }
        Ok(())
    }

    pub async fn press(&self, key: &str) -> Result<()> {
        let (k, code, vk, text) = key_info(key).with_context(|| format!("unsupported key: {key}"))?;
        let mut down = json!({
            "type": "keyDown",
            "key": k,
            "code": code,
            "windowsVirtualKeyCode": vk,
            "nativeVirtualKeyCode": vk
        });
        if !text.is_empty() {
            down["text"] = json!(text);
        }
        self.cdp_handle().await.call("Input.dispatchKeyEvent", down).await?;
        self.cdp_handle().await.call(
                "Input.dispatchKeyEvent",
                json!({
                    "type": "keyUp",
                    "key": k,
                    "code": code,
                    "windowsVirtualKeyCode": vk,
                    "nativeVirtualKeyCode": vk
                }),
            )
            .await?;
        if k == "Enter" {
            tokio::time::sleep(Duration::from_millis(350)).await;
            self.wait_ready(Duration::from_secs(12)).await;
        }
        Ok(())
    }

    pub async fn scroll(&self, dy: f64) -> Result<()> {
        let info = self.page_info().await.unwrap_or_default();
        let x = (info.viewport.0 as f64 / 2.0).max(1.0);
        let y = (info.viewport.1 as f64 / 2.0).max(1.0);
        self.cdp_handle().await.call(
                "Input.dispatchMouseEvent",
                json!({ "type": "mouseWheel", "x": x, "y": y, "deltaX": 0, "deltaY": dy }),
            )
            .await?;
        tokio::time::sleep(Duration::from_millis(280)).await;
        Ok(())
    }

    async fn type_char(&self, ch: char) -> Result<()> {
        if ch == '\n' {
            return self.press("Enter").await;
        }
        let s = ch.to_string();
        let mut down = json!({
            "type": "keyDown",
            "key": s,
            "text": s,
            "unmodifiedText": s
        });
        if ch.is_ascii_alphanumeric() {
            down["windowsVirtualKeyCode"] = json!(ch.to_ascii_uppercase() as u32);
        } else if ch == ' ' {
            down["windowsVirtualKeyCode"] = json!(32);
        }
        self.cdp_handle().await.call("Input.dispatchKeyEvent", down).await?;
        self.cdp_handle().await.call("Input.dispatchKeyEvent", json!({ "type": "keyUp", "key": s })).await?;
        Ok(())
    }

    pub async fn read_text(&self) -> Result<String> {
        let info = self.page_info().await?;
        Ok(clip(&normalize_text(&info.text), 8000))
    }

    pub async fn eval(&self, expression: &str) -> Result<Value> {
        let call = self.eval_inner(expression);
        match tokio::time::timeout(Duration::from_secs(15), call).await {
            Ok(r) => r,
            Err(_) => {
                let _ = self.cdp_handle().await.call("Page.handleJavaScriptDialog", json!({ "accept": true }))
                    .await;
                bail!("page evaluation timed out (a dialog may have blocked it; dismissed)")
            }
        }
    }

    async fn eval_inner(&self, expression: &str) -> Result<Value> {
        let r = self.cdp_handle().await.call(
                "Runtime.evaluate",
                json!({ "expression": expression, "returnByValue": true, "awaitPromise": true }),
            )
            .await?;
        if let Some(ex) = r.get("exceptionDetails") {
            let msg = ex["text"].as_str().unwrap_or("javascript exception");
            bail!("{}", msg);
        }
        Ok(r["result"]["value"].clone())
    }

    // ---------- tabs ----------


    pub async fn foreground(&self) {
        let _ = std::process::Command::new("sh")
            .arg("-c")
            .arg("for id in $(xdotool search --class chrome 2>/dev/null); do xdotool windowmap \"$id\" 2>/dev/null; xdotool windowactivate --sync \"$id\" 2>/dev/null; done; wmctrl -r :ACTIVE: -b remove,skip_taskbar 2>/dev/null || true; wmctrl -r :ACTIVE: -b add,maximized_vert,maximized_horz 2>/dev/null || true")
            .env("DISPLAY", ":99")
            .status();
        let _ = self.cdp_handle().await.call("Page.bringToFront", json!({})).await;
    }

    pub async fn cleanup_desktop(&self) -> Result<()> {
        let tabs = self.tabs_list().await?;
        for index in (1..tabs.len()).rev() {
            let _ = self.tab_close(index).await;
        }
        let _ = self.tab_switch(0).await;
        let _ = self.navigate("about:blank").await;
        let _ = std::process::Command::new("sh")
            .arg("-c")
            .arg("for id in $(xdotool search --class chrome 2>/dev/null); do xdotool windowminimize \"$id\" 2>/dev/null; done; wmctrl -r :ACTIVE: -b add,skip_taskbar 2>/dev/null || true")
            .env("DISPLAY", ":99")
            .status();
        Ok(())
    }

    pub async fn tabs_list(&self) -> Result<Vec<Value>> {
        let targets = self.cdp_handle().await.call_browser("Target.getTargets", json!({})).await?;
        let list = targets["targetInfos"].as_array().cloned().unwrap_or_default();
        Ok(list
            .into_iter()
            .filter(|t| t["type"].as_str() == Some("page"))
            .enumerate()
            .map(|(i, t)| {
                json!({
                    "index": i,
                    "title": t["title"].as_str().unwrap_or(""),
                    "url": t["url"].as_str().unwrap_or("")
                })
            })
            .collect())
    }

    pub async fn tab_new(&self, url: &str) -> Result<()> {
        let created = self.cdp_handle().await.call_browser("Target.createTarget", json!({ "url": normalize_url(url) }))
            .await?;
        let id = created["targetId"].as_str().context("createTarget returned no id")?.to_string();
        self.cdp_handle().await.detach().await.ok();
        self.cdp_handle().await.attach(&id).await?;
        self.cdp_handle().await.call_browser("Target.activateTarget", json!({ "targetId": id.clone() }))
            .await
            .ok();
        self.cdp_handle().await.call("Page.bringToFront", json!({})).await.ok();
        *self.target.write().await = id;
        self.enable_domains().await;
        *self.last.write().await = None;
        self.wait_ready(Duration::from_secs(20)).await;
        Ok(())
    }

    pub async fn tab_switch(&self, index: usize) -> Result<()> {
        let targets = self.cdp_handle().await.call_browser("Target.getTargets", json!({})).await?;
        let list: Vec<&Value> = targets["targetInfos"]
            .as_array()
            .map(|a| a.iter().filter(|t| t["type"].as_str() == Some("page")).collect())
            .unwrap_or_default();
        let target_id = list
            .get(index)
            .and_then(|t| t["targetId"].as_str())
            .context("no tab at that index")?
            .to_string();
        self.cdp_handle().await.detach().await.ok();
        self.cdp_handle().await.attach(&target_id).await?;
        self.cdp_handle().await.call_browser("Target.activateTarget", json!({ "targetId": target_id.clone() }))
            .await
            .ok();
        self.cdp_handle().await.call("Page.bringToFront", json!({})).await.ok();
        *self.target.write().await = target_id;
        self.enable_domains().await;
        *self.last.write().await = None;
        Ok(())
    }

    pub async fn tab_close(&self, index: usize) -> Result<()> {
        let targets = self.cdp_handle().await.call_browser("Target.getTargets", json!({})).await?;
        let list: Vec<&Value> = targets["targetInfos"]
            .as_array()
            .map(|a| a.iter().filter(|t| t["type"].as_str() == Some("page")).collect())
            .unwrap_or_default();
        let target_id = list
            .get(index)
            .and_then(|t| t["targetId"].as_str())
            .context("no tab at that index")?
            .to_string();
        let current = self.target.read().await.clone();
        self.cdp_handle().await.call_browser("Target.closeTarget", json!({ "targetId": target_id }))
            .await?;
        if current == target_id {
            self.pick_target().await?;
            self.enable_domains().await;
            *self.last.write().await = None;
        }
        Ok(())
    }

    pub async fn shutdown(&self) {
        if let Some(mut child) = self.child.lock().await.take() {
            let _ = child.kill();
            let _ = child.wait();
        }
    }

    pub async fn current_url(&self) -> Result<String> {
        Ok(self.eval("location.href").await?.as_str().unwrap_or_default().to_string())
    }

    // ---------- internals ----------

    async fn scroll_into_view(&self, backend: i64) {
        let Ok(obj) = self.cdp_handle().await.call("DOM.resolveNode", json!({ "backendNodeId": backend })).await else {
            return;
        };
        let Some(object_id) = obj["object"]["objectId"].as_str() else { return };
        let _ = self.cdp_handle().await.call(
                "Runtime.callFunctionOn",
                json!({
                    "objectId": object_id,
                    "functionDeclaration": "function(){ this.scrollIntoView({block:'center', inline:'center'}); }",
                    "returnByValue": true
                }),
            )
            .await;
        tokio::time::sleep(Duration::from_millis(120)).await;
    }

    async fn box_center(&self, backend: i64) -> Result<(f64, f64)> {
        let m = self.cdp_handle().await.call("DOM.getBoxModel", json!({ "backendNodeId": backend }))
            .await?;
        let q = m["model"]["content"]
            .as_array()
            .context("box model had no content quad")?;
        if q.len() < 8 {
            bail!("malformed box model");
        }
        let n = |i: usize| q[i].as_f64().unwrap_or(0.0);
        let x = (n(0) + n(2) + n(4) + n(6)) / 4.0;
        let y = (n(1) + n(3) + n(5) + n(7)) / 4.0;
        Ok((x, y))
    }

    async fn mouse_click(&self, x: f64, y: f64) -> Result<()> {
        self.cdp_handle().await.call("Input.dispatchMouseEvent", json!({ "type": "mouseMoved", "x": x, "y": y, "button": "none" }))
            .await?;
        self.cdp_handle().await.call(
                "Input.dispatchMouseEvent",
                json!({ "type": "mousePressed", "x": x, "y": y, "button": "left", "clickCount": 1 }),
            )
            .await?;
        self.cdp_handle().await.call(
                "Input.dispatchMouseEvent",
                json!({ "type": "mouseReleased", "x": x, "y": y, "button": "left", "clickCount": 1 }),
            )
            .await?;
        Ok(())
    }

    async fn select_all(&self) -> Result<()> {
        self.cdp_handle().await.call(
                "Input.dispatchKeyEvent",
                json!({
                    "type": "keyDown", "key": "a", "code": "KeyA",
                    "windowsVirtualKeyCode": 65, "nativeVirtualKeyCode": 65, "modifiers": 2
                }),
            )
            .await?;
        self.cdp_handle().await.call(
                "Input.dispatchKeyEvent",
                json!({
                    "type": "keyUp", "key": "a", "code": "KeyA",
                    "windowsVirtualKeyCode": 65, "nativeVirtualKeyCode": 65, "modifiers": 2
                }),
            )
            .await?;
        Ok(())
    }
}

// ---------- helpers ----------

async fn fetch_json(http: &reqwest::Client, base: &str, path: &str) -> Result<Value> {
    let resp = http.get(format!("{base}{path}")).send().await?;
    let status = resp.status();
    if !status.is_success() {
        bail!("{path} -> {status}");
    }
    Ok(resp.json().await?)
}

async fn wait_for_version(http: &reqwest::Client, base: &str, timeout: Duration) -> Result<Value> {
    let deadline = tokio::time::Instant::now() + timeout;
    loop {
        if let Ok(v) = fetch_json(http, base, "/json/version").await {
            return Ok(v);
        }
        if tokio::time::Instant::now() > deadline {
            bail!("Chrome did not expose a debugging port within {:?}", timeout);
        }
        tokio::time::sleep(Duration::from_millis(180)).await;
    }
}

fn spawn_chrome(cfg: &ChromeConfig) -> Result<Child> {
    std::fs::create_dir_all(&cfg.profile).context("creating chrome profile dir")?;
    let path = resolve_chrome_path(cfg.path.clone())
        .context("could not find Chrome — set PSI_CHROME_PATH")?;
    let log = std::fs::File::create(cfg.profile.join("psi-chrome.log")).ok();

    let mut cmd = Command::new(path);
    cmd.arg(format!("--remote-debugging-port={}", cfg.port))
        .arg(format!("--user-data-dir={}", cfg.profile.display()))
        .arg(format!("--window-size={},{}", cfg.width, cfg.height))
        .arg("--remote-allow-origins=*")
        .arg("--no-first-run")
        .arg("--no-default-browser-check")
        .arg("--disable-background-networking")
        .arg("--disable-gpu")
        .arg("--disable-dev-shm-usage")
        .arg("--disable-crash-reporter")
        .arg("--disable-breakpad")
        // Chrome's own sandbox cannot initialize inside container/agent sandboxes,
        // and this profile exists only to be driven by Psi. Re-enable with
        // PSI_CHROME_SANDBOX=1 on a host where that matters.
        .arg("--no-sandbox")
        .arg("--disable-component-update")
        .arg("--disable-features=Translate,MediaRouter,OptimizationHints")
        .arg("--disable-blink-features=AutomationControlled")
        .arg("--password-store=basic")
        .arg("--lang=en-US")
        .arg("about:blank");
    if cfg.headless {
        cmd.arg("--headless=new");
    }
    if cfg!(target_os = "linux") {
        cmd.arg("--no-sandbox").arg("--disable-dev-shm-usage");
    }
    cmd.stdin(Stdio::null());
    match log {
        Some(f) => {
            cmd.stdout(Stdio::from(f.try_clone()?));
            cmd.stderr(Stdio::from(f));
        }
        None => {
            cmd.stdout(Stdio::null());
            cmd.stderr(Stdio::null());
        }
    }
    cmd.spawn().context("spawning Chrome")
}

fn resolve_chrome_path(configured: Option<PathBuf>) -> Option<PathBuf> {
    if let Some(p) = configured {
        if p.exists() {
            return Some(p);
        }
    }
    let mac = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";
    if std::path::Path::new(mac).exists() {
        return Some(PathBuf::from(mac));
    }
    for candidate in ["google-chrome", "google-chrome-stable", "chromium", "chromium-browser"] {
        if let Ok(out) = Command::new("which").arg(candidate).output() {
            if out.status.success() {
                let s = String::from_utf8_lossy(&out.stdout).trim().to_string();
                if !s.is_empty() {
                    return Some(PathBuf::from(s));
                }
            }
        }
    }
    None
}

fn normalize_url(url: &str) -> String {
    let url = url.trim();
    if url.is_empty() {
        return "about:blank".into();
    }
    if url.contains("://") || url.starts_with("about:") || url.starts_with("data:") {
        url.to_string()
    } else if url.contains('.') && !url.contains(' ') {
        format!("https://{url}")
    } else {
        format!("https://www.google.com/search?q={}", url.replace(' ', "+"))
    }
}

fn collect_elements(ax: &Value) -> Vec<Element> {
    let nodes = ax["nodes"].as_array().cloned().unwrap_or_default();
    if nodes.is_empty() {
        return Vec::new();
    }
    let mut by_id: HashMap<String, usize> = HashMap::new();
    for (i, n) in nodes.iter().enumerate() {
        if let Some(id) = n["nodeId"].as_str() {
            by_id.insert(id.to_string(), i);
        }
    }
    let root = nodes
        .iter()
        .position(|n| n["role"]["value"].as_str() == Some("WebArea"))
        .unwrap_or(0);

    let mut out = Vec::new();
    let mut stack = vec![root];
    let mut seen = HashSet::new();
    let mut backends = HashSet::new();

    while let Some(i) = stack.pop() {
        if !seen.insert(i) {
            continue;
        }
        let n = &nodes[i];
        if let Some(children) = n["childIds"].as_array() {
            for id in children.iter().rev() {
                if let Some(s) = id.as_str() {
                    if let Some(&ci) = by_id.get(s) {
                        stack.push(ci);
                    }
                }
            }
        }
        if n["ignored"].as_bool().unwrap_or(false) {
            continue;
        }
        let role = n["role"]["value"].as_str().unwrap_or("");
        if !is_interactive(role) {
            continue;
        }
        let Some(backend) = n["backendDOMNodeId"].as_i64() else { continue };
        if !backends.insert(backend) {
            continue;
        }

        let mut name = n["name"]["value"].as_str().unwrap_or("").trim().to_string();
        if name.is_empty() {
            name = n["description"]["value"].as_str().unwrap_or("").trim().to_string();
        }
        if name.is_empty() {
            name = prop_str(n, "placeholder")
                .or_else(|| prop_str(n, "valuetext"))
                .unwrap_or("")
                .to_string();
        }
        if name.is_empty() {
            name = "(unnamed)".into();
        }

        let protected = role == "textbox" && prop_bool(n, "protected") == Some(true);
        let value = if protected {
            Some("[redacted]".to_string())
        } else {
            n["value"]["value"]
                .as_str()
                .map(|s| s.trim().to_string())
                .filter(|s| !s.is_empty())
        };

        let mut flags = Vec::new();
        for (p, label) in [
            ("disabled", "disabled"),
            ("checked", "checked"),
            ("expanded", "expanded"),
            ("selected", "selected"),
            ("required", "required"),
            ("invalid", "invalid"),
            ("focused", "focused"),
        ] {
            if prop_bool(n, p) == Some(true) {
                flags.push(label.to_string());
            }
        }

        out.push(Element {
            r: out.len() + 1,
            role: role.to_string(),
            name: clip(&name, 120),
            value: value.map(|v| clip(&v, 80)),
            backend,
            flags,
        });
        if out.len() >= 90 {
            break;
        }
    }
    out
}

fn is_interactive(role: &str) -> bool {
    matches!(
        role,
        "button"
            | "link"
            | "textbox"
            | "textfield"
            | "searchbox"
            | "checkbox"
            | "radio"
            | "combobox"
            | "listbox"
            | "option"
            | "menuitem"
            | "menuitemcheckbox"
            | "menuitemradio"
            | "tab"
            | "switch"
            | "slider"
            | "spinbutton"
            | "disclosuretriangle"
            | "popupbutton"
    )
}

fn prop_str<'a>(n: &'a Value, name: &str) -> Option<&'a str> {
    n["properties"]
        .as_array()?
        .iter()
        .find(|p| p["name"].as_str() == Some(name))?
        .get("value")?
        .get("value")?
        .as_str()
}

fn prop_bool(n: &Value, name: &str) -> Option<bool> {
    n["properties"]
        .as_array()?
        .iter()
        .find(|p| p["name"].as_str() == Some(name))?
        .get("value")?
        .get("value")?
        .as_bool()
}

fn key_info(key: &str) -> Option<(&'static str, &'static str, i64, &'static str)> {
    Some(match key {
        "Enter" => ("Enter", "Enter", 13, "\r"),
        "Tab" => ("Tab", "Tab", 9, ""),
        "Escape" => ("Escape", "Escape", 27, ""),
        "Backspace" => ("Backspace", "Backspace", 8, ""),
        "Delete" => ("Delete", "Delete", 46, ""),
        "ArrowDown" => ("ArrowDown", "ArrowDown", 40, ""),
        "ArrowUp" => ("ArrowUp", "ArrowUp", 38, ""),
        "ArrowLeft" => ("ArrowLeft", "ArrowLeft", 37, ""),
        "ArrowRight" => ("ArrowRight", "ArrowRight", 39, ""),
        "PageDown" => ("PageDown", "PageDown", 34, ""),
        "PageUp" => ("PageUp", "PageUp", 33, ""),
        "Home" => ("Home", "Home", 36, ""),
        "End" => ("End", "End", 35, ""),
        " " | "Space" => (" ", "Space", 32, " "),
        _ => return None,
    })
}

fn normalize_text(s: &str) -> String {
    s.lines()
        .map(str::trim)
        .filter(|l| !l.is_empty())
        .collect::<Vec<_>>()
        .join("\n")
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
