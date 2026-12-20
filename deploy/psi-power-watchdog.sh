#!/bin/bash
# Suspends the box when it is idle for PSI_IDLE_SUSPEND_SECS after the last
# task activity. There is no keep-awake override and no wake timer.
set -uo pipefail
DATA=/var/lib/psi
IDLE_SECS="${PSI_IDLE_SUSPEND_SECS:-300}"

STATE=$(curl -s -m 5 http://127.0.0.1:8787/api/state || true)
[ -z "$STATE" ] && { echo "no server state; refusing to suspend"; exit 0; }

status=$(echo "$STATE" | jq -r '.status // "idle"')
last=$(echo "$STATE" | jq -r '.last_activity_unix // 0')
[ "$status" = "running" ] || [ "$status" = "waiting" ] && exit 0

# OAuth consent can take a few minutes; the begin endpoint holds a short lease.
if [ -f "$DATA/oauth_until" ]; then
  oauth_until=$(cat "$DATA/oauth_until" 2>/dev/null || echo 0)
  [ "$now" -lt "$oauth_until" ] && exit 0
fi

now=$(date +%s)

# A timer gap means the VM was suspended; grant a short grace period so a
# waking task has time to reach the server before we park it again.
LAST_RUN="$DATA/watchdog_last"
prev=$(cat "$LAST_RUN" 2>/dev/null || echo 0)
echo "$now" > "$LAST_RUN"
if [ "$prev" -gt 0 ] && [ $((now - prev)) -gt 60 ]; then
  echo "$now" > "$DATA/resumed_at"
fi
if [ -f "$DATA/resumed_at" ]; then
  resumed=$(cat "$DATA/resumed_at" 2>/dev/null || echo 0)
  [ $((now - resumed)) -lt 120 ] && exit 0
fi

if [ "$last" -eq 0 ]; then idle=999999; else idle=$((now - last)); fi
[ "$idle" -lt "$IDLE_SECS" ] && exit 0

exec 9>/var/lock/psi-suspend.lock
flock -n 9 || exit 0

echo "$(date -Is) suspending: idle=${idle}s"
TOKEN=$(curl -s -H 'Metadata-Flavor: Google' \
  http://metadata.google.internal/computeMetadata/v1/instance/service-accounts/default/token | jq -r .access_token)
PROJECT=$(curl -s -H 'Metadata-Flavor: Google' \
  http://metadata.google.internal/computeMetadata/v1/project/project-id)
ZONE=$(curl -s -H 'Metadata-Flavor: Google' \
  http://metadata.google.internal/computeMetadata/v1/instance/zone | awk -F/ '{print $NF}')
NAME=$(curl -s -H 'Metadata-Flavor: Google' \
  http://metadata.google.internal/computeMetadata/v1/instance/name)

curl -s --max-time 8 -X POST -H "Authorization: Bearer $TOKEN" -H 'Content-Length: 0' \
  "https://compute.googleapis.com/compute/v1/projects/$PROJECT/zones/$ZONE/instances/$NAME/suspend" \
  | head -c 400
