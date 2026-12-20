# Psi Code — macOS client

Cursor-inspired coding client. The UI is React + TypeScript + Vite, hosted in a
**Tauri 2 (Rust)** macOS shell. The shell owns native concerns and will host the
DeepSeek Harness engine over ACP.

## Run

```bash
cd app-layer/macos/psi-code
npm install

# Browser preview
npm run dev
# http://127.0.0.1:5173

# Native macOS app
npm run dev:app

# Release .app bundle
npm run build:app
# src-tauri/target/release/bundle/macos/Psi Code.app
```

`dev` and `dev:app` both use port 5173, so stop the browser dev server before
starting the native app. `?settings=1` opens the settings window directly.

## Layout

```text
app-layer/macos/psi-code/
  src/                    React UI
    App.tsx               Main client shell
    Settings.tsx          Settings window
    data.ts               Mock seed sessions and model catalog
    lib/commands.tsx      Slash command catalog + inline token rendering
    lib/context.ts        Context-window estimate
    lib/options.ts        Model and branch options
    lib/engine.ts         Typed bridge to the Rust engine commands
    styles.css            Shared styling
  src-tauri/              Rust + Tauri 2 native client
    src/lib.rs            App setup, commands, IPC boundary
    src/engine/mod.rs     Engine boundary types
    src/engine/harness.rs DeepSeek Harness discovery
    tauri.conf.json       Window + bundle config
    icons/                Generated app icons
```

## Engine boundary

The native shell is the correct place for the agent engine: the renderer should
only call typed Tauri commands/events.

- `engine_status` is exposed from Rust and currently detects the DeepSeek
  Harness CLI via `PSI_HARNESS_BIN`, `DSH_BIN`, or `dsh` on PATH.
- `src/lib/engine.ts` is the typed renderer bridge for that command.
- The customized DeepSeek loop lives separately in [harness/deepseek-loop](../../../../../harness/deepseek-loop). It is a slim fork of the official `@deepseek-ai/dsh-agent-loop`; the installed DSH CLI is still the current runner.
- No engine transport is connected yet. The UI still runs on mock conversations.

Next step: customize the loop, expose it through a DSH profile, and add the ACP
client in `src-tauri/src/engine/` to map session/prompt/update/permission/model
messages to Tauri commands and events. Local workspace operations (files, git,
terminal, session history) stay owned by Psi Code rather than the VM.

## What is interactive today

- Sessions, rename, pin, delete, slash-command autocomplete, inline command tokens.
- Composer model picker, branch search/select, context ring + breakdown.
- While the agent is running: steer (posts immediately with a Steering tag), queue (held above composer), or interrupt.
- Inline harness question cards with lettered options, Recommended badge, Other input, and Skip/Continue.
- Right rail: Files, Terminal, Browser, Side Chat.
- Settings: General, Models/API providers, and MCPs config scaffold.
- Command palette: Cmd/Ctrl+K.

## Mock routing

Mock mode only, until the harness is wired:

- `brightspace`, browser, desktop, terminal, VM, downloads → `computer_task` (VM).
- Gmail/email/inbox → `gmail_search` (no VM).
- research/search/look up → `web_search` (no VM).
- jokes/plain chat → no tool.
- files/code → `read_file`.
