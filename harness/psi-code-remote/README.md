# Psi Code Remote

A phone-friendly console that runs the real DeepSeek Harness on the Mac, in the Psi repository.

## Surface

- Public URL: `https://code.example.com`
- Cloudflare Access app: Psi Code Remote, owner email `owner@example.com`, 30-day session and one-time PIN.
- The local server binds only to `127.0.0.1:8788`.
- A separate Cloudflare Tunnel (`psi-code`) routes only `code.example.com` to that port.
- The origin verifies the Cloudflare Access RS256 JWT: issuer, audience, expiry, and signature against the team's certs. Email assertions must match the owner address; non-identity service-token assertions are accepted because Access has already enforced the app policy. Mutating requests with a foreign Origin are refused. Direct loopback requests are allowed for local health checks.

## Run

```bash
node harness/psi-code-remote/server.mjs
```

It runs DSH with an isolated home at `~/Library/Application Support/Psi Code/dsh-remote` and the same official MCP servers as the desktop app, minus the questions bridge (the remote page has no question card). It defaults to Ask permission mode. `/permissions` approvals appear in the phone UI.

The Mac must be awake and the launchd agents `ai.psi.code-remote` and `ai.psi.code-tunnel` loaded for remote access:

```bash
launchctl list | grep ai.psi.code
launchctl kickstart -k gui/$(id -u)/ai.psi.code-remote
launchctl kickstart -k gui/$(id -u)/ai.psi.code-tunnel
```

Access audience: `PSI_REMOTE_ACCESS_AUD` (set in the launchd plist).
Tunnel token: `~/.psi/remote/cloudflared-token` (mode 600, not in git). Logs: `~/.psi/remote/server.log` and `~/.psi/remote/tunnel.log`.

## Security notes

- No engine API key or Cloudflare token is included in the page or API responses.
- The DSH child environment scrubs ambient API keys, tokens, secrets, and passwords before adding the DeepSeek key.
- The remote console has its own DSH sessions; it does not share transcript state with Psi Code desktop windows.
- Remote sessions are in memory and are lost when the remote server restarts.
