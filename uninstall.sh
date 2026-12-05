#!/bin/bash
# Remove tagup.
#   ./uninstall.sh            remove the system install (needs admin)
#   ./uninstall.sh --user     remove a --user install
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"

if [ "${1:-}" = --user ]; then
  APP="$HOME/.local/libexec/tagup.app"
  LINK="$HOME/.local/bin/tagup"
  SETTINGS="$HOME/.claude/settings.json"
  POLICY_DIR="$HOME/.config/tagup"
  SUDO=""
else
  APP=/usr/local/libexec/tagup.app
  LINK=/usr/local/bin/tagup
  SETTINGS="/Library/Application Support/ClaudeCode/managed-settings.json"
  POLICY_DIR="/Library/Application Support/tagup"
  SUDO=sudo
fi

if [ -f "$SETTINGS" ]; then
  TMP="$(mktemp)"
  trap 'rm -f "$TMP"' EXIT
  osascript -l JavaScript "$HERE/scripts/merge-settings.js" "$SETTINGS" remove > "$TMP"
  $SUDO cp -p "$SETTINGS" "$SETTINGS.bak.$(date +%Y%m%d%H%M%S)"
  if [ -n "$SUDO" ]; then
    sudo install -o root -g wheel -m 644 "$TMP" "$SETTINGS"
  else
    install -m 600 "$TMP" "$SETTINGS"
  fi
  echo "removed the hook from $SETTINGS (backup kept next to it)"
fi
LABEL=io.github.acseguin21.tagup.menubar
AGENT="$HOME/Library/LaunchAgents/$LABEL.plist"
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
if [ -f "$AGENT" ]; then rm -f -- "$AGENT"; echo "removed the menu bar login item"; fi
if [ -d "$APP" ]; then $SUDO rm -rf -- "$APP"; echo "removed $APP"; fi
if [ -e "$LINK" ] || [ -L "$LINK" ]; then $SUDO rm -f -- "$LINK"; echo "removed $LINK"; fi
if security delete-generic-password -s io.github.acseguin21.tagup -a anthropic-api-key >/dev/null 2>&1; then
  echo "removed the AI check's API key from your login keychain"
fi
if [ -f "$POLICY_DIR/policy.json" ]; then
  echo "kept your policy in $POLICY_DIR (delete it yourself if you don't want it)"
fi
echo "Quit and reopen Claude to finish."
