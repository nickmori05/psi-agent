use anyhow::Result;
use std::path::{Path, PathBuf};

/// Everything the engine needs to boot. Env-driven; no secrets in code.
#[derive(Debug, Clone)]
pub struct Config {
    pub bind: String,
    pub token: Option<String>,
    pub model: String,
    pub base_url: String,
    pub api_key: Option<String>,
    pub thinking: bool,
    pub max_steps: usize,
    pub max_task_secs: u64,
    pub mock: bool,
    pub data_dir: PathBuf,
    pub power_file: PathBuf,
    pub history_file: PathBuf,
    pub workspace_dir: PathBuf,
    pub schedule_start: u32,
    pub schedule_end: u32,
    pub idle_suspend_secs: u64,
    pub control_url: Option<String>,
    pub control_token: Option<String>,
    pub chrome: ChromeConfig,
}

#[derive(Debug, Clone)]
pub struct ChromeConfig {
    pub path: Option<PathBuf>,
    pub port: u16,
    pub profile: PathBuf,
    pub headless: bool,
    pub width: u32,
    pub height: u32,
    pub connect_only: bool,
}

impl Config {
    pub fn from_env() -> Result<Self> {
        let data_dir = PathBuf::from(env_or("PSI_DATA_DIR", ".psi"));
        let chrome_profile = PathBuf::from(env_or(
            "PSI_CHROME_PROFILE",
            &data_dir.join("chrome-profile").to_string_lossy(),
        ));

        let power_file = PathBuf::from(env_or(
            "PSI_POWER_FILE",
            &data_dir.join("keep_awake").to_string_lossy(),
        ));
        let history_file = data_dir.join("chat.json");
        let workspace_dir = env_opt("PSI_WORKSPACE")
            .map(PathBuf::from)
            .unwrap_or_else(|| {
                let deployed = PathBuf::from("/var/lib/psi/workspace");
                if deployed.exists() {
                    deployed
                } else {
                    std::env::current_dir().unwrap_or_else(|_| PathBuf::from("."))
                }
            });

        Ok(Self {
            bind: env_or("PSI_BIND", "127.0.0.1:8787"),
            token: env_opt("PSI_TOKEN").filter(|s| !s.is_empty()),
            model: env_or("PSI_MODEL", "deepseek-flash"),
            base_url: env_or("PSI_BASE_URL", "https://api.deepseek.com"),
            api_key: env_opt("PSI_API_KEY").or_else(|| env_opt("DEEPSEEK_API_KEY")),
            thinking: env_flag("PSI_THINKING", false),
            max_steps: env_or("PSI_MAX_STEPS", "60").parse().unwrap_or(60),
            max_task_secs: env_or("PSI_MAX_TASK_SECS", "600").parse().unwrap_or(600),
            mock: env_flag("PSI_MOCK", false),
            data_dir,
            power_file,
            history_file,
            workspace_dir,
            schedule_start: env_or("PSI_SCHEDULE_START", "9").parse().unwrap_or(9),
            schedule_end: env_or("PSI_SCHEDULE_END", "21").parse().unwrap_or(21),
            idle_suspend_secs: env_or("PSI_IDLE_SUSPEND_SECS", "300").parse().unwrap_or(300),
            control_url: env_opt("PSI_CONTROL_URL"),
            control_token: env_opt("PSI_CONTROL_TOKEN"),
            chrome: ChromeConfig {
                path: env_opt("PSI_CHROME_PATH").map(PathBuf::from),
                port: env_or("PSI_CHROME_PORT", "9222").parse().unwrap_or(9222),
                profile: chrome_profile,
                headless: env_flag("PSI_HEADLESS", true),
                width: env_or("PSI_WIDTH", "1440").parse().unwrap_or(1440),
                height: env_or("PSI_HEIGHT", "900").parse().unwrap_or(900),
                connect_only: env_flag("PSI_CHROME_CONNECT_ONLY", false),
            },
        })
    }

    pub fn ensure_dirs(&self) -> Result<()> {
        std::fs::create_dir_all(&self.data_dir)?;
        std::fs::create_dir_all(&self.chrome.profile)?;
        Ok(())
    }

    pub fn resolved_chrome_path(&self) -> Option<PathBuf> {
        if let Some(p) = &self.chrome.path {
            return Some(p.clone());
        }
        let mac = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";
        if Path::new(mac).exists() {
            return Some(PathBuf::from(mac));
        }
        for candidate in ["google-chrome", "google-chrome-stable", "chromium", "chromium-browser"] {
            if let Ok(out) = std::process::Command::new("which").arg(candidate).output() {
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
}

fn env_opt(key: &str) -> Option<String> {
    std::env::var(key).ok()
}

fn env_or(key: &str, default: &str) -> String {
    std::env::var(key).unwrap_or_else(|_| default.to_string())
}

fn env_flag(key: &str, default: bool) -> bool {
    match std::env::var(key) {
        Ok(v) => matches!(v.trim().to_ascii_lowercase().as_str(), "1" | "true" | "yes" | "on"),
        Err(_) => default,
    }
}
