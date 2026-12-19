#!/bin/bash
set -euo pipefail

APP_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "$APP_DIR/.." && pwd)"
OUT_DIR="${1:-$REPO_DIR/build}"
UNIVERSAL="${UNIVERSAL:-0}"
VERSION="${VERSION:-1.0.0}"

BUNDLE="$OUT_DIR/Uni-VPN.app"
ICONSET="$OUT_DIR/AppIcon.iconset"

mkdir -p "$OUT_DIR"
rm -rf "$BUNDLE" "$ICONSET"
mkdir -p "$BUNDLE/Contents/MacOS" "$BUNDLE/Contents/Resources" "$ICONSET"

if [ "$UNIVERSAL" = "1" ]; then
  echo "==> Compiling Universal Binary (arm64 + x86_64)..."
  swiftc -O -target arm64-apple-macosx13.0 -framework Cocoa "$APP_DIR/main.swift" -o "$OUT_DIR/UniVPN-arm64"
  swiftc -O -target x86_64-apple-macosx13.0 -framework Cocoa "$APP_DIR/main.swift" -o "$OUT_DIR/UniVPN-x86_64"
  lipo -create "$OUT_DIR/UniVPN-arm64" "$OUT_DIR/UniVPN-x86_64" -output "$BUNDLE/Contents/MacOS/UniVPN"
  rm -f "$OUT_DIR/UniVPN-arm64" "$OUT_DIR/UniVPN-x86_64"
else
  echo "==> Compiling native binary..."
  swiftc -O -framework Cocoa "$APP_DIR/main.swift" -o "$BUNDLE/Contents/MacOS/UniVPN"
fi

echo "==> Generating AppIcon.icns..."
swift "$APP_DIR/make_icon.swift" "$ICONSET"
iconutil -c icns "$ICONSET" -o "$BUNDLE/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET"

echo "==> Bundling CLI and credential helper..."
install -m 755 "$REPO_DIR/cli/uni-vpn" "$BUNDLE/Contents/Resources/uni-vpn"
install -m 755 "$APP_DIR/save-credentials.sh" "$BUNDLE/Contents/Resources/save-credentials.sh"

cat > "$BUNDLE/Contents/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>de</string>
    <key>CFBundleExecutable</key>
    <string>UniVPN</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>io.github.savo2610.uni-vpn-menu</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Uni-VPN</string>
    <key>CFBundleDisplayName</key>
    <string>Uni-VPN</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${VERSION}</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

echo "==> Ad-hoc signing bundle..."
codesign --force --deep --sign - "$BUNDLE"
echo "Built: $BUNDLE"
