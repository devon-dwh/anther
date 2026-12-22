#!/usr/bin/env bash
# Cleanly uninstalls Aether LaunchDaemon with zero leftovers.
set -euo pipefail

PLIST="/Library/LaunchDaemons/com.jisoo.aether.daemon.plist"
SYS_DIR="/Library/Application Support/Aether"
SOCK_DIR="/var/run/aether"

launchctl bootout system/com.jisoo.aether.daemon 2>/dev/null || true
rm -f "$PLIST"
rm -rf "$SOCK_DIR" "$SYS_DIR"
rm -f /var/log/aether-daemon.log /var/log/aether-daemon.err.log
# Re-enable Clash Verge service if it is still installed
if [ -f "/Library/LaunchDaemons/io.github.clash-verge-rev.clash-verge-rev.service.plist" ]; then
  launchctl enable system/io.github.clash-verge-rev.clash-verge-rev.service 2>/dev/null || true
fi
echo "Aether TUN Daemon uninstalled cleanly."
