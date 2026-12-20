#!/bin/bash
# Bootstrap the Psi persistent desktop on Ubuntu 24.04 (GCP).
# Idempotent: safe to re-run. Everything user-facing is headed.
set -euo pipefail
exec > >(tee -a /var/log/psi-bootstrap.log) 2>&1
echo "[psi] bootstrap $(date -Is)"

export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_MODE=a

DATA=/var/lib/psi
DESKTOP_USER=psi

# ---------- base ----------
apt-get update -qq
apt-get install -y -qq \
  xfce4 xfce4-terminal thunar xfce4-settings dbus-x11 \
  xvfb x11vnc novnc websockify \
  xdotool wmctrl scrot xclip xsel \
  curl ca-certificates gnupg lsb-release unzip jq git tmux \
  fonts-dejavu fonts-liberation fonts-noto-color-emoji \
  dbus dbus-user-session \
  openssl sudo rsync >/dev/null

# ---------- Google Chrome (stable, real package) ----------
if ! command -v google-chrome-stable >/dev/null 2>&1; then
  install -d -m 0755 /etc/apt/keyrings
  curl -fsSL https://dl.google.com/linux/linux_signing_key.pub \
    | gpg --dearmor -o /etc/apt/keyrings/google-chrome.gpg
  echo "deb [arch=amd64 signed-by=/etc/apt/keyrings/google-chrome.gpg] http://dl.google.com/linux/chrome/deb/ stable main" \
    > /etc/apt/sources.list.d/google-chrome.list
  apt-get update -qq
  apt-get install -y -qq google-chrome-stable >/dev/null
fi

# ---------- Docker (for the psi server image) ----------
if ! command -v docker >/dev/null 2>&1; then
  curl -fsSL https://get.docker.com | sh >/dev/null
  systemctl enable --now docker
fi
usermod -aG docker "$DESKTOP_USER" 2>/dev/null || true

# ---------- Tailscale (installed; authentication is done separately) ----------
if ! command -v tailscale >/dev/null 2>&1; then
  curl -fsSL https://tailscale.com/install.sh | sh >/dev/null
fi
systemctl enable tailscaled

# ---------- desktop user + persistent home ----------
if ! id "$DESKTOP_USER" >/dev/null 2>&1; then
  useradd -m -d "$DATA/home" -s /bin/bash "$DESKTOP_USER"
fi
mkdir -p "$DATA/home" "$DATA/chrome-profile" "$DATA/workspace" "$DATA/logs" "$DATA/run"
chown -R "$DESKTOP_USER:$DESKTOP_USER" "$DATA/home" "$DATA/chrome-profile" "$DATA/workspace" "$DATA/logs" "$DATA/run"
chmod 0700 "$DATA/run"
echo "$DESKTOP_USER ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/psi
chmod 0440 /etc/sudoers.d/psi
usermod -aG docker "$DESKTOP_USER" 2>/dev/null || true

# ---------- timezone / locale ----------
timedatectl set-timezone America/Los_Angeles || true
locale-gen en_US.UTF-8 >/dev/null 2>&1 || true

# ---------- Chrome policy: no saved passwords; the vault is the source ----------
install -d -m 0755 /etc/opt/chrome/policies/managed
cat > /etc/opt/chrome/policies/managed/psi.json <<'JSON'
{
  "PasswordManagerEnabled": false
}
JSON

# ---------- VNC password (defense in depth; tailnet is the real gate) ----------
if [ ! -f "$DATA/vnc.pass" ]; then
  VNC_PASS=$(head -c 32 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c 12)
  x11vnc -storepasswd "$VNC_PASS" "$DATA/vnc.pass" >/dev/null 2>&1
  echo "$VNC_PASS" > "$DATA/vnc-pass.txt"
  chown "$DESKTOP_USER:$DESKTOP_USER" "$DATA/vnc.pass" "$DATA/vnc-pass.txt"
  chmod 0600 "$DATA/vnc.pass" "$DATA/vnc-pass.txt"
