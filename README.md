# Psi

**A personal AI operator that runs its own computer.** Psi is not a chat wrapper. It drives a real, persistent Chrome browser and a Linux desktop in the cloud, stays logged in to your accounts, and completes multi-step tasks end to end: research, account workflows, inbox triage, scheduling, and the repetitive web busywork nobody wants to do by hand.

You talk to it from native macOS and iOS apps or a lightweight web console. You can watch it work on a live desktop stream and take control at any moment.

<p align="center">
  <img src="docs/desktop.png" alt="Psi's cloud desktop with a headed Chrome instance" width="720">
</p>

---

## Why Psi exists

Most "AI agents" are either chatbots with a search tool or brittle scripts that break when a page changes. Psi is built around three ideas:

1. **A real browser with a real identity.** One long-lived Chrome profile keeps your sessions, so the agent works the way you would. There is no per-task headless sandbox that has to log in again every time.
2. **Real input, not DOM tricks.** Every click and keystroke is a trusted input event (`isTrusted === true`) sent through the Chrome DevTools Protocol. If something can't be clicked like a human would click it, the agent falls back to coordinates and vision instead of faking it.
3. **It gets cheaper with use.** Successful multi-step tasks are distilled into reusable playbooks. The tenth run of a workflow is faster and uses fewer tokens than the first.

## Features

| Area | What it does |
| --- | --- |
| **Browser control** | CDP driver with trusted mouse and keyboard input, accessibility-tree snapshots with numbered refs, tabs, dialogs, uploads, and screenshots |
| **Desktop control** | Shell access, native GUI input through xdotool, desktop screenshots with vision, clipboard, and window management |
| **Agent loop** | Streaming tool calls, live steering mid-task, `ask_user` for real blockers (2FA, CAPTCHA), step budgets, and context compaction |
| **Memory** | Durable user facts, learned per-site playbooks, and an episode log with `recall` |
| **Credentials vault** | Secrets stored in GCP Secret Manager with URL and app-name matching (`vault_find`, `vault_get`) and built-in TOTP. Secrets are never echoed to the model's output |
| **Mail** | Gmail read, search, and send over OAuth |
| **Scheduling** | Daily, weekly, or one-off jobs through Cloud Scheduler. The cloud box wakes, runs the job, and goes back to sleep |
| **Live desktop** | Picture-in-picture stream of the agent's screen with a take-control relay on the same session |
| **Native apps** | SwiftUI clients for macOS and iOS (Psi and Bot), plus **Psi Code**, a Tauri 2 coding client |
| **Evals** | A task suite covering forms, logins, downloads, checkout flows, and CAPTCHA handling |

The agent has **48 tools** across browser, desktop, memory, vault, mail, scheduling, and skills.

## Architecture

```
 SwiftUI macOS / iOS ──HTTPS / SSE──┐
 Web console ───────────────────────┤
                                    ▼
                    psi-server  (Rust · axum · in-process agent)
                                    │
                                    ├── CDP websocket ──► Chrome (persistent profile)
                                    │                     └── Xvfb + noVNC on the cloud box
                                    ├── LLM API (OpenAI-compatible, streaming tool calls)
                                    ├── Secret Manager vault · Gmail OAuth · Cloud Scheduler
                                    └── Local store: facts, playbooks, episodes
```

One process, one user, one browser. It is deliberately not a set of microservices. The full design reasoning is in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

### How a task runs

1. The system prompt is assembled with a static, cache-friendly prefix first, followed by user facts and any matching playbooks.
2. The model streams a turn. Text goes to the UI, and tool calls are assembled from the stream.
3. Tools execute in order. Navigation returns a fresh accessibility snapshot in the same call, and other actions return a one-line confirmation. This cuts round trips, which is the biggest lever on speed.
4. The loop repeats until the task is done, the step budget runs out, or the user stops it.
5. When a task of three or more steps succeeds, a cheap follow-up call distills it into a playbook for next time.

### Speed and cost choices

- It observes through the **accessibility tree, not pixels**, which is 10 to 50 times cheaper than screenshots and more reliable than raw DOM for labels.
- The default model is a fast, non-thinking one. Any OpenAI-compatible endpoint works.
- Prompts are ordered to maximize cache hits (cached tokens cost far less than misses).
- Token counts, tokens per second, and time to first token stream to the UI so regressions are visible.

## Repository layout

