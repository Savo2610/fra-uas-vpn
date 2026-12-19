#!/bin/bash
set -euo pipefail

LAUNCH_AGENT_LABEL="io.github.savo2610.uni-vpn-menu"
LAUNCH_AGENT_PLIST="$HOME/Library/LaunchAgents/${LAUNCH_AGENT_LABEL}.plist"
UID_NUM="$(id -u)"

echo "==> Trenne aktives Uni-VPN (falls verbunden)..."
if [ -x /usr/local/bin/uni-vpn ]; then
  /usr/local/bin/uni-vpn down 2>/dev/null || true
fi

echo "==> Beende Menueleisten-App und entferne Autostart..."
launchctl bootout "gui/${UID_NUM}/${LAUNCH_AGENT_LABEL}" 2>/dev/null || true
pkill -f "/Applications/Uni-VPN.app/Contents/MacOS/UniVPN" 2>/dev/null || true
rm -f "$LAUNCH_AGENT_PLIST"

echo "==> Entferne App, CLI, Zugangsdaten und sudoers-Regel..."
sudo rm -rf \
  /Applications/Uni-VPN.app \
  /usr/local/bin/uni-vpn \
  /etc/uni-vpn \
  /etc/sudoers.d/uni-vpn \
  /var/log/uni-vpn.log \
  /var/run/uni-vpn-watchdog.pid \
  /var/run/uni-vpn-openconnect.pid

echo "Uni-VPN wurde vollstaendig entfernt. (openconnect bleibt ueber Homebrew erhalten; optional: brew uninstall openconnect)"
