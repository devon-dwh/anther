#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

APP_NAME="Aether"
APP_VERSION="$(tr -d '[:space:]' < "${ROOT_DIR}/VERSION")"
DIST_DIR="${ROOT_DIR}/dist"
APP_DIR="${AETHER_APP_BUNDLE_OVERRIDE:-${DIST_DIR}/${APP_NAME}.app}"

echo "==> 1. Building ${APP_NAME} v${APP_VERSION} (Release, arm64)..."
swift build -c release

BIN_PATH="$(swift build -c release --show-bin-path)/${APP_NAME}"
if [[ ! -f "${BIN_PATH}" ]]; then
  echo "Error: release binary not found at ${BIN_PATH}" >&2
  exit 1
fi

echo "==> 2. Generating AppIcon.icns..."
mkdir -p "${DIST_DIR}"
ICONSET="${ROOT_DIR}/.build/AppIcon.iconset"
rm -rf "${ICONSET}"
swift "${ROOT_DIR}/scripts/generate-icon.swift" "${ICONSET}"
iconutil -c icns "${ICONSET}" -o "${ROOT_DIR}/Resources/AppIcon.icns"
rm -rf "${ICONSET}"

echo "==> 3. Packaging ${APP_DIR}..."
rm -rf "${APP_DIR}"
mkdir -p "${APP_DIR}/Contents/MacOS" "${APP_DIR}/Contents/Resources/scripts" "${APP_DIR}/Contents/Helpers"

cp "${BIN_PATH}" "${APP_DIR}/Contents/MacOS/${APP_NAME}"
chmod +x "${APP_DIR}/Contents/MacOS/${APP_NAME}"
cp "${ROOT_DIR}/Resources/AppIcon.icns" "${APP_DIR}/Contents/Resources/AppIcon.icns"
cp "${ROOT_DIR}/scripts/install-daemon.sh" "${APP_DIR}/Contents/Resources/scripts/install-daemon.sh"
cp "${ROOT_DIR}/scripts/uninstall-daemon.sh" "${APP_DIR}/Contents/Resources/scripts/uninstall-daemon.sh"
chmod +x "${APP_DIR}/Contents/Resources/scripts/"*.sh

# Bundle official Mihomo core binary inside Aether.app/Contents/Helpers/mihomo
MIHOMO_SRC=""
for cand in \
  "/opt/homebrew/bin/mihomo" \
  "/usr/local/bin/mihomo" \
  "/Applications/Clash Verge.app/Contents/MacOS/verge-mihomo" \
  "/Library/Application Support/Aether/bin/mihomo" \
  "/Applications/Aether.app/Contents/Helpers/mihomo"; do
  if [[ -x "${cand}" ]]; then
    MIHOMO_SRC="${cand}"
    break
  fi
done
if [[ -n "${MIHOMO_SRC}" ]]; then
  cp "${MIHOMO_SRC}" "${APP_DIR}/Contents/Helpers/mihomo"
  chmod +x "${APP_DIR}/Contents/Helpers/mihomo"
  echo "    Bundled Mihomo SHA-256: $(shasum -a 256 "${APP_DIR}/Contents/Helpers/mihomo" | awk '{print $1}')"
else
  echo "Error: Mihomo binary not found (checked /opt/homebrew/bin/mihomo, /usr/local/bin/mihomo, Clash Verge). Aborting build." >&2
  exit 1
fi

cat > "${APP_DIR}/Contents/Info.plist" << PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleExecutable</key>
    <string>Aether</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.jisoo.aether</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Aether</string>
    <key>CFBundleDisplayName</key>
    <string>Aether</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${APP_VERSION}</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticTermination</key>
    <false/>
    <key>NSSupportsSuddenTermination</key>
    <false/>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLName</key>
            <string>com.jisoo.aether.subscription</string>
            <key>CFBundleURLSchemes</key>
            <array>
                <string>clash</string>
                <string>clashmeta</string>
                <string>aether</string>
            </array>
        </dict>
    </array>
</dict>
</plist>
PLIST

# 优先使用稳定签名证书，确保自动更新后签名/Team ID 校验一致；无证书时回退到 ad-hoc 签名
resolve_signing_identity() {
  if [[ -n "${AETHER_CODESIGN_IDENTITY:-}" ]]; then
    echo "${AETHER_CODESIGN_IDENTITY}"
    return
  fi

  local identities
  identities="$(security find-identity -v -p codesigning 2>/dev/null || true)"

  local hash=""
  hash="$(echo "${identities}" | awk '/"Developer ID Application:/ {print $2; exit}')"
  if [[ -n "${hash}" ]]; then echo "${hash}"; return; fi

  hash="$(echo "${identities}" | awk '/"Apple Development:/ {print $2; exit}')"
  if [[ -n "${hash}" ]]; then echo "${hash}"; return; fi

  hash="$(echo "${identities}" | awk '/"Aether/ {print $2; exit}')"
  if [[ -n "${hash}" ]]; then echo "${hash}"; return; fi

  echo "-"
}

SIGN_IDENTITY="$(resolve_signing_identity)"
if [[ "${SIGN_IDENTITY}" == "-" ]]; then
  echo "==> 4. Ad-hoc signing ${APP_DIR}..."
  codesign --force --deep --sign - "${APP_DIR}"
else
  echo "==> 4. Signing ${APP_DIR} with certificate (${SIGN_IDENTITY})..."
  if ! codesign --force --deep --sign "${SIGN_IDENTITY}" "${APP_DIR}"; then
    codesign --force --deep --sign - "${APP_DIR}"
  fi
fi

touch "${APP_DIR}"
echo "==> Done! App bundle ready at: ${APP_DIR}"
ls -lh "${APP_DIR}/Contents/MacOS/${APP_NAME}"
