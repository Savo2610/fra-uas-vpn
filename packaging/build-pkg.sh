#!/bin/bash
set -euo pipefail

PKG_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "$PKG_DIR/.." && pwd)"
VERSION="${VERSION:-1.0.0}"

BUILD_DIR="$REPO_DIR/build"
DIST_DIR="$REPO_DIR/dist"
PAYLOAD="$BUILD_DIR/pkg-root"
SCRIPTS="$BUILD_DIR/pkg-scripts"

rm -rf "$BUILD_DIR" "$DIST_DIR"
mkdir -p "$PAYLOAD/Applications" "$PAYLOAD/usr/local/bin" "$SCRIPTS" "$DIST_DIR"

echo "==> Building Universal Binary Uni-VPN.app (v${VERSION})..."
UNIVERSAL=1 VERSION="$VERSION" bash "$REPO_DIR/app/build.sh" "$BUILD_DIR"

ditto "$BUILD_DIR/Uni-VPN.app" "$PAYLOAD/Applications/Uni-VPN.app"
install -m 755 "$REPO_DIR/cli/uni-vpn" "$PAYLOAD/usr/local/bin/uni-vpn"
install -m 755 "$PKG_DIR/postinstall" "$SCRIPTS/postinstall"

echo "==> Building component package..."
pkgbuild \
  --root "$PAYLOAD" \
  --scripts "$SCRIPTS" \
  --identifier "io.github.savo2610.uni-vpn.pkg" \
  --version "$VERSION" \
  --install-location "/" \
  "$BUILD_DIR/Uni-VPN-component.pkg"

cat > "$BUILD_DIR/distribution.xml" << EOF
<?xml version="1.0" encoding="utf-8"?>
<installer-gui-script minSpecVersion="2">
    <title>Uni-VPN (Frankfurt UAS)</title>
    <options customize="never" require-scripts="false" hostArchitectures="arm64,x86_64"/>
    <choices-outline>
        <line choice="default">
            <line choice="io.github.savo2610.uni-vpn.pkg"/>
        </line>
    </choices-outline>
    <choice id="default"/>
    <choice id="io.github.savo2610.uni-vpn.pkg" visible="false">
        <pkg-ref id="io.github.savo2610.uni-vpn.pkg"/>
    </choice>
    <pkg-ref id="io.github.savo2610.uni-vpn.pkg" version="${VERSION}" onConclusion="none">Uni-VPN-component.pkg</pkg-ref>
</installer-gui-script>
EOF

OUT_PKG="$DIST_DIR/Uni-VPN-${VERSION}.pkg"
echo "==> Building product archive: $OUT_PKG"
productbuild \
  --distribution "$BUILD_DIR/distribution.xml" \
  --package-path "$BUILD_DIR" \
  "$OUT_PKG"

echo "Done: $OUT_PKG"
ls -lh "$OUT_PKG"
