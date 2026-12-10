#!/bin/bash
# Install tagup: Touch ID approval for Claude Code.
#
#   ./install.sh                     system install (recommended): root-owned binary, policy and
#                                    Claude Code managed hook. Needs your admin password.
#   ./install.sh --user              no sudo; anything running as you can undo it
#
# Options:
#   --preset relaxed|balanced|strict starting policy (default: balanced). An existing policy is kept
#                                    unless you pass --preset.
#   --no-menubar                     don't start the menu bar app at login
#   --codex                          also guard Codex (ChatGPT desktop app, Codex CLI): a managed hook
#                                    in /etc/codex/requirements.toml, or ~/.codex/hooks.json with --user
#
# Afterwards, adjust it any time with:  tagup configure
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
MODE=system
PRESET=""
MENUBAR=1
CODEX=0

while [ $# -gt 0 ]; do
  case "$1" in
    --user) MODE=user ;;
    --no-menubar) MENUBAR=0 ;;
    --codex) CODEX=1 ;;
    --preset) PRESET="${2:?--preset needs relaxed, balanced or strict}"; shift ;;
    -h|--help) sed -n '2,17p' "$0"; exit 0 ;;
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
  CODEX_FILE=/etc/codex/requirements.toml
  SUDO=sudo
  echo "==> System install (you'll be asked for your admin password)"
else
  APP_DST="$HOME/.local/libexec/tagup.app"
  SETTINGS="$HOME/.claude/settings.json"
  POLICY="$HOME/.config/tagup/policy.json"
  LINK="$HOME/.local/bin/tagup"
  CODEX_FILE="${CODEX_HOME:-$HOME/.codex}/hooks.json"
  SUDO=""
  echo "==> User install"
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

BIN_DST="$APP_DST/Contents/MacOS/tagup"

# 0. With --codex, merge Codex's file first: if it can't be merged, stop before
#    anything is installed.
if [ "$CODEX" = 1 ]; then
  if [ "$MODE" = system ]; then
    osascript -l JavaScript "$HERE/scripts/merge-codex-requirements.js" "$CODEX_FILE" add \
      "$BIN_DST hook --agent codex" > "$TMP/codex" 2> "$TMP/codex.err" \
      || { sed 's/^.*Error: /    error    -> /' "$TMP/codex.err" >&2; exit 1; }
  else
    osascript -l JavaScript "$HERE/scripts/merge-settings.js" "$CODEX_FILE" add \
      "$BIN_DST hook --agent codex" '.*' codex > "$TMP/codex"
  fi
fi

# 1. App bundle (a background app, so the Touch ID dialog shows tagup's icon)
$SUDO mkdir -p "$(dirname "$APP_DST")" "$(dirname "$SETTINGS")" "$(dirname "$POLICY")" "$(dirname "$LINK")"
$SUDO rm -rf -- "$APP_DST"
$SUDO ditto "$APP_SRC" "$APP_DST"
if [ "$MODE" = system ]; then
  sudo chown -R root:wheel "$APP_DST"
  sudo chmod -R go-w "$APP_DST"
fi
$SUDO ln -sf "$BIN_DST" "$LINK"
echo "    app      -> $APP_DST  (command: $LINK)"

# 2. Policy: keep an existing one unless a preset was asked for.
if [ -n "$PRESET" ] || ! $SUDO test -f "$POLICY"; then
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
#    Replaces an earlier tagup entry, if there is one.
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
# Things a settings file can't show: a configuration profile that takes over
# from it, or a Claude Code too old to block when the hook fails.
"$BIN_DST" warnings | while IFS= read -r w; do echo "    warning  -> $w"; done

# 3b. Codex hook (--codex), merged into $TMP/codex before step 1. Same binary and policy;
#     `--agent codex` changes the dialog's wording and reads apply_patch edits.
if [ "$CODEX" = 1 ]; then
  $SUDO mkdir -p "$(dirname "$CODEX_FILE")"
  if $SUDO test -f "$CODEX_FILE"; then
    BACKUP="$CODEX_FILE.bak.$(date +%Y%m%d%H%M%S)"
    $SUDO cp -p "$CODEX_FILE" "$BACKUP"
    echo "    backup   -> $BACKUP"
  fi
  if [ "$MODE" = system ]; then
    sudo install -o root -g wheel -m 644 "$TMP/codex" "$CODEX_FILE"
  else
    install -m 600 "$TMP/codex" "$CODEX_FILE"
    echo "    note     -> Codex asks you to trust user hooks: run /hooks in Codex and approve tagup's"
  fi
  echo "    codex    -> $CODEX_FILE"
  echo "    warning  -> Codex lets an action through if the hook crashes or times out (see docs/codex.md)"
  "$BIN_DST" warnings --codex | while IFS= read -r w; do echo "    warning  -> $w"; done
elif command -v codex >/dev/null 2>&1 || [ -d /Applications/ChatGPT.app ]; then
  echo "    codex    -> not guarded. Run again with --codex to stop Codex (ChatGPT) too"
fi

# 4. Menu bar app, started at login for you (not root). Quitting it never turns
#    protection off: the hook above is what stops Claude.
LABEL=io.github.acseguin21.tagup.menubar
AGENT="$HOME/Library/LaunchAgents/$LABEL.plist"
GUI="gui/$(id -u)"
launchctl bootout "$GUI/$LABEL" 2>/dev/null || true
if [ "$MENUBAR" = 1 ]; then
  mkdir -p "$(dirname "$AGENT")"
  cat > "$AGENT" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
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

echo
echo "Done. Quit and reopen Claude (and any Claude Code terminals) so they load the new hook."
if [ "$CODEX" = 1 ]; then echo "Restart Codex and the ChatGPT app too."; fi
echo "Then run any command in Claude Code, and check that 'tagup status' shows a recent hook run."
echo "Change what stops any time with 'tagup configure' or the menu bar icon."
