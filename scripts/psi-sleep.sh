#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TOKEN=$(cat "$ROOT/.gcp/control-token.txt")
URL=$(cut -d= -f2 "$ROOT/.gcp/control-url.txt")
curl -s -X POST -H "Authorization: Bearer $TOKEN" -H 'Content-Length: 0' "$URL/sleep"
echo
