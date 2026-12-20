# Architecture

## Shape

```
SwiftUI mac / iOS  ──HTTPS/SSE──┐
web console (dev)  ─────────────┤
                                ▼
                       psi-server (Rust, axum, in-process agent)
                                │
                                ├── CDP websocket ──► Chrome (persistent profile)
                                │                     └── Xvfb/noVNC on the cloud box
                                ├── DeepSeek API (streaming, tool calls)
                                └── .psi/memory.json (facts + playbooks)
```

One process, one user, one browser. Deliberately not microservices.

## Why CDP and not Playwright

We need two things Playwright makes awkward: a browser that survives across tasks with a
real logged-in profile, and human takeover of the *same* browser. A long-lived Chrome with
`--remote-debugging-port` plus a thin CDP client gives both. It also keeps the engine pure
Rust with no Node sidecar.

## Input is real, not scripted

Clicks go through `Input.dispatchMouseEvent` (move → press → release at coordinates), and
typing goes through one `Input.dispatchKeyEvent` keydown/keyup pair *per character*, the
same primitive Puppeteer uses. The page sees `isTrusted === true` for all of it. There is
no `element.click()` fallback: if an element has no real input point, the tool fails and
the model must use coordinates instead. `selftest` asserts both facts on a real page.

The one thing that is not "real" is URL navigation (`Page.navigate`), which is equivalent
to typing an address, not clicking the address bar. Desktop input *outside* Chrome
(native dialogs, password prompts) will need xdotool on the cloud box.

## Observation: accessibility tree, not screenshots

`Accessibility.getFullAXTree` is reduced to interactive roles with names, values, state,
and a stable per-snapshot ref (`[7] button "Sign in"`). That is 10–50× cheaper than pixels
and more reliable than raw DOM for labels. `navigate` returns a snapshot in the same call,
which removes a round trip from every page transition.

Screenshots exist for the human (live frame) and will be the fallback for cross-origin
iframes and canvas UIs, where refs have no resolvable box model. `deepseek-flash` is
vision-capable, so that fallback is available — it just is not wired yet.

## The loop

1. System prompt (static prefix first, for prompt-cache hits) + facts + relevant playbooks.
2. Model streams a turn. Deltas go to the UI; tool calls accumulate from fragments.
3. Execute tool calls in order. `navigate` and URL-changing clicks return a fresh snapshot;
   other actions return a one-line ack. This is the "balanced" verification policy.
4. Repeat until `done`, no tool calls, stop, or `PSI_MAX_STEPS`.
5. On success with ≥3 steps, a cheap non-streaming call distills a playbook; it is stored
   and injected next time the task matches. Facts can be stored mid-task with `remember`.

Steering: a message sent while a task runs is queued and injected at the next step, unless
the agent is inside `ask_user`, in which case it is the answer. `ask_user` is for blockers
(2FA, CAPTCHA, a genuinely ambiguous choice), never for permission — the request itself is
the authorization.

## Speed and cost

- `deepseek-flash` non-thinking, `thinking: {"type": "disabled"}`.
- Cache-friendly prefix: static prompt first, volatile context last. Cache hits are ~50×
  cheaper than misses.
- Snapshot-on-navigation, ack-on-click. Fewer round trips is the main lever.
- Observation compaction past ~400 KB of context; tool-output caps.
- Stats (tokens, tok/s, TTFT) are streamed to the UI so regressions are visible.

## Memory

`facts`: short durable statements about the user, capped at 200.
`playbooks`: `{title, domain, goal, steps[], notes, uses}`. Semantic anchors only — no refs
or pixel coordinates, which rot. Retrieval is token-overlap scoring, not embeddings (for
now). This is what makes "check Brightspace" cheaper on the tenth run than the first.

## Trust boundary

The Chrome profile contains live sessions. The box must be treated as a credential store.
Intended deployment: Tailscale-only access, no public ports, single bearer token, disk
encryption at rest. The token is not real auth — do not add a second user.

## Known gaps

- Cross-origin iframe refs (Google sign-in) need the vision/coordinate path.
- No file download/upload tool yet; no PDF reading.
- No email/calendar tools yet, so 2FA-by-email requires a browser mailbox.
- No push notifications; watchers are not built.
- Mac/iOS clients not started.
- Chrome is launched with `--no-sandbox` because the driver runs inside container/agent
  sandboxes. Revisit for the cloud box.
