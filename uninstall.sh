#!/bin/bash
# Remove tagup.
#   ./uninstall.sh            remove the system install (needs admin)
#   ./uninstall.sh --user     remove a --user install
#   ./uninstall.sh --legacy   only remove leftovers from the earlier names
#                             (claude-touchid-gate, claude-checkpoint, tagup 0.5 binary)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"

if [ "${1:-}" = --legacy ]; then
  for f in /usr/local/libexec/claude-touchid-gate /usr/local/libexec/claude-checkpoint /usr/local/libexec/tagup \
           /usr/local/bin/claude-checkpoint "/Library/Application Support/ClaudeCheckpoint/policy.json"; do
    if [ -e "$f" ] || [ -L "$f" ]; then sudo rm -f -- "$f"; echo "removed $f"; fi
  done
  sudo rmdir "/Library/Application Support/ClaudeCheckpoint" 2>/dev/null || true
  rm -rf -- "$HOME/Library/Caches/claude-touchid-gate" "$HOME/Library/Caches/claude-checkpoint"
  echo "legacy cleanup done"
  exit 0
fi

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
AGENT="$HOME/Library/LaunchAgents/dev.tagup.menubar.plist"
launchctl bootout "gui/$(id -u)/dev.tagup.menubar" 2>/dev/null || true
if [ -f "$AGENT" ]; then rm -f -- "$AGENT"; echo "removed the menu bar login item"; fi
if [ -d "$APP" ]; then $SUDO rm -rf -- "$APP"; echo "removed $APP"; fi
for f in "$LINK" /usr/local/libexec/tagup /usr/local/libexec/claude-touchid-gate /usr/local/libexec/claude-checkpoint; do
  if [ -e "$f" ] || [ -L "$f" ]; then $SUDO rm -f -- "$f"; echo "removed $f"; fi
done
if [ -f "$POLICY_DIR/policy.json" ]; then
  echo "kept your policy in $POLICY_DIR (delete it yourself if you don't want it)"
fi
echo "Quit and reopen Claude to finish."
