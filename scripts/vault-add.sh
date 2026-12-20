#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export CLOUDSDK_CONFIG="${CLOUDSDK_CONFIG:-$ROOT/.gcp}"
PROJECT="${PSI_PROJECT:-your-gcp-project}"

RAW="${1:-}"
if [ -z "$RAW" ]; then
  read -rp "name (e.g. github, brightspace): " RAW
fi
SLUG=$(printf '%s' "${RAW#psi-}" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9_-' '-')
NAME="psi-${SLUG}"

read -rp "service/app name (e.g. Brightspace): " SERVICE
read -rp "url (blank if none): " URL
read -rp "username (blank if none): " USERNAME
read -rp "email (blank if none): " EMAIL
read -rsp "password (blank if none): " PASSWORD; echo
read -rp "totp seed (blank if none): " TOTP
read -rp "notes (blank if none): " NOTES

if [ -z "$USERNAME" ] && [ -z "$EMAIL" ]; then
  echo "note: saving with no username/email (password-only entry)"
fi

JSON=$(jq -nc \
  --arg s "$SERVICE" --arg u "$USERNAME" --arg e "$EMAIL" --arg p "$PASSWORD" \
  --arg t "$TOTP" --arg url "$URL" --arg n "$NOTES" \
  '{service:$s,username:$u,email:$e,password:$p,totp:$t,url:$url,notes:$n}')

if gcloud secrets describe "$NAME" --project="$PROJECT" >/dev/null 2>&1; then
  printf '%s' "$JSON" | gcloud secrets versions add "$NAME" --project="$PROJECT" --data-file=- >/dev/null
else
  printf '%s' "$JSON" | gcloud secrets create "$NAME" --project="$PROJECT" \
    --replication-policy=automatic --labels=app=psi --data-file=- >/dev/null
fi
echo "saved $NAME"
