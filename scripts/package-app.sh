#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST="$ROOT/dist"
APP="$DIST/GPU Monitor.app"

# Compile first; --show-bin-path only prints the output directory.
swift build --package-path "$ROOT" -c release
BIN_DIR="$(swift build --package-path "$ROOT" -c release --show-bin-path)"
BIN="$BIN_DIR/TornilGPUMonitor"

if [[ ! -x "$BIN" ]]; then
  echo "Executable not found after successful Swift build: $BIN" >&2
  exit 1
fi

rm -rf "$APP" "$DIST/GPU-Monitor-macOS-Apple-Silicon.zip"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/TornilGPUMonitor"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>it</string>
  <key>CFBundleExecutable</key><string>TornilGPUMonitor</string>
  <key>CFBundleIdentifier</key><string>it.tornil.GPUMonitor</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>GPU Monitor</string>
  <key>CFBundleDisplayName</key><string>GPU Monitor</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.2.1</string>
  <key>CFBundleVersion</key><string>3</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

ditto -c -k --sequesterRsrc --keepParent "$APP" "$DIST/GPU-Monitor-macOS-Apple-Silicon.zip"
echo "Packaged: $DIST/GPU-Monitor-macOS-Apple-Silicon.zip"
