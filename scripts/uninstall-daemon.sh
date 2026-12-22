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
echo "Aether TUN Daemon uninstalled cleanly."
