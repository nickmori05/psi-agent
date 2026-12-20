use anyhow::{bail, Context, Result};
use serde_json::Value;
use std::time::{Duration, Instant};
use tokio::process::Command;
use tokio::sync::Mutex;

const DISPLAY: &str = ":99";
pub const WIDTH: i64 = 1920;
pub const HEIGHT: i64 = 1080;

static CACHE: Mutex<Option<(Instant, u32, Vec<u8>)>> = Mutex::const_new(None);

fn display_cmd(program: &str) -> Command {
    let mut cmd = Command::new(program);
    cmd.env("DISPLAY", DISPLAY).env("HOME", "/var/lib/psi/home");
    cmd
}

/// Capture the desktop, downscale to `width`, and return JPEG bytes.
pub async fn frame(width: u32) -> Result<Vec<u8>> {
    let width = width.clamp(480, 1920);
    {
        let cache = CACHE.lock().await;
        if let Some((at, w, bytes)) = cache.as_ref() {
            if *w == width && at.elapsed() < Duration::from_millis(200) {
                return Ok(bytes.clone());
            }
        }
    }

    let png = "/tmp/psi-desktop-frame.png";
    let jpg = "/tmp/psi-desktop-frame.jpg";
    let shot = display_cmd("scrot")
        .arg("-o")
        .arg(png)
        .output()
        .await
        .context("running scrot")?;
    if !shot.status.success() {
        bail!("scrot: {}", String::from_utf8_lossy(&shot.stderr));
    }

    let conv = display_cmd("convert")
        .arg(png)
        .arg("-resize")
        .arg(format!("{width}x"))
        .arg("-quality")
        .arg("62")
        .arg(jpg)
        .output()
        .await
        .context("running convert")?;
    if !conv.status.success() {
        bail!("convert: {}", String::from_utf8_lossy(&conv.stderr));
    }

    let bytes = tokio::fs::read(jpg).await.context("reading frame")?;
    *CACHE.lock().await = Some((Instant::now(), width, bytes.clone()));
    Ok(bytes)
}

/// Relay a browser input event to the X display with xdotool.
pub async fn input(event: &Value) -> Result<()> {
    let kind = event["type"].as_str().unwrap_or("");
    match kind {
        "move" => {
            let (x, y) = coords(event)?;
            xdotool(&["mousemove", &x.to_string(), &y.to_string()]).await?;
        }
        "click" => {
            let (x, y) = coords(event)?;
            let button = event["button"].as_i64().unwrap_or(1).clamp(1, 3);
            xdotool(&[
                "mousemove",
                &x.to_string(),
                &y.to_string(),
                "click",
                &button.to_string(),
            ])
            .await?;
        }
        "drag" => {
            let x1 = event["x1"].as_i64().context("drag x1")?.clamp(0, WIDTH);
            let y1 = event["y1"].as_i64().context("drag y1")?.clamp(0, HEIGHT);
            let x2 = event["x2"].as_i64().context("drag x2")?.clamp(0, WIDTH);
            let y2 = event["y2"].as_i64().context("drag y2")?.clamp(0, HEIGHT);
            xdotool(&[
                "mousemove", &x1.to_string(), &y1.to_string(),
                "mousedown", "1",
                "mousemove", &x2.to_string(), &y2.to_string(),
                "mouseup", "1",
            ])
            .await?;
        }
        "scroll" => {
            let dy = event["dy"].as_i64().unwrap_or(0);
            let button = if dy > 0 { "5" } else { "4" };
            let count = dy.unsigned_abs().clamp(1, 10);
            for _ in 0..count {
                xdotool(&["click", button]).await?;
            }
        }
        "type" => {
            let text = event["text"].as_str().context("type text")?;
            if text.chars().count() > 4000 {
                bail!("text too long");
            }
            xdotool(&["type", "--delay", "8", "--clearmodifiers", "--", text]).await?;
        }
        "key" => {
            let key = event["key"].as_str().context("key")?;
            if key.is_empty()
                || key.len() > 40
                || !key
                    .chars()
                    .all(|c| c.is_ascii_alphanumeric() || "+-_.".contains(c))
            {
                bail!("invalid key");
            }
            xdotool(&["key", "--clearmodifiers", key]).await?;
        }
        other => bail!("unknown input type: {other}"),
    }
    Ok(())
}

fn coords(event: &Value) -> Result<(i64, i64)> {
    let x = event["x"].as_i64().context("x")?.clamp(0, WIDTH);
    let y = event["y"].as_i64().context("y")?.clamp(0, HEIGHT);
    Ok((x, y))
}

async fn xdotool(args: &[&str]) -> Result<()> {
    let out = display_cmd("xdotool")
        .args(args)
        .output()
        .await
        .context("running xdotool")?;
    if !out.status.success() {
        bail!("xdotool: {}", String::from_utf8_lossy(&out.stderr));
    }
    Ok(())
}
