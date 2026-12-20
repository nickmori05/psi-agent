#!/bin/bash
# First-boot bootstrap for the Psi box. Idempotent; safe to re-run.
set -euo pipefail
exec > >(tee -a /var/log/psi-startup.log) 2>&1
echo "[psi] startup $(date -Is)"

DEV=/dev/disk/by-id/google-psi-data
if [ -b "$DEV" ]; then
  mkdir -p /var/lib/psi
  if ! blkid "$DEV" >/dev/null 2>&1; then
    echo "[psi] formatting data disk"
    mkfs.ext4 -F -m0 "$DEV"
  fi
  if ! grep -q " /var/lib/psi " /etc/fstab; then
    echo "$DEV /var/lib/psi ext4 defaults,nofail 0 2" >> /etc/fstab
  fi
  mount -a
  chmod 0755 /var/lib/psi
  echo "[psi] data disk mounted at /var/lib/psi"
else
  echo "[psi] WARNING: data disk not attached"
fi

# Placeholder: the desktop + runtime bootstrap is applied over SSH during setup.
echo "[psi] startup complete"