fi

# ---------- Xvfb ----------
cat > /etc/systemd/system/psi-xvfb.service <<'UNIT'
[Unit]
Description=Psi virtual display (:99)
After=network.target
[Service]
User=psi
ExecStart=/usr/bin/Xvfb :99 -screen 0 1920x1080x24 -ac +extension GLX +render -noreset -nolisten tcp
Restart=always
RestartSec=2
[Install]
WantedBy=multi-user.target
UNIT

# ---------- XFCE session ----------
cat > /etc/systemd/system/psi-desktop.service <<'UNIT'
[Unit]
Description=Psi XFCE desktop session
After=psi-xvfb.service
Requires=psi-xvfb.service
[Service]
User=psi
Environment=DISPLAY=:99
Environment=XDG_RUNTIME_DIR=/var/lib/psi/run
Environment=XDG_SESSION_TYPE=x11
ExecStart=/usr/bin/dbus-run-session -- /usr/bin/xfce4-session
Restart=always
RestartSec=3
[Install]
WantedBy=multi-user.target
UNIT

# ---------- x11vnc ----------
cat > /etc/systemd/system/psi-vnc.service <<'UNIT'
[Unit]
Description=Psi x11vnc
After=psi-xvfb.service
Requires=psi-xvfb.service
[Service]
User=psi
ExecStart=/usr/bin/x11vnc -display :99 -forever -shared -rfbauth /var/lib/psi/vnc.pass -rfbport 5900 -localhost -noxdamage -repeat -quiet
Restart=always
RestartSec=2
[Install]
WantedBy=multi-user.target
UNIT

# ---------- noVNC (localhost only; reachable via Tailscale/SSH) ----------
cat > /etc/systemd/system/psi-novnc.service <<'UNIT'
[Unit]
Description=Psi noVNC websocket bridge
After=psi-vnc.service
Requires=psi-vnc.service
[Service]
User=psi
ExecStart=/usr/bin/websockify --web=/usr/share/novnc 127.0.0.1:6080 127.0.0.1:5900
Restart=always
RestartSec=2
[Install]
WantedBy=multi-user.target
UNIT

# ---------- headed Chrome on the persistent profile ----------
cat > /etc/systemd/system/psi-chrome.service <<'UNIT'
[Unit]
Description=Psi headed Chrome
After=psi-desktop.service
Requires=psi-desktop.service
[Service]
User=psi
Environment=DISPLAY=:99
ExecStart=/usr/bin/google-chrome-stable \
  --remote-debugging-port=9222 \
  --remote-debugging-address=127.0.0.1 \
  --user-data-dir=/var/lib/psi/chrome-profile \
  --window-size=1440,900 \
  --window-position=0,0 \
  --start-maximized \
  --no-first-run \
  --no-default-browser-check \
  --noerrdialogs \
  --disable-features=Translate,MediaRouter,OptimizationHints \
  --password-store=basic \
  --restore-last-session \
  --disable-gpu
Restart=always
RestartSec=3
[Install]
WantedBy=multi-user.target
UNIT

# ---------- XFCE defaults for the psi user ----------
install -d -o psi -g psi "$DATA/home/.config/xfce4/xfconf/xfce-perchannel-xml"
cat > "$DATA/home/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-session.xml" <<'XML'
<?xml version="1.0" encoding="UTF-8"?>
<channel name="xfce4-session" version="1.0">
  <property name="general" type="empty">
    <property name="SaveOnExit" type="bool" value="true"/>
  </property>
</channel>
XML
chown -R psi:psi "$DATA/home/.config"

systemctl daemon-reload
systemctl enable --now psi-xvfb.service psi-desktop.service psi-vnc.service psi-novnc.service psi-chrome.service

sleep 6
systemctl is-active psi-xvfb psi-desktop psi-vnc psi-novnc psi-chrome || true
echo "[psi] bootstrap complete"
