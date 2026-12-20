# Psi iOS architecture

Two iPhone clients, one shared visual layer, and no model keys on the device.

```text
                        ┌────────────────────────────────────────────┐
                        │             Cloudflare Access              │
                        │   service token / owner login  ·  JWT      │
                        └───────────────┬────────────────────────────┘
                                        │
             ┌──────────────────────────┼──────────────────────────────┐
             │                          │                              │
             ▼                          ▼                              ▼
   psi.example.com        code.example.com/cloud       psi-control (Cloud Run)
   ┌───────────────────┐      ┌──────────────────────────┐      ┌────────────────────────┐
   │ Psi box (GCE)     │      │ Cloudflare Worker        │      │ wake / status / sleep  │
   │ headed Chrome +   │      │ → psi-code-cloud         │      └───────────┬────────────┘
   │ Psi agent server  │      │ → Firestore              │                  │
   └───────────────────┘      └────────────┬─────────────┘                  │
                                           ▲                                 │
                                           │ read-only                       │
                                      ┌────┴─────────────┐
                                      │ Psi iOS          │
                                      └──────────────────┘
                                                                              │
                                           Psi Code macOS ──sync token───────┘
                                           (read-only history + presence)

   Bot iOS ── bundled bearer ──► psi-chat (Cloud Run) ──► DeepSeek chat + web search
                                        │
                                        └──► GCS: conversation json + profile.json
```

## Services

| Service | Runtime | Responsibility |
| --- | --- | --- |
| `psi` GCE VM | `e2-custom-4-8192` in `us-west1-a`, suspended when idle | Live Psi personal agent, headed Chrome, browser/desktop state, task execution |
| `psi-chat` | Cloud Run, `us-west1`, min 0 / max 1 | Always-on chat harness: web search/fetch, durable profile memory, separate conversations |
| `psi-control` | Cloud Run, `us-west1` | Token-protected wake, status, and sleep calls for the VM |
| `psi-code-cloud` | Cloud Run, `us-west1`, min 0 / max 1 | Read-only Psi Code history and live running presence |
| Psi Code Cloud Worker | Cloudflare Worker | Routes `code.example.com/cloud*` to `psi-code-cloud` without exposing it |
| Cloudflare Access | Edge | Owner login or service-token auth in front of both hosts |

The iOS apps do not talk to DeepSeek directly and do not contain a model or engine
API key. Bot chat does not wake the Psi Code VM: it calls the always-on `psi-chat`
harness. The Psi Code VM is deliberately suspended when idle; only computer tasks
wake it through `psi-control`. Cloud Run scales to zero and has no always-on cost.

## Bot app

`bot` is the Grok-style multi-bot SwiftUI client. Bot personas, names, symbols,
colors, and per-bot threads are local state, persisted in
`Application Support/BotMobile/state.json`. The app ships with a bundled
`chat-backend.json` (ignored by git) containing the single-owner harness URL and
bearer token; there is no sign-in or connection screen.

1. A message is sent to the always-on `psi-chat` Cloud Run service with the bot's
   name and system prompt as the profile prefix and the bot's stable conversation
   ID (`bot-<bot uuid>`).
2. The harness runs its own tool loop: web search/fetch, durable profile memory,
   and optional connected Gmail/computer tools. It never wakes the VM for chat.
3. Each bot gets a separate backend conversation. The local thread is persisted
   after every user/assistant message, and the harness stores the server copy in
   GCS (`conversations/bot-<id>.json`).
4. The mobile defaults are Assistant (`star.fill`), Scout (`magnifyingglass`),
   and Builder (`hammer.fill`). A held press on a chat renames the local
   bot/persona.

The hamburger, or a right-edge swipe from the chat, slides the chat away to the
full-screen Bots feed. The feed title is small grey "Bots"; rows have no selection
highlight and show their symbol, last message, and time. The top bar contains only
the hamburger and the selected bot's symbol; tapping that symbol renames the bot.
The desktop bot's palette is used throughout: `#121212` canvas, `#2C2C2E`
assistant bubbles, `#1C1C1C` pills, and `#181818` composer. Message bubbles have
iMessage-style bottom tails, no avatars, and no sent timestamps. Long-press opens
the reaction bar plus Reply/Copy; Reply stores a quoted preview on the next
message. The composer's + imports photos/files, whose extracted text (including
image OCR/labels) is included in the harness prompt.

The three chat domains are deliberately separate:

- **Bot chats**: `psi-chat`, conversation IDs `bot-<uuid>`, local bot threads.
- **Normal Psi chat**: the Psi agent route, separate history from Bot.
- **Coding chats**: Psi Code mirror (`psi-code-cloud`); the harness never receives
  them.