```
crates/
  psi-browser/     CDP client and browser driver (trusted input, AX snapshots)
  psi-core/        Config, LLM streaming client, prompts, memory, events
  psi-server/      Agent loop, HTTP/SSE API, desktop control, vault, mail, profile
  psi-control/     Control-plane service (wake/sleep, scheduling)
app-layer/
  ios/             SwiftUI iOS apps (Psi, Bot) and the shared PsiMobileKit package
  macos/psi-bot/   SwiftUI macOS client
  macos/psi-code/  Psi Code: React + TypeScript UI in a Tauri 2 (Rust) shell
  branding/        App icons and logo assets
harness/           Coding-agent loop, ACP steering bridge, and MCP servers for Psi Code
services/          Cloud Run services (session history mirror, knowledge API)
deploy/            Cloud VM bootstrap, systemd units, power watchdog, Chrome policy
evals/             Task suite and runner
web/               Zero-build web console
scripts/           Vault helpers, Gmail OAuth tool, fake LLM server for testing
```

## Quickstart

Requirements: Rust (stable), Chrome or Chromium, and an API key for an OpenAI-compatible model.

```bash
git clone <this repo> psi && cd psi
cp .env.example .env          # add PSI_API_KEY
cargo run -p psi-server -- serve
# open http://127.0.0.1:8787
```

You can run the whole loop with no API key using a scripted model:

```bash
PSI_MOCK=1 cargo run -p psi-server -- serve
```

You can also test the real streaming path without spending tokens:

```bash
python3 scripts/fake_llm.py &
PSI_BASE_URL=http://127.0.0.1:9099 PSI_API_KEY=fake cargo run -p psi-server -- serve
```

### CLI

```bash
cargo run -p psi-server -- browse https://example.com            # print the semantic snapshot
cargo run -p psi-server -- shot   https://example.com out.jpg    # screenshot
cargo run -p psi-server -- selftest                              # asserts trusted input + JS state
```

## Configuration

Everything is set through environment variables or `.env`. Only an API key is required for live runs.

| Variable | Default | Notes |
| --- | --- | --- |
| `PSI_API_KEY` | none | Model API key |
| `PSI_MODEL` | `deepseek-flash` | Any model your endpoint serves |
| `PSI_BASE_URL` | `https://api.deepseek.com` | Any OpenAI-compatible endpoint |
| `PSI_THINKING` | `0` | `1` enables reasoning mode |
| `PSI_MAX_STEPS` | `60` | Hard ceiling per task |
| `PSI_BIND` | `127.0.0.1:8787` | API bind address |
| `PSI_TOKEN` | unset | If set, required as `Authorization: Bearer …` |
| `PSI_CHROME_PORT` | `9222` | CDP port |
| `PSI_CHROME_PROFILE` | `.psi/chrome-profile` | The persistent browser identity lives here |
| `PSI_HEADLESS` | `1` | Set to `0` on the cloud box (Xvfb + noVNC) |
| `PSI_MOCK` | `0` | Scripted model for offline testing |
| `PSI_DATA_DIR` | `.psi` | Memory, screenshots, Chrome profile |
| `PSI_PROJECT` | `your-gcp-project` | GCP project for the vault and scheduler |

Hostnames such as `psi.example.com` and `code.example.com` in the apps and services are placeholders. Point them at your own deployment.

## Cloud deployment

The intended setup is a small GCE VM (for example `e2-standard-2`) running an XFCE desktop, headed Chrome, and `psi-server` under systemd. A power watchdog parks the machine outside working hours, and Cloud Scheduler wakes it for scheduled jobs. See `deploy/` for the bootstrap script, systemd units, and Chrome policy.

## Security model

Psi is built for **one user**. The Chrome profile on disk holds live sessions, so treat the machine like a password manager:

- No public ports. Reach it over Tailscale, SSH, or an identity-aware proxy such as Cloudflare Access.
- Always set `PSI_TOKEN` when anything other than localhost can reach the API.
- Credentials live in a secrets manager, never in the repo, prompts, or logs.
- Do not run it on a shared host or add a second user.

## Roadmap

- Vision fallback for cross-origin iframes and canvas UIs
- PDF reading and richer file handling
- Push notifications and background watchers
- Wiring the Psi Code harness fully into the desktop client

## License

MIT. See [LICENSE](LICENSE). The forked DeepSeek Harness components in `harness/deepseek-loop` and `harness/psi-acp-steer` keep their original MIT licenses.
