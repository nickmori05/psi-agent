# Psi DeepSeek Loop

This folder is a slim, editable fork of DeepSeek Harness’s concrete agent loop
(`@deepseek-ai/dsh-agent-loop`). It is intentionally limited to the loop package:
creation/resume, inbox handling, streamed assistant output, tool-call steps,
failure/cancellation behavior, and durable session coordination.

The upstream DSH CLI remains untouched. It is still the runner used by the
desktop engine boundary (`src-tauri/src/engine/harness.rs`). This folder is where
we will add Psi-specific behavior before wiring it into the interface.

## Source layout

```text
src/index.ts            Loop plugin entry, config schema, factory registration
src/agent.ts            Concrete recursive model/tool loop
src/assistant-stream.ts Assistant stream handling
src/inbox.ts            Pending steering/input projection
src/runtime-context.ts  Runtime context projection
src/constants.ts        Shared defaults
```

## Develop

```bash
npm install
npm run typecheck
npm run build
```

Source is attributed and MIT-licensed; see `UPSTREAM.md` and `LICENSE`.

## Integration status

Not wired to Psi Code yet. The next steps are to customize the loop, then make
it available to the DSH host/profile, and finally bridge it over ACP to the
Tauri UI, replacing the CLI only when that path is ready.
