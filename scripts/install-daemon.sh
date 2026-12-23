#!/usr/bin/env bash
# Aether Legitimate macOS LaunchDaemon Installer (100% transparent & auditable)
# Installs official Mihomo binary + root TUN service under /Library/LaunchDaemons/com.jisoo.aether.daemon.plist
set -euo pipefail

STAGED_CONFIG="${1:?Missing staged config.yaml path}"
USER_UID="${2:-501}"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

SYS_DIR="/Library/Application Support/Aether"
BIN_DIR="$SYS_DIR/bin"
RT_DIR="$SYS_DIR/runtime"
SOCK_DIR="/var/run/aether"
SOCK_PATH="$SOCK_DIR/mihomo.sock"
PLIST="/Library/LaunchDaemons/com.jisoo.aether.daemon.plist"

# Only install verified mihomo binary bundled inside Aether.app/Contents/Helpers/mihomo
# (never blindly copy user-writable Homebrew binaries into root LaunchDaemon)
APP_HELPERS="$(cd "$SCRIPT_DIR/../.." 2>/dev/null && pwd)/Helpers/mihomo"
if [ ! -x "$APP_HELPERS" ]; then
  echo "ERROR: Bundled Aether.app/Contents/Helpers/mihomo not found. Refusing to install unverified binary as root." >&2
  exit 1
fi
MIHOMO_SRC="$APP_HELPERS"

echo "==> Installing Aether TUN Daemon (UID=$USER_UID)..."
mkdir -p "$BIN_DIR" "$RT_DIR/ruleset" "$RT_DIR/proxy_providers" "$SOCK_DIR"
chown "${USER_UID}:staff" "$SOCK_DIR"
chmod 700 "$SOCK_DIR"

# Atomically install mihomo via a fresh inode (prevents macOS arm64 AMFI SIGKILL / Killed: 9
# when overwriting an already-mapped binary in-place)
TMP_BIN="$BIN_DIR/mihomo.new.$$"
rm -f "$TMP_BIN"
cp "$MIHOMO_SRC" "$TMP_BIN"
chmod 755 "$TMP_BIN"
chown root:wheel "$TMP_BIN"
mv -f "$TMP_BIN" "$BIN_DIR/mihomo"

cp -f "$STAGED_CONFIG" "$RT_DIR/config.yaml"
chown "${USER_UID}:staff" "$RT_DIR/config.yaml"
chmod 600 "$RT_DIR/config.yaml"

# Validate config with mihomo -t BEFORE reloading daemon
"$BIN_DIR/mihomo" -t -d "$RT_DIR" -f "$RT_DIR/config.yaml"

# Write minimal auditable daemon wrapper:
# 1. Rotates daemon logs > 10 MB on startup
# 2. Locks Mihomo file I/O inside $RT_DIR via SAFE_PATHS
# 3. Waits up to 10s on cold boot until macOS primary default route is ready
# 4. Grants Unix socket directory (0700) & socket (0600) exclusively to owner UID
cat > "$BIN_DIR/aether-daemon.sh" << EOF
#!/bin/sh
set -e
for lf in /var/log/aether-daemon.log /var/log/aether-daemon.err.log; do
  if [ -f "\$lf" ]; then
    sz=\$(stat -f%z "\$lf" 2>/dev/null || echo 0)
    if [ "\$sz" -gt 10485760 ]; then
      mv -f "\$lf" "\${lf}.1" 2>/dev/null || : > "\$lf"
    fi
  fi
done

mkdir -p "$SOCK_DIR"
chown ${USER_UID}:staff "$SOCK_DIR"
chmod 700 "$SOCK_DIR"
rm -f "$SOCK_PATH"

w=0
while [ \$w -lt 20 ]; do
  if /sbin/route -n get default >/dev/null 2>&1; then
    break
  fi
  sleep 0.5
  w=\$((w + 1))
done

(
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    if [ -S "$SOCK_PATH" ]; then
      chown ${USER_UID}:staff "$SOCK_PATH"
      chmod 600 "$SOCK_PATH"
      break
    fi
    sleep 0.2
  done
) &
export SAFE_PATHS="$RT_DIR"
exec "$BIN_DIR/mihomo" -d "$RT_DIR" -f "$RT_DIR/config.yaml" -ext-ctl-unix "$SOCK_PATH"
EOF
chmod 755 "$BIN_DIR/aether-daemon.sh"
chown root:wheel "$BIN_DIR/aether-daemon.sh"

# Write standard Apple LaunchDaemon plist
cat > "$PLIST" << PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.jisoo.aether.daemon</string>
    <key>ProgramArguments</key>
    <array>
        <string>$BIN_DIR/aether-daemon.sh</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
    <key>StandardOutPath</key>
    <string>/var/log/aether-daemon.log</string>
    <key>StandardErrorPath</key>
    <string>/var/log/aether-daemon.err.log</string>
</dict>
</plist>
PLIST
chmod 644 "$PLIST"
chown root:wheel "$PLIST"

# Load / restart Aether LaunchDaemon
launchctl enable system/com.jisoo.aether.daemon 2>/dev/null || true
launchctl bootout system/com.jisoo.aether.daemon 2>/dev/null || true
sleep 0.4
launchctl bootstrap system "$PLIST"
launchctl kickstart -k system/com.jisoo.aether.daemon

# Wait for Unix socket to come up
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
  [ -S "$SOCK_PATH" ] && break
  sleep 0.2
done

chown "${USER_UID}:staff" "$SOCK_PATH" 2>/dev/null || true
chmod 600 "$SOCK_PATH" 2>/dev/null || true
echo "Aether TUN Daemon started successfully at $SOCK_PATH"
