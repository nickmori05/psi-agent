# psi-acp-steer

This is a fork of DeepSeek Harness's `@deepseek-ai/dsh-acp` 0.3.0-rc.2 ACP
bridge with two additions:

1. A non-standard `dsh/session/steer` request.
2. Live assistant token streaming from DSH's `agent/assistant-stream` frames.

The stock ACP bridge accepts only one `session/prompt` at a time. Psi Code needs
to add a message to a turn that is already running, so this fork exposes the
agent loop's existing `agent.steer()` path instead of `agent.followup()`:

```json
{
  "method": "dsh/session/steer",
  "params": {
    "sessionId": "the ACP session id",
    "prompt": [{ "type": "text", "text": "the steering message" }]
  }
}
```

It admits the content through the same image/text admission path as
`session/prompt`, queues the message in the agent's next-step inbox, and returns
`{ "messageId": "..." }`. It does not cancel the active prompt. If a first
prompt is still creating its session/config, a steer waits briefly for that
prompt to become real; an already-running autonomous turn is steerable without
an ACP prompt slot. When the agent claims the steered message, the bridge emits
a `psi_steering_claimed` update with its `messageId` so Psi Code can clear the
steering label.

## Live token streaming

The stock ACP bridge projects only the completed `assistant/message` event, so a
whole answer arrives at once. This fork also subscribes to
`agent/assistant-stream` and forwards text and reasoning deltas immediately as
standard ACP `agent_message_chunk` / `agent_thought_chunk` updates. For the same
turn and step, the completed message's text and reasoning content is suppressed
so it is not delivered twice; usage, images, and other committed blocks still
come from the final message.

The stream uses each attempt id as the ACP message id, so Psi Code can keep each
model step separated. If a provider does not emit live text for a step, the
bridge falls back to the completed message content.

ACP has no retract primitive, so text already streamed from a provider attempt
that later fails and is retried can remain visible. Normal completed attempts
are streamed once, and the final committed message is not re-appended.

The bundle's patch disables the stock `acp` row and mounts this fork under the
row id `psi-acp-steer`. The fork keeps the stock row config
(`deepseek-official` / `deepseek-flash`, the image-capable V4.1 Flash route).
The same patch sets a `system-prompt` `personaSuffix` describing Psi Code's
identity, app architecture, steering and subagent semantics, working rules, and
short-answer style. This lives in the profile instead of a repo `AGENTS.md`
because Psi Code can be pointed at any repository folder.
The fork also publishes `psi_agent_activity` session updates with live
`mainWorking`, `activeSubagents`, and per-child `subagents` status values. Psi
Code uses the per-child list for its Working/Done sections. Psi Code uses that signal for the
"Agents working" pulse only while the main agent is idle. It mounts the same ACP
MCP servers on direct delegated children, mirrors the parent's approval policy
so Ask-mode child permission requests route through the root ACP session, and
forwards child tool/text/user updates with `subagentName` for the subagent detail.
`psi_main_turn` updates let Psi Code render the main agent's post-completion
turns as new main-chat messages. The custom `psi/subagents/message` request
delivers a user message straight to a named child, and direct child user
messages are forwarded back as `psi_subagent_user` updates. The
`psi/subagents/stop-all` request interrupts every descendant of a chat's
subagent tree for the Stop all control.

## Install into Psi Code's DSH engine profile

```sh
DSH_HOME="$HOME/Library/Application Support/Psi Code/dsh" \
  "/Applications/DeepSeek Harness.app/Contents/Resources/runtime/cli/bin/dsh" \
  plugin --profile acp add "$PWD/harness/psi-acp-steer"
```

The profile manager links the package and selects the bundle. Restart Psi Code
so its engine process loads the replacement ACP row.

To remove it again:

```sh
DSH_HOME="$HOME/Library/Application Support/Psi Code/dsh" \
  "/Applications/DeepSeek Harness.app/Contents/Resources/runtime/cli/bin/dsh" \
  plugin --profile acp remove psi-acp-steer
```

This fork is pinned to DSH 0.3.0-rc.2 because it copies that release's compiled
`dsh-acp` bridge. Update it alongside DSH upgrades.
