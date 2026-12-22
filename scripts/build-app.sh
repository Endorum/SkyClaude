#!/bin/zsh
# Builds build/SkyClaude.app: release binaries, Info.plist, generated icon, code signature.
#   scripts/build-app.sh [--debug]     (--debug packages the debug build; faster to compile)
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG=release
[[ "${1:-}" == "--debug" ]] && CONFIG=debug
APP=build/SkyClaude.app
IDENTITY="${SKYCLAUDE_SIGN_IDENTITY:-09761EBA1D1DEF6C4FC813D6247A040A7BA91744}"   # "Apple Development"

echo "==> swift build -c $CONFIG"
swift build -c "$CONFIG" 2>&1 | grep -E "error:|Build complete" | grep -v "search path" | tail -5 || true
BIN=$(swift build -c "$CONFIG" --show-bin-path)
[[ -x "$BIN/SkyClaudeApp" && -x "$BIN/skyclaude" ]] || { echo "error: build products missing in $BIN" >&2; exit 1; }

# Version: a v1.2.3 tag if there is one, else 0.1.0. The exact revision goes into a separate key.
DESCRIBE=$(git describe --tags --always --dirty 2>/dev/null || echo unknown)
VERSION=$(git describe --tags --abbrev=0 2>/dev/null | sed -E 's/^v//' || true)
[[ "$VERSION" =~ '^[0-9]+(\.[0-9]+){0,2}$' ]] || VERSION=0.1.0
BUILD=$(git rev-list --count HEAD 2>/dev/null || echo 1)
# Build stamp: answers `ping`, so the CLI notices that a running app is not this build (and restarts it).
STAMP="$DESCRIBE.$BUILD.$(date -u +%Y%m%dT%H%M%SZ)"

echo "==> assembling $APP ($VERSION, build $BUILD, $DESCRIBE)"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# The main binary keeps the name SkyClaudeApp: on a case-insensitive volume "SkyClaude" and the CLI "skyclaude"
# would be the same file.
cp "$BIN/SkyClaudeApp" "$APP/Contents/MacOS/SkyClaudeApp"
cp "$BIN/skyclaude" "$APP/Contents/MacOS/skyclaude"
[[ -x "$BIN/SkyTestBench" ]] && cp "$BIN/SkyTestBench" "$APP/Contents/MacOS/SkyTestBench"

# Icon: generated once, cached in build/ until the generator changes.
ICON=build/SkyClaude.icns
if [[ ! -f "$ICON" || scripts/make-icon.swift -nt "$ICON" ]]; then
  echo "==> generating icon"
  swiftc -O -o build/make-icon scripts/make-icon.swift 2>&1 | grep -v "search path" || true
  rm -rf build/SkyClaude.iconset
  build/make-icon build/SkyClaude.iconset
  iconutil -c icns -o "$ICON" build/SkyClaude.iconset
fi
cp "$ICON" "$APP/Contents/Resources/SkyClaude.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>app.skyclaude.SkyClaude</string>
  <key>CFBundleName</key><string>SkyClaude</string>
  <key>CFBundleDisplayName</key><string>SkyClaude</string>
  <key>CFBundleExecutable</key><string>SkyClaudeApp</string>
  <key>CFBundleIconFile</key><string>SkyClaude</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>SkyClaudeRevision</key><string>$DESCRIBE</string>
  <key>SkyClaudeBuildStamp</key><string>$STAMP</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>de</string></array>
  <key>LSUIElement</key><true/>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSMicrophoneUsageDescription</key><string>SkyClaude listens to your voice so you can tell it what to do.</string>
  <key>NSSpeechRecognitionUsageDescription</key><string>SkyClaude turns what you say into a task.</string>
  <key>NSAppleEventsUsageDescription</key><string>SkyClaude opens apps and pages for the tasks you give it.</string>
</dict>
</plist>
PLIST

ENTITLEMENTS=build/SkyClaude.entitlements
cat > "$ENTITLEMENTS" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>com.apple.security.device.audio-input</key><true/>
  <key>com.apple.security.automation.apple-events</key><true/>
</dict>
</plist>
PLIST

sign() {   # sign <identity>: helpers first, then the bundle
  local id=$1
  for helper in "$APP"/Contents/MacOS/*; do
    [[ "$(basename "$helper")" == SkyClaudeApp ]] && continue
    codesign --force --options runtime --entitlements "$ENTITLEMENTS" --sign "$id" "$helper" || return 1
  done
  codesign --force --options runtime --entitlements "$ENTITLEMENTS" --sign "$id" "$APP"
}

echo "==> signing"
if sign "$IDENTITY" 2>build/codesign.log; then
  echo "    signed with $IDENTITY"
else
  echo "    signing with $IDENTITY failed ($(tail -1 build/codesign.log)); falling back to ad-hoc"
  sign - 2>>build/codesign.log
fi
codesign --verify --deep --strict "$APP"
echo "==> $APP"
codesign -dv "$APP" 2>&1 | grep -E "^(Identifier|Authority|TeamIdentifier|Signature)" | sed 's/^/    /' || true
