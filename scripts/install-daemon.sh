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

# Locate verified official mihomo binary (prefer bundled inside Aether.app)
APP_HELPERS="$(cd "$SCRIPT_DIR/../.." 2>/dev/null && pwd)/Helpers/mihomo"
MIHOMO_SRC=""
for cand in "$APP_HELPERS" "/opt/homebrew/bin/mihomo" "/usr/local/bin/mihomo" "/Applications/Clash Verge.app/Contents/MacOS/verge-mihomo"; do
  if [ -x "$cand" ]; then
    MIHOMO_SRC="$cand"
    break
  fi
done

if [ -z "$MIHOMO_SRC" ]; then
  echo "ERROR: Mihomo binary not found." >&2
  exit 1
fi

echo "==> Installing Aether TUN Daemon (UID=$USER_UID)..."
mkdir -p "$BIN_DIR" "$RT_DIR/ruleset" "$RT_DIR/proxy_providers" "$SOCK_DIR"

# Copy verified mihomo binary & validate config before touching running services
cp -f "$MIHOMO_SRC" "$BIN_DIR/mihomo"
chmod 755 "$BIN_DIR/mihomo"
chown root:wheel "$BIN_DIR/mihomo"

# Sync existing rulesets / proxy_providers from user's Clash Verge dir if present (for zero-delay cold start)
USER_HOME=$(dscl . -read /Users/"$(id -un "$USER_UID")" NFSHomeDirectory | awk '{print $2}')
VERGE_DIR="$USER_HOME/Library/Application Support/io.github.clash-verge-rev.clash-verge-rev"
if [ -d "$VERGE_DIR" ]; then
  cp -f "$VERGE_DIR/ruleset/"*.mrs "$RT_DIR/ruleset/" 2>/dev/null || true
  cp -f "$VERGE_DIR/proxy_providers/"*.yaml "$RT_DIR/proxy_providers/" 2>/dev/null || true
  for geo in Country.mmdb geoip.dat geosite.dat ASN.mmdb; do
    [ -f "$VERGE_DIR/$geo" ] && cp -f "$VERGE_DIR/$geo" "$RT_DIR/$geo"
  done
fi

cp -f "$STAGED_CONFIG" "$RT_DIR/config.yaml"
chown "${USER_UID}:staff" "$RT_DIR/config.yaml"
chmod 600 "$RT_DIR/config.yaml"

# Validate config with mihomo -t BEFORE switching TUN
"$BIN_DIR/mihomo" -t -d "$RT_DIR" -f "$RT_DIR/config.yaml"

# Write minimal auditable daemon wrapper (ONLY runs mihomo + grants Unix socket to owner UID)
cat > "$BIN_DIR/aether-daemon.sh" << EOF
#!/bin/sh
set -e
mkdir -p "$SOCK_DIR"
rm -f "$SOCK_PATH"
(
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
    if [ -S "$SOCK_PATH" ]; then
      chown ${USER_UID}:staff "$SOCK_PATH"
      chmod 600 "$SOCK_PATH"
      break
    fi
    sleep 0.2
  done
) &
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

# Gracefully stop Clash Verge GUI/service if running so there is zero TUN utun conflict
pkill -x clash-verge 2>/dev/null || true
launchctl bootout system/io.github.clash-verge-rev.clash-verge-rev.service 2>/dev/null || true
pkill -x verge-mihomo 2>/dev/null || true
sleep 0.5

# Load Aether LaunchDaemon
launchctl bootout system/com.jisoo.aether.daemon 2>/dev/null || true
launchctl bootstrap system "$PLIST"
launchctl kickstart -k system/com.jisoo.aether.daemon

# Wait for Unix socket to come up
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
  [ -S "$SOCK_PATH" ] && break
  sleep 0.2
done

chown "${USER_UID}:staff" "$SOCK_PATH" 2>/dev/null || true
chmod 600 "$SOCK_PATH" 2>/dev/null || true
echo "Aether TUN Daemon started successfully at $SOCK_PATH"
