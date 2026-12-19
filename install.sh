#!/bin/bash
set -euo pipefail

REPO_SLUG="Savo2610/fra-uas-vpn"
TARBALL_URL="https://github.com/${REPO_SLUG}/archive/refs/heads/main.tar.gz"
LAUNCH_AGENT_LABEL="io.github.savo2610.uni-vpn-menu"
LAUNCH_AGENT_PLIST="$HOME/Library/LaunchAgents/${LAUNCH_AGENT_LABEL}.plist"

if [ "$(uname -s)" != "Darwin" ]; then
  echo "Fehler: Dieser Installer ist fuer macOS gedacht." >&2
  exit 1
fi

if ! command -v swiftc >/dev/null 2>&1; then
  echo "Xcode Command Line Tools fehlen. Starte Installation..."
  xcode-select --install || true
  echo "Bitte die Installation der Command Line Tools abschliessen und diesen Befehl erneut ausfuehren."
  exit 1
fi

BREW_BIN=""
for p in /opt/homebrew/bin/brew /usr/local/bin/brew; do
  if [ -x "$p" ]; then
    BREW_BIN="$p"
    break
  fi
done

if [ -z "$BREW_BIN" ]; then
  echo "Fehler: Homebrew nicht gefunden. Bitte zuerst installieren: https://brew.sh" >&2
  exit 1
fi

if ! [ -x /opt/homebrew/bin/openconnect ] && ! [ -x /usr/local/bin/openconnect ]; then
  echo "==> Installiere openconnect via Homebrew..."
  HOMEBREW_NO_AUTO_UPDATE=1 "$BREW_BIN" install openconnect
else
  echo "==> openconnect ist bereits installiert."
fi

TMP_DIR=""
cleanup() {
  if [ -n "$TMP_DIR" ] && [ -d "$TMP_DIR" ]; then
    rm -rf "$TMP_DIR"
  fi
}
trap cleanup EXIT

SCRIPT_PATH="${BASH_SOURCE[0]:-}"
if [ -n "$SCRIPT_PATH" ] && [ -f "$(dirname "$SCRIPT_PATH")/app/build.sh" ]; then
  SRC_DIR="$(cd "$(dirname "$SCRIPT_PATH")" && pwd)"
else
  TMP_DIR="$(mktemp -d)"
  echo "==> Lade fra-uas-vpn herunter..."
  curl -fsSL "$TARBALL_URL" | tar -xz -C "$TMP_DIR" --strip-components=1
  SRC_DIR="$TMP_DIR"
fi

BUILD_OUT="$(mktemp -d)"
TMP_DIR="${TMP_DIR:-$BUILD_OUT}"
echo "==> Kompiliere Uni-VPN.app lokal (keine Gatekeeper-Warnung)..."
bash "$SRC_DIR/app/build.sh" "$BUILD_OUT"

TARGET_USER="$(id -un)"
UID_NUM="$(id -u)"

echo "==> Installiere /Applications/Uni-VPN.app, /usr/local/bin/uni-vpn und sudoers-Regel..."
launchctl bootout "gui/${UID_NUM}/${LAUNCH_AGENT_LABEL}" 2>/dev/null || true

sudo bash -c '
  set -euo pipefail
  BUILD_OUT="$1"
  CLI_SRC="$2"
  TARGET_USER="$3"

  rm -rf /Applications/Uni-VPN.app
  ditto "$BUILD_OUT/Uni-VPN.app" /Applications/Uni-VPN.app

  install -d -o root -g wheel -m 755 /usr/local/bin
  install -o root -g wheel -m 755 "$CLI_SRC" /usr/local/bin/uni-vpn

  TMP_SUDOERS="$(mktemp)"
  printf "%s ALL=(root) NOPASSWD: /usr/local/bin/uni-vpn\n" "$TARGET_USER" > "$TMP_SUDOERS"
  chmod 440 "$TMP_SUDOERS"
  chown root:wheel "$TMP_SUDOERS"
  /usr/sbin/visudo -cf "$TMP_SUDOERS" >/dev/null
  mv "$TMP_SUDOERS" /etc/sudoers.d/uni-vpn
' _ "$BUILD_OUT" "$SRC_DIR/cli/uni-vpn" "$TARGET_USER"

rm -rf "$BUILD_OUT"

echo "==> Aktiviere Autostart der Menueleisten-App (VPN bleibt beim Login aus)..."
mkdir -p "$HOME/Library/LaunchAgents"
cat > "$LAUNCH_AGENT_PLIST" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>io.github.savo2610.uni-vpn-menu</string>
    <key>ProgramArguments</key>
    <array>
        <string>/Applications/Uni-VPN.app/Contents/MacOS/UniVPN</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <false/>
</dict>
</plist>
EOF

launchctl bootstrap "gui/${UID_NUM}" "$LAUNCH_AGENT_PLIST"

echo ""
echo "Fertig! Uni-VPN laeuft jetzt oben in der Menueleiste (Schild-Symbol)."
echo "Falls noch keine Zugangsdaten hinterlegt sind, oeffnet sich automatisch das Login-Fenster."
echo ""
echo "Terminal-Befehle: uni-vpn up | status | down | restart | logs"
