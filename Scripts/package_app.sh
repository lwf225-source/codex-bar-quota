#!/usr/bin/env bash

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "${ROOT}"
# shellcheck source=version.sh
source "${ROOT}/Scripts/version.sh"

MODULE_CACHE="${ROOT}/.build/module-cache"
WIDGET_DERIVED_DATA="${ROOT}/.build/xcode-widget"
WIDGET_MODULE_CACHE="${ROOT}/.build/xcode-module-cache"
WIDGET_BUILD="${WIDGET_DERIVED_DATA}/Build/Products/Release/CodexBarWidget.appex"
APP_STAGE="${ROOT}/.build/package/CodexBar.app"
APP_FINAL="${ROOT}/CodexBar.app"
ENTITLEMENTS_DIR="${ROOT}/.build/entitlements"

APP_BUNDLE_ID="com.steipete.codexbar"
WIDGET_BUNDLE_ID="${APP_BUNDLE_ID}.widget"
APP_TEAM_ID="${APP_TEAM_ID:-Y5PE65HELJ}"
APP_GROUP_ID="${APP_TEAM_ID}.com.steipete.codexbar"
SIGNING_IDENTITY="${CODEXBAR_SIGNING_IDENTITY:-CodexBar Local Signing}"

APP_ENTITLEMENTS="${ENTITLEMENTS_DIR}/CodexBar.entitlements"
WIDGET_ENTITLEMENTS="${ENTITLEMENTS_DIR}/CodexBarWidget.entitlements"
WIDGET_BUNDLE="${APP_STAGE}/Contents/PlugIns/CodexBarWidget.appex"
WIDGET_BINARY="${WIDGET_BUNDLE}/Contents/MacOS/CodexBarWidget"

fail() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

mkdir -p "${MODULE_CACHE}"
export CLANG_MODULE_CACHE_PATH="${MODULE_CACHE}"
export SWIFTPM_MODULECACHE_OVERRIDE="${MODULE_CACHE}"

echo "Building CodexBar."
swift build --disable-sandbox -c release --product CodexBar
echo "Building CodexBarWidget with Xcode."
WIDGET_DERIVED_DATA="${WIDGET_DERIVED_DATA}" \
WIDGET_MODULE_CACHE="${WIDGET_MODULE_CACHE}" \
CODEXBAR_WIDGET_BUNDLE_ID="${WIDGET_BUNDLE_ID}" \
CODEXBAR_TEAM_ID="${APP_TEAM_ID}" \
  "${ROOT}/Scripts/build_widget.sh"
BIN_STAGE="$(swift build --disable-sandbox -c release --show-bin-path)"

[[ -x "${BIN_STAGE}/CodexBar" ]] || fail "Missing CodexBar binary"
[[ -x "${WIDGET_BUILD}/Contents/MacOS/CodexBarWidget" ]] || fail "Missing Xcode-built CodexBarWidget binary"
[[ -f "${ROOT}/Icon.icns" ]] || fail "Missing Icon.icns"

rm -rf "${APP_STAGE}"
mkdir -p \
  "${APP_STAGE}/Contents/MacOS" \
  "${APP_STAGE}/Contents/Resources" \
  "${APP_STAGE}/Contents/PlugIns" \
  "${ENTITLEMENTS_DIR}"

cp "${BIN_STAGE}/CodexBar" "${APP_STAGE}/Contents/MacOS/CodexBar"
ditto "${WIDGET_BUILD}" "${WIDGET_BUNDLE}"
cp "${ROOT}/Icon.icns" "${APP_STAGE}/Contents/Resources/Icon.icns"
chmod +x "${APP_STAGE}/Contents/MacOS/CodexBar" "${WIDGET_BINARY}"

cat >"${APP_STAGE}/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>CodexBar</string>
    <key>CFBundleDisplayName</key><string>Codex 额度</string>
    <key>CFBundleIdentifier</key><string>${APP_BUNDLE_ID}</string>
    <key>CFBundleExecutable</key><string>CodexBar</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${APP_VERSION}</string>
    <key>CFBundleVersion</key><string>${BUILD_NUMBER}</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <key>CFBundleIconFile</key><string>Icon</string>
    <key>CodexBarTeamID</key><string>${APP_TEAM_ID}</string>
</dict>
</plist>
PLIST

cat >"${APP_ENTITLEMENTS}" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.security.application-groups</key>
    <array><string>${APP_GROUP_ID}</string></array>
</dict>
</plist>
PLIST

cat >"${WIDGET_ENTITLEMENTS}" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.security.app-sandbox</key><true/>
    <key>com.apple.security.application-groups</key>
    <array><string>${APP_GROUP_ID}</string></array>
</dict>
</plist>
PLIST

plutil -lint \
  "${APP_STAGE}/Contents/Info.plist" \
  "${WIDGET_BUNDLE}/Contents/Info.plist" \
  "${APP_ENTITLEMENTS}" \
  "${WIDGET_ENTITLEMENTS}" >/dev/null

SIGNING_IDENTITIES="$(security find-identity -v -p codesigning)"
[[ "${SIGNING_IDENTITIES}" == *"\"${SIGNING_IDENTITY}\""* ]] ||
  fail "Missing code-signing identity: ${SIGNING_IDENTITY}"

[[ "$(plutil -extract CFBundleIdentifier raw -o - "${WIDGET_BUNDLE}/Contents/Info.plist")" == "${WIDGET_BUNDLE_ID}" ]] ||
  fail "Widget bundle identifier mismatch"
[[ "$(plutil -extract CFBundleShortVersionString raw -o - "${WIDGET_BUNDLE}/Contents/Info.plist")" == "${APP_VERSION}" ]] ||
  fail "Widget version mismatch"
[[ "$(plutil -extract CFBundleVersion raw -o - "${WIDGET_BUNDLE}/Contents/Info.plist")" == "${BUILD_NUMBER}" ]] ||
  fail "Widget build number mismatch"

xattr -cr "${APP_STAGE}"
codesign --force --timestamp=none --sign "${SIGNING_IDENTITY}" --entitlements "${WIDGET_ENTITLEMENTS}" "${WIDGET_BUNDLE}"
codesign --force --timestamp=none --sign "${SIGNING_IDENTITY}" --entitlements "${APP_ENTITLEMENTS}" "${APP_STAGE}"

[[ ! -e "${APP_STAGE}/Contents/Helpers" ]] || fail "Unexpected Helpers directory"
[[ ! -e "${APP_STAGE}/Contents/Frameworks" ]] || fail "Unexpected Frameworks directory"
codesign --verify --strict --verbose=2 "${WIDGET_BINARY}"
codesign --verify --deep --strict --verbose=2 "${WIDGET_BUNDLE}"
codesign --verify --deep --strict --verbose=2 "${APP_STAGE}"

rm -rf "${APP_FINAL}"
mv "${APP_STAGE}" "${APP_FINAL}"
codesign --verify --deep --strict --verbose=2 "${APP_FINAL}"

echo "Created ${APP_FINAL}"
