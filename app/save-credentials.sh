#!/bin/bash
set -euo pipefail

# Helper invoked with administrator privileges by Uni-VPN.app to securely store
# credentials root-only and ensure /usr/local/bin/uni-vpn + sudoers are ready.
# Arguments: <staging_dir> <target_user> <bundled_cli_path>

STAGING_DIR="${1:-}"
TARGET_USER="${2:-}"
BUNDLED_CLI="${3:-}"

cleanup() {
  if [ -n "$STAGING_DIR" ] && [ -d "$STAGING_DIR" ]; then
    rm -rf "$STAGING_DIR"
  fi
}
trap cleanup EXIT

if [ "$(id -u)" -ne 0 ]; then
  echo "Muss als root ausgefuehrt werden." >&2
  exit 1
fi

if [ -z "$STAGING_DIR" ] || [ ! -f "$STAGING_DIR/user" ] || [ ! -f "$STAGING_DIR/password" ]; then
  echo "Ungueltige Eingabedaten." >&2
  exit 1
fi

if ! printf '%s' "$TARGET_USER" | grep -qE '^[a-zA-Z0-9._-]+$'; then
  echo "Ungueltiger Benutzername: $TARGET_USER" >&2
  exit 1
fi

CONFIG_DIR="/etc/uni-vpn"
install -d -o root -g wheel -m 755 "$CONFIG_DIR"
install -o root -g wheel -m 644 "$STAGING_DIR/user" "$CONFIG_DIR/user"
if [ -f "$STAGING_DIR/url" ]; then
  install -o root -g wheel -m 644 "$STAGING_DIR/url" "$CONFIG_DIR/url"
fi
install -o root -g wheel -m 600 "$STAGING_DIR/password" "$CONFIG_DIR/password"

if [ -n "$BUNDLED_CLI" ] && [ -f "$BUNDLED_CLI" ]; then
  install -d -o root -g wheel -m 755 /usr/local/bin
  install -o root -g wheel -m 755 "$BUNDLED_CLI" /usr/local/bin/uni-vpn
fi

SUDOERS_FILE="/etc/sudoers.d/uni-vpn"
TMP_SUDOERS="$(mktemp)"
printf '%s ALL=(root) NOPASSWD: /usr/local/bin/uni-vpn\n' "$TARGET_USER" > "$TMP_SUDOERS"
chmod 440 "$TMP_SUDOERS"
chown root:wheel "$TMP_SUDOERS"

if /usr/sbin/visudo -cf "$TMP_SUDOERS" >/dev/null 2>&1; then
  mv "$TMP_SUDOERS" "$SUDOERS_FILE"
else
  rm -f "$TMP_SUDOERS"
  echo "sudoers-Validierung fehlgeschlagen." >&2
  exit 1
fi