No model API key is stored in the Bot app. Only the scoped harness bearer token is
baked into the build; it is not in git.

## Psi app

`psi` has two tabs.

### Chat

The Chat tab uses the Psi agent route and is the normal Psi personal-assistant
conversation. It is kept separate from the Bot harness's per-bot conversations.
The UI is the Psi Code dark surface, not a separate web wrapper.

### Code

The Code tab reads `psi-code-cloud`:

1. The Psi Code macOS app mirrors local UI sessions to `POST /api/sync` with a
   separate sync token in `~/.psi/cloud/config.json`.
2. Alongside each session snapshot, the Mac sends `running` and
   `activeSubagents`, derived from live `sessionActivity` and the working message
   state. Presence is part of the sync payload, so running status changes without
   a new chat message still reach the cloud.
3. The cloud service persists the metadata and snapshot in one Firestore document.
   `GET /cloud/api/sessions` returns summaries including `running` and
   `activeSubagents`; `GET /cloud/api/sessions/:id` returns the full snapshot.
4. The iOS Code tab refreshes the list every 10 seconds and keeps the last list in
   memory when offline. The session detail view refreshes every 4 seconds while the
   session is running. Both are read-only. Session titles can be renamed locally
   on the phone; the Mac and cloud titles are unchanged.

The Mac must be running Psi Code for live presence and new history. This is an
intentional boundary: the cloud never receives a way to invoke the local engine.

## Auth and secrets

- The Psi app stores `PilotConfig` (Psi Cloud) and `PsiCodeCloudConfig` (Psi Code
  Cloud) in the Keychain. Settings can paste JSON or accept individual fields.
- The Bot app's scoped `psi-chat` bearer token and URL are injected into its build
  via ignored `Resources/chat-backend.json`. It never needs user input.
- Cloudflare Access service tokens are sent as
  `CF-Access-Client-Id` / `CF-Access-Client-Secret` only over HTTPS.
- Psi Code Cloud verifies the Access JWT on `/cloud/api/*`; `/api/sync` requires the
  separate sync bearer; `/health` is the only public data-free endpoint.
- The model key and the sync token remain on the server/Mac. Neither is bundled in
  an iOS app, committed, or logged. The only credential in the Bot app is the
  single-owner harness token, and it is not in git.
- The existing Access service token is allowed to reach the Psi Code host. The
  `PilotConfig` and `PsiCodeCloudConfig` are separate because they are separate
  Access apps.

## Tenancy and limits

- Single owner, household scale. No multi-tenant identity layer is implied.
- Psi Code snapshots are capped at 900 KB to stay below Firestore's document limit.
- Psi Code Cloud has a maximum of one instance; write concurrency is intentionally
  conservative. The Mac is the source of truth.
- Psi Cloud wakes an idle VM only when there is work; the watchdog re-suspends it.
- iOS background execution is not used for streaming. The app refreshes while in the
  foreground; APNs notifications would be the next step for background alerts.

## Deployment

Existing project: `your-gcp-project`, region `us-west1`. No always-on infrastructure was
introduced; `psi-chat` is a new scale-to-zero service.

```bash
gcloud run deploy psi-chat \
  --project=your-gcp-project --region=us-west1 \
  --source=services/psi-chat \
  --allow-unauthenticated --min-instances=0 --max-instances=1 \
  --memory=512Mi --cpu=1 \
  --service-account=psi-chat@your-gcp-project.iam.gserviceaccount.com \
  --set-env-vars=CHAT_DATA_BUCKET=your-gcp-project-psi-chat,PSI_MODEL=deepseek-flash \
  --set-secrets=PSI_CHAT_TOKEN=psi-chat-token:latest,DEEPSEEK_API_KEY=psi-deepseek-api-key:latest
```

```bash
gcloud run deploy psi-code-cloud \
  --project=your-gcp-project --region=us-west1 \
  --source=services/psi-code-cloud \
  --allow-unauthenticated --min-instances=0 --max-instances=1 \
  --memory=256Mi --cpu=1 \
  --service-account=psi-code-cloud@your-gcp-project.iam.gserviceaccount.com \
  --set-env-vars=GOOGLE_CLOUD_PROJECT=your-gcp-project \
  --set-secrets=PSI_CODE_SYNC_TOKEN=psi-code-sync-token:latest
```

The Worker route is `code.example.com/cloud*` to the Cloud Run service. Do not
put the sync token, Access secret, or a model key in the repository.
