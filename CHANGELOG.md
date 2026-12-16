# Changelog

Notable changes to tagup. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow [Semantic Versioning](https://semver.org/).

## [Unreleased]

### Added

- Early support for Codex, the agent in the ChatGPT desktop app and the Codex CLI: `tagup hook --agent codex`. It reads every file in an `apply_patch` (a deleted file counts as a destructive command), protects Codex's own setup (`~/.codex`, `/etc/codex`, `AGENTS.md`), and names Codex in the dialog. Install it with `./install.sh --codex`, which adds a managed hook to `/etc/codex/requirements.toml` (or `~/.codex/hooks.json` with `--user`); `./uninstall.sh` removes it. See [docs/codex.md](docs/codex.md).
- `tagup status` checks the Codex hook too: where it's installed, whether hooks are pinned on, when Codex last ran it, and warnings such as hooks turned off in `~/.codex/config.toml` or a requirements file not owned by root.

## [0.8.1] - 2026-12-07

### Fixed

- Code that doesn't appear in the command itself now counts as a destructive command: anything piped into a shell (`base64 -d | sh`), a shell reading a process substitution (`bash <(…)`), `eval "$(…)"`, and code piped into an interpreter (`… | python3`). The dialog says Claude wants to "run code that isn't shown in the command".

## [0.8.0] - 2026-12-04

First public release.

### Added

- A Claude Code PreToolUse hook that asks for Touch ID before the kinds of action you choose, installed root-owned in Claude Code's managed settings and set to block if it fails.
- 18 categories of action, three presets (relaxed, balanced, strict), four modes (allow, touch, touch-always, deny), and custom rules.
- A count of what an action will change in the Touch ID dialog: files and bytes, uncommitted files, rows, recipients or commits.
- An optional AI check that can add stops, writes the dialog's summary, and flags actions that don't match your latest request. Its API key is kept in your login keychain.
- A menu bar app with an activity timeline, rules and settings.
- `tagup status`, which checks that Claude Code will run the hook: where it's installed, whether it blocks on failure, configuration profiles, the Claude Code version, and when the hook last ran.

[0.8.1]: https://github.com/acseguin21/tagup/releases/tag/v0.8.1
[0.8.0]: https://github.com/acseguin21/tagup/releases/tag/v0.8.0
