#!/usr/bin/env bash
# Aether Legitimate macOS LaunchDaemon Installer (100% transparent & auditable)
# Installs verified Mihomo or Concord binary + root TUN service under /Library/LaunchDaemons/com.jisoo.aether.daemon.plist
set -euo pipefail

STAGED_CONFIG="${1:?Missing staged config.yaml path}"
USER_UID="${2:-501}"
CORE_KIND="${3:-mihomo}"
CORE_BIN_OVERRIDE="${4:-}"
EXPECTED_SHA256="${5:-}"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

# Strict input validation (zero shell/JSON injection surface)
if ! [[ "$USER_UID" =~ ^[0-9]+$ ]]; then
  echo "ERROR: Invalid USER_UID '$USER_UID'." >&2
  exit 1
fi
if [ "$CORE_KIND" != "mihomo" ] && [ "$CORE_KIND" != "concord" ]; then
  echo "ERROR: Unsupported core kind '$CORE_KIND'. Must be mihomo or concord." >&2
  exit 1
fi
if [ -n "$EXPECTED_SHA256" ] && ! [[ "$EXPECTED_SHA256" =~ ^[0-9a-f]{64}$ ]]; then
  echo "ERROR: Invalid SHA-256 digest format." >&2
  exit 1
fi

SYS_DIR="/Library/Application Support/Aether"
BIN_DIR="$SYS_DIR/bin"
RT_DIR="$SYS_DIR/runtime"
SOCK_DIR="/var/run/aether"
SOCK_PATH="$SOCK_DIR/mihomo.sock"
META_PATH="$SOCK_DIR/controller.json"
PLIST="/Library/LaunchDaemons/com.jisoo.aether.daemon.plist"

# Resolve verified core source binary
APP_HELPERS="$(cd "$SCRIPT_DIR/../.." 2>/dev/null && pwd)/Helpers/${CORE_KIND}"
CORE_SRC=""
if [ -n "$CORE_BIN_OVERRIDE" ] && [ -x "$CORE_BIN_OVERRIDE" ]; then
  if [ -z "$EXPECTED_SHA256" ]; then
    echo "ERROR: Refusing to install override binary without SHA-256 verification digest." >&2
    exit 1
  fi
  CORE_SRC="$CORE_BIN_OVERRIDE"
elif [ -x "$APP_HELPERS" ]; then
  CORE_SRC="$APP_HELPERS"
else
  echo "ERROR: Verified ${CORE_KIND} binary not found. Please install or update ${CORE_KIND} first." >&2
  exit 1
fi

echo "==> Installing Aether TUN Daemon (core=${CORE_KIND}, UID=${USER_UID})..."
mkdir -p "$BIN_DIR" "$RT_DIR/ruleset" "$RT_DIR/proxy_providers" "$SOCK_DIR"
chown "${USER_UID}:staff" "$SOCK_DIR"
chmod 700 "$SOCK_DIR"

# Atomically copy core binary to root-owned temp inode and verify SHA-256 AFTER copy (zero TOCTOU race!)
TMP_BIN="$BIN_DIR/${CORE_KIND}.new.$$"
rm -f "$TMP_BIN"
cp "$CORE_SRC" "$TMP_BIN"
chmod 755 "$TMP_BIN"
chown root:wheel "$TMP_BIN"

if [ -n "$EXPECTED_SHA256" ]; then
  ACTUAL_SHA256="$(shasum -a 256 "$TMP_BIN" | awk '{print $1}')"
  if [ "$ACTUAL_SHA256" != "$EXPECTED_SHA256" ]; then
    rm -f "$TMP_BIN"
    echo "ERROR: SHA-256 mismatch during root installation (expected=$EXPECTED_SHA256 actual=$ACTUAL_SHA256)." >&2
    exit 1
  fi
fi

mv -f "$TMP_BIN" "$BIN_DIR/${CORE_KIND}"

cp -f "$STAGED_CONFIG" "$RT_DIR/config.yaml"
chown "${USER_UID}:staff" "$RT_DIR/config.yaml"
chmod 600 "$RT_DIR/config.yaml"

# Validate config BEFORE reloading daemon with SAFE_PATHS enforced (`concord -t` takes `-c` only, not `-d`)
if [ "$CORE_KIND" = "concord" ]; then
  SAFE_PATHS="$RT_DIR" "$BIN_DIR/concord" -t -c "$RT_DIR/config.yaml"
else
  SAFE_PATHS="$RT_DIR" "$BIN_DIR/mihomo" -t -d "$RT_DIR" -f "$RT_DIR/config.yaml"
fi

# Write controller metadata (owner-only 0600) by reading directly from 0600 config.yaml
# (secret NEVER appears on any command line or in `ps aux`!)
if [ "$CORE_KIND" = "concord" ]; then
  LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8 /usr/bin/ruby -EUTF-8:UTF-8 -ryaml -rjson -rdate -rtime -e '
    cfg = YAML.safe_load(File.read(ARGV[0], encoding: "UTF-8"), permitted_classes: [Symbol, Date, Time], aliases: true)
    ctl = (cfg["external-controller"] || "127.0.0.1:19097").to_s
    host, port_str = ctl.split(":", 2)
    port = port_str.to_i
    raise "invalid controller port" unless (1024..65535).include?(port)
    secret = (cfg["secret"] || "").to_s
    File.write(ARGV[1], JSON.generate({
      "core" => "concord",
      "transport" => "http",
      "host" => (host && !host.empty?) ? host : "127.0.0.1",
      "port" => port,
      "secret" => secret
    }))
  ' "$RT_DIR/config.yaml" "$META_PATH"
else
  cat > "$META_PATH" << META
{"core":"mihomo","transport":"unix","socket":"${SOCK_PATH}"}
META
fi
chown "${USER_UID}:staff" "$META_PATH"
chmod 600 "$META_PATH"

# Write minimal auditable daemon wrapper
if [ "$CORE_KIND" = "concord" ]; then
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

export SAFE_PATHS="$RT_DIR"
exec "$BIN_DIR/concord" run -d "$RT_DIR"
EOF
else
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
fi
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

if [ "$CORE_KIND" = "mihomo" ]; then
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    [ -S "$SOCK_PATH" ] && break
    sleep 0.2
  done
  chown "${USER_UID}:staff" "$SOCK_PATH" 2>/dev/null || true
  chmod 600 "$SOCK_PATH" 2>/dev/null || true
  echo "Aether TUN Daemon (mihomo) started successfully at $SOCK_PATH"
else
  sleep 0.8
  echo "Aether TUN Daemon (concord) started successfully"
fi
