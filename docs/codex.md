# tagup for Codex (ChatGPT) — early preview

tagup can also guard **Codex**, the coding agent in the ChatGPT desktop app and the Codex CLI. Codex runs PreToolUse hooks in nearly the same format as Claude Code, so the same binary, policy, Touch ID dialog and menu bar app work for both. The dialog names the agent that's asking ("confirm Codex can delete a source file").

Tested with Codex CLI 0.175.0 and the system install: Codex runs the managed hook before every tool call. An approved Touch ID lets the call through. A cancelled one stops it (`hook: PreToolUse Blocked`), and Codex passes tagup's reason on to the model without retrying. The `--user` install (`~/.codex/hooks.json`) and the ChatGPT desktop app haven't been tested yet.

## Install

```bash
./install.sh --codex          # guards Claude Code and Codex
```

This installs tagup as usual and also adds a **managed** Codex hook to `/etc/codex/requirements.toml`, owned by root, so user and project settings can't remove it or turn hooks off. tagup's part sits between two marker comments. Running the installer again replaces it, and `./uninstall.sh` removes it (and deletes the file if nothing else is in it). A backup of the old file is kept next to it.

With `--user`, the hook goes in `~/.codex/hooks.json` (or `$CODEX_HOME`) instead. Anything running as you can remove it there, and Codex asks you to trust it the first time: run `/hooks` in Codex and approve it.

Restart Codex and the ChatGPT app afterwards, then run `tagup status`: it shows where the Codex hook is installed, whether hooks are pinned on, when Codex last ran it, and any warnings (for example, hooks turned off in `~/.codex/config.toml`). In the CLI, `/hooks` should list tagup's hook as managed; in the desktop app, check **Settings > Hooks**.

### If your requirements.toml already has `[features]` or `[hooks]`

TOML allows each table only once, so the installer stops rather than write a file Codex would reject. Add these lines to your existing tables by hand:

```toml
[features]
hooks = true                       # pinned: users can't turn hooks off

[hooks]
managed_dir = "/usr/local/libexec/tagup.app/Contents/MacOS"

[[hooks.PreToolUse]]
matcher = ".*"

[[hooks.PreToolUse.hooks]]
type = "command"
command = "/usr/local/libexec/tagup.app/Contents/MacOS/tagup hook --agent codex"
timeout = 120                      # longer than tagup's 90 s Touch ID prompt
statusMessage = "tagup: checking"
```

To see how tagup would judge a Codex call without being prompted:

```bash
printf '%s\n' '{"cwd":"'"$PWD"'","tool_name":"Bash","tool_input":{"command":"git push"}}' | tagup classify --agent codex
```

## How Codex calls map to tagup's rules

| Codex tool | Treated as |
|---|---|
| `Bash` (and unified exec) | Shell command: all shell rules apply unchanged |
| `apply_patch` | A file write to **every** file in the patch: outside-project, secrets, system and setup checks apply. A `*** Delete File:` counts as a destructive command. |
| `mcp__server__tool` | MCP tool: same connector rules as Claude Code |
| `~/.codex`, `/etc/codex`, `AGENTS.md` | The agent's own setup (`claude_setup` category) |
| `codex mcp add/remove`, `codex features enable/disable`, `codex login/logout` | The agent's own setup |

## Known gaps (read before relying on it)

- **Codex fails open.** OpenAI's docs say a hook that errors, times out or returns malformed output lets the tool call run, and there's no `onFailure: block` equivalent. tagup still blocks with exit 2 on every path it controls (bad input, signals, denied or timed-out Touch ID), but a crash or a kill from outside lets the call through.
- **Not every tool is hooked.** Hosted tools such as web search don't run PreToolUse hooks, and OpenAI warns that some specialized tool paths skip the default hook path. Browser and computer-use tools in the ChatGPT app have no documented tool names yet, so the `browser` and `computer_use` categories don't apply to Codex.
- **No "off task" check yet.** The AI check reads the user's latest request from Claude Code's transcript format. Codex transcripts aren't parsed, so `off_task` never fires for Codex. Other AI-check features still work.
- **The IDE extension is unverified.** OpenAI's docs list hooks for the ChatGPT desktop app and the CLI, but don't say whether the IDE extension runs them.
