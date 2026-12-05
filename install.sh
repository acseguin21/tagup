#!/bin/bash
# Install tagup: choose where Claude has to stop and let you catch up.
#
#   ./install.sh                     system install (recommended): root-owned binary, policy and
#                                    Claude Code managed hook. Needs your admin password.
#   ./install.sh --user              no sudo; anything running as you can undo it
#
# Options:
#   --preset relaxed|balanced|strict starting policy (default: balanced). An existing policy is kept
#                                    unless you pass --preset.
#   --no-menubar                     don't start the menu bar app at login
#
# Afterwards, adjust it any time with:  tagup configure
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
MODE=system
PRESET=""
MENUBAR=1

while [ $# -gt 0 ]; do
  case "$1" in
    --user) MODE=user ;;
    --no-menubar) MENUBAR=0 ;;
    --preset) PRESET="${2:?--preset needs relaxed, balanced or strict}"; shift ;;
    -h|--help) sed -n '2,15p' "$0"; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 1 ;;
  esac
  shift
done
case "$PRESET" in ""|relaxed|balanced|strict) ;; *) echo "--preset must be relaxed, balanced or strict" >&2; exit 1 ;; esac
[ "$(uname)" = Darwin ] || { echo "macOS only" >&2; exit 1; }

echo "==> Building"
"$HERE/scripts/build.sh"
APP_SRC="$HERE/build/tagup.app"
BIN_SRC="$APP_SRC/Contents/MacOS/tagup"
"$BIN_SRC" check || echo "    (warning: Touch ID isn't usable right now; gated actions will be blocked until it is)"

if [ "$MODE" = system ]; then
  APP_DST=/usr/local/libexec/tagup.app
  SETTINGS="/Library/Application Support/ClaudeCode/managed-settings.json"
  POLICY="/Library/Application Support/tagup/policy.json"
  LINK=/usr/local/bin/tagup
  SUDO=sudo
  echo "==> System install (you'll be asked for your admin password)"
else
  APP_DST="$HOME/.local/libexec/tagup.app"
  SETTINGS="$HOME/.claude/settings.json"
  POLICY="$HOME/.config/tagup/policy.json"
  LINK="$HOME/.local/bin/tagup"
  SUDO=""
  echo "==> User install"
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# 1. App bundle (a background app, so the Touch ID dialog shows tagup's icon)
BIN_DST="$APP_DST/Contents/MacOS/tagup"
$SUDO mkdir -p "$(dirname "$APP_DST")" "$(dirname "$SETTINGS")" "$(dirname "$POLICY")" "$(dirname "$LINK")"
$SUDO rm -rf -- "$APP_DST"
$SUDO ditto "$APP_SRC" "$APP_DST"
if [ "$MODE" = system ]; then
  sudo chown -R root:wheel "$APP_DST"
  sudo chmod -R go-w "$APP_DST"
fi
$SUDO ln -sf "$BIN_DST" "$LINK"
echo "    app      -> $APP_DST  (command: $LINK)"

# 2. Policy: keep an existing one unless a preset was asked for. Carry over a
#    policy from the project's earlier name (claude-checkpoint), renaming its modes.
if [ "$MODE" = system ]; then OLD_POLICY="/Library/Application Support/ClaudeCheckpoint/policy.json"
else OLD_POLICY="$HOME/.config/claude-checkpoint/policy.json"; fi
if [ -z "$PRESET" ] && ! $SUDO test -f "$POLICY" && $SUDO test -f "$OLD_POLICY"; then
  $SUDO cat "$OLD_POLICY" | sed -e 's/"checkpoint-every-time"/"touch-always"/g' -e 's/"checkpoint"/"touch"/g' > "$TMP/policy.json"
  if [ "$MODE" = system ]; then
    sudo install -o root -g wheel -m 644 "$TMP/policy.json" "$POLICY"
  else
    install -m 600 "$TMP/policy.json" "$POLICY"
  fi
  echo "    policy   -> $POLICY  (carried over from claude-checkpoint)"
elif [ -n "$PRESET" ] || ! $SUDO test -f "$POLICY"; then
  "$BIN_SRC" preset-json "${PRESET:-balanced}" > "$TMP/policy.json"
  if $SUDO test -f "$POLICY"; then $SUDO cp -p "$POLICY" "$POLICY.bak.$(date +%Y%m%d%H%M%S)"; fi
  if [ "$MODE" = system ]; then
    sudo install -o root -g wheel -m 644 "$TMP/policy.json" "$POLICY"
  else
    install -m 600 "$TMP/policy.json" "$POLICY"
  fi
  echo "    policy   -> $POLICY  (preset: ${PRESET:-balanced})"
else
  echo "    policy   -> $POLICY  (kept existing)"
fi

# 3. Claude Code hook. Every tool call goes to the gate; the policy decides what stops.
#    Replaces any earlier claude-touchid-gate / claude-checkpoint / tagup entry.
osascript -l JavaScript "$HERE/scripts/merge-settings.js" "$SETTINGS" add "$BIN_DST hook" '.*' > "$TMP/settings.json"
if $SUDO test -f "$SETTINGS"; then
  BACKUP="$SETTINGS.bak.$(date +%Y%m%d%H%M%S)"
  $SUDO cp -p "$SETTINGS" "$BACKUP"
  echo "    backup   -> $BACKUP"
fi
if [ "$MODE" = system ]; then
  sudo install -o root -g wheel -m 644 "$TMP/settings.json" "$SETTINGS"
else
  install -m 600 "$TMP/settings.json" "$SETTINGS"
fi
echo "    hook     -> $SETTINGS"

# 4. Menu bar app, started at login for you (not root). Quitting it never turns
#    protection off: the hook above is what stops Claude.
AGENT="$HOME/Library/LaunchAgents/dev.tagup.menubar.plist"
GUI="gui/$(id -u)"
launchctl bootout "$GUI/dev.tagup.menubar" 2>/dev/null || true
if [ "$MENUBAR" = 1 ]; then
  mkdir -p "$(dirname "$AGENT")"
  cat > "$AGENT" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>dev.tagup.menubar</string>
  <key>ProgramArguments</key><array><string>$BIN_DST</string><string>menubar</string></array>
  <key>RunAtLoad</key><true/>
  <key>ProcessType</key><string>Interactive</string>
</dict>
</plist>
PLIST
  launchctl bootstrap "$GUI" "$AGENT" 2>/dev/null || open -a "$APP_DST" --args menubar || true
  echo "    menu bar -> started, and at login  ($AGENT)"
elif [ -f "$AGENT" ]; then
  rm -f -- "$AGENT"
  echo "    menu bar -> login item removed (--no-menubar)"
fi

# Binaries from the project's earlier names stay in place on purpose: Claude Code
# sessions that started before this install still call them until they restart.
# `./uninstall.sh --legacy` removes them once everything has restarted.
for old in claude-touchid-gate claude-checkpoint tagup; do
  if [ -f "/usr/local/libexec/$old" ]; then
    echo "    note     -> old $old left for running sessions; remove later with ./uninstall.sh --legacy"
  fi
done

echo
echo "Done. Quit and reopen Claude (and any Claude Code terminals) so they load the new hook."
echo "Then:  tagup status      see what's protected"
echo "       tagup configure   choose where Claude stops (or use the menu bar icon)"
