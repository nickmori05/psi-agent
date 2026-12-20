mod agent;
mod api;
mod cookies;
mod desktop;
mod fastpath;
mod google;
mod oauth;
mod profile;
mod episodes;
mod vault;

use anyhow::{Context, Result};
use clap::{Parser, Subcommand};
use std::path::PathBuf;
use std::sync::Arc;

use psi_browser::Browser;
use psi_core::Config;

#[derive(Parser)]
#[command(name = "psi", version, about = "Personal agent with a real browser")]
struct Cli {
    #[command(subcommand)]
    command: Option<Command>,
}

#[derive(Subcommand)]
enum Command {
    /// Run the API + dev UI.
    Serve,
    /// Navigate somewhere and print the semantic snapshot.
    Browse { url: String },
    /// Navigate somewhere and save a JPEG screenshot.
    Shot { url: String, out: PathBuf },
    /// Exercise refs, typing, clicking, and JS-rendered state.
    Selftest,
}

#[tokio::main]
async fn main() -> Result<()> {
    dotenvy::dotenv().ok();
    let cli = Cli::parse();

    let filter = std::env::var("RUST_LOG").unwrap_or_else(|_| "info,psi_server=debug".into());
    tracing_subscriber::fmt()
        .with_env_filter(filter)
        .with_target(false)
        .compact()
        .init();

    let cfg = Arc::new(Config::from_env()?);
    cfg.ensure_dirs().context("creating data directories")?;

    match cli.command.unwrap_or(Command::Serve) {
        Command::Serve => serve(cfg).await,
        Command::Browse { url } => {
            let browser = Browser::launch_or_connect(&cfg.chrome).await?;
            let snap = browser.navigate(&url).await?;
            println!("{}", snap.render());
            browser.shutdown().await;
            Ok(())
        }
        Command::Shot { url, out } => {
            let browser = Browser::launch_or_connect(&cfg.chrome).await?;
            browser.navigate(&url).await?;
            tokio::time::sleep(std::time::Duration::from_millis(2600)).await;
            let bytes = browser.screenshot().await?;
            std::fs::write(&out, bytes)?;
            println!("wrote {}", out.display());
            browser.shutdown().await;
            Ok(())
        }
        Command::Selftest => selftest(cfg).await,
    }
}

async fn serve(cfg: Arc<Config>) -> Result<()> {
    let browser = Arc::new(Browser::launch_or_connect(&cfg.chrome).await?);
    let agent = agent::Agent::new(cfg.clone(), browser.clone());

    let app = api::router(api::AppState { agent, cfg: cfg.clone() });
    let listener = tokio::net::TcpListener::bind(&cfg.bind)
        .await
        .with_context(|| format!("binding {}", cfg.bind))?;

    tracing::info!(
        "psi listening on http://{} | model={} | thinking={} | mock={} | auth={}",
        cfg.bind,
        cfg.model,
        cfg.thinking,
        cfg.mock,
        if cfg.token.is_some() { "token" } else { "off" }
    );

    axum::serve(listener, app)
        .with_graceful_shutdown(async {
            let _ = tokio::signal::ctrl_c().await;
        })
        .await
        .context("serving")?;
    browser.shutdown().await;
    Ok(())
}

const SELFTEST_PAGE: &str = r##"<!doctype html>
<html><head><meta charset="utf-8"><title>Psi driver test</title></head>
<body>
  <h1>Psi driver test</h1>
  <p id="out">idle</p>
  <label for="q">Search field</label>
  <input id="q" placeholder="Type here" aria-label="Search field">
  <button id="go" onclick="document.getElementById('out').innerText='clicked:'+document.getElementById('q').value">Go</button>
  <a href="#details" id="more">Show details</a>
  <div id="details" style="display:none">hidden details</div>
  <script>
    window.__events = [];
    function rec(e) {
      var what = (e.type === 'keydown') ? e.key : (e.target && e.target.id ? e.target.id : '?');
      window.__events.push(e.type + ':' + what + ':' + e.isTrusted);
    }
    document.addEventListener('click', rec, true);
    document.addEventListener('keydown', rec, true);
  </script>
  <script>
    document.getElementById('more').addEventListener('click', function (e) {
      e.preventDefault();
      document.getElementById('details').style.display = 'block';
    });
  </script>
</body></html>"##;

async fn selftest(cfg: Arc<Config>) -> Result<()> {
    let path = cfg.data_dir.join("selftest.html");
    std::fs::write(&path, SELFTEST_PAGE)?;
    let url = format!("file://{}", path.canonicalize()?.display());

    let browser = Browser::launch_or_connect(&cfg.chrome).await?;
    let snap = browser.navigate(&url).await?;
    println!("--- initial snapshot ---\n{}", snap.render());

    let field = snap
        .elements
        .iter()
        .find(|e| e.role == "textbox")
        .context("no textbox in snapshot")?;
    println!("\n[1/3] typing into ref [{}] {}", field.r, field.name);
    browser.type_text("hello", Some(field.r), true, false).await?;

    println!("[2/3] clicking by text \"Go\"");
    browser.click_text("Go").await?;
    let text = browser.read_text().await?;
    println!("page text after click: {}", text.replace('\n', " | "));
    anyhow::ensure!(text.contains("clicked:hello"), "typed value did not reach the DOM");

    let ev = browser.eval("window.__events").await?;
    let events: Vec<String> = ev
        .as_array()
        .map(|a| a.iter().filter_map(|v| v.as_str().map(String::from)).collect())
        .unwrap_or_default();
    println!("input events seen by the page: {events:?}");
    anyhow::ensure!(!events.is_empty(), "the page recorded no input events");
    anyhow::ensure!(
        events.iter().all(|e| e.ends_with(":true")),
        "the page saw UNTRUSTED synthetic events: {events:?}"
    );
    let keydowns = events.iter().filter(|e| e.starts_with("keydown:")).count();
    anyhow::ensure!(keydowns >= 5, "expected per-keystroke typing, saw only {keydowns} keydowns");
    anyhow::ensure!(
        events.iter().any(|e| e.starts_with("click:go:")),
        "the button click was not recorded as a trusted click"
    );
    println!("input authenticity: every event isTrusted=true, {keydowns} discrete keystrokes");

    println!("[3/3] clicking \"Show details\" and checking JS state");
    let snap = browser.snapshot().await?;
    let more = snap
        .elements
        .iter()
        .find(|e| e.name.to_lowercase().contains("show details"))
        .context("could not find the details link")?;
    browser.click_ref(more.r).await?;
    let text = browser.read_text().await?;
    anyhow::ensure!(text.contains("hidden details"), "JS click did not reveal the div");

    let shot = browser.screenshot().await?;
    let out = cfg.data_dir.join("selftest.jpg");
    std::fs::write(&out, &shot)?;
    println!("\nSELFTEST PASSED — screenshot {} ({} bytes)", out.display(), shot.len());

    browser.shutdown().await;
    Ok(())
}
