#!/bin/bash
set -euo pipefail
TOKEN_FILE="${PSI_CODE_TUNNEL_TOKEN_FILE:-$HOME/.psi/remote/cloudflared-token}"
if [ ! -r "$TOKEN_FILE" ]; then
  echo "missing Cloudflare tunnel token file: $TOKEN_FILE" >&2
  exit 1
fi
TUNNEL_TOKEN="$(cat "$TOKEN_FILE")"
export TUNNEL_TOKEN
exec /opt/homebrew/bin/cloudflared --no-autoupdate tunnel run
