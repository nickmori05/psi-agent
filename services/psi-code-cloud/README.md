# Psi Code Cloud

Session history for Psi Code, hosted on Google Cloud (Cloud Run + Firestore) and protected by Cloudflare Access. It is a **read-only phone/history mirror**. The coding engine still runs locally on the Mac; this service never receives the model API key or a way to invoke the engine.

## Architecture

- **Cloud Run** `psi-code-cloud` (us-west1) serves the API and phone UI. It scales to zero and has max instances 1.
- **Firestore** stores one session document per chat (metadata plus a JSON snapshot).
- **Cloudflare Worker** `psi-code-cloud-proxy` routes `code.example.com/cloud*` to Cloud Run. The existing `Psi Code Remote` Access application covers the host, so the phone UI and API require the owner's Access login (or an allowed Access service token).
- **Desktop sync** uses a separate high-entropy bearer token from `~/.psi/cloud/config.json` (mode 600). The token is also stored in Secret Manager as `psi-code-sync-token`. The cloud service has no other write credential.
- The Mac's model/API key stays in the Mac engine. The cloud service environment does not contain `PSI_API_KEY` or any DeepSeek key and has no engine endpoint.

## Auth boundaries

- `POST /api/sync` requires `Authorization: Bearer <sync token>`. CORS is restricted to the app origins (`tauri://localhost`, `http://tauri.localhost`, and localhost dev origins). Without the token it returns 401.
- `/cloud/api/*` and the phone UI assets require a valid `Cf-Access-Jwt-Assertion` issued by the existing Access application (audience `922b5c...`). Direct requests to the raw Cloud Run URL without that header return 403.
- `code.example.com/cloud` without Access returns the Access login redirect.
- The public `/health` endpoint is the only unauthenticated data-free endpoint.
- Do not put the sync token, Access client secret, or any model key in the repository. Do not log payload contents.

## Deploy

```bash
gcloud run deploy psi-code-cloud \
  --source services/psi-code-cloud \
  --region us-west1 \
  --allow-unauthenticated \
  --min-instances 0 --max-instances 1 \
  --memory 256Mi --cpu 1 \
  --service-account psi-code-cloud@your-gcp-project.iam.gserviceaccount.com \
  --set-env-vars GOOGLE_CLOUD_PROJECT=your-gcp-project \
  --set-secrets PSI_CODE_SYNC_TOKEN=psi-code-sync-token:latest

cd services/psi-code-cloud/worker
CLOUDFLARE_API_TOKEN=... CLOUDFLARE_ACCOUNT_ID=... npx wrangler deploy
```

Create/grant the service account roles `roles/datastore.user` and `roles/serviceusage.serviceUsageConsumer`, and grant it secret accessor on `psi-code-sync-token`.

## Desktop config

The desktop Tauri command reads `~/.psi/cloud/config.json`:

```json
{ "url": "https://psi-code-cloud-PROJECT_NUMBER.us-west1.run.app", "token": "..." }
```

Keep it mode 600. The token is not baked into the app bundle.

## Data and limits

- Phone access is read-only. The Mac must be running Psi Code to upload new chat activity and live running presence.
- The phone UI reads summaries and full messages from Firestore. Tool payloads are trimmed to labels/status before upload; the raw tool output stays on the Mac.
- Sessions are stored as a single Firestore document. The backend rejects a session snapshot over 900 KB to stay under Firestore's 1 MiB document limit.
- The sync API is mirrored locally first; the cloud copy is an extra history mirror, not the source of truth for the desktop.
