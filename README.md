<p align="center">
  <img src="assets/logo.svg" alt="tagup" width="280">
</p>

<h3 align="center">Touch ID approval for Claude Code on macOS</h3>

<p align="center">
  <a href="https://github.com/acseguin21/tagup/actions/workflows/ci.yml"><img alt="CI" src="https://img.shields.io/github/actions/workflow/status/acseguin21/tagup/ci.yml?branch=main&label=CI&color=6B5CFF&labelColor=4A38DB"></a>
  <img alt="macOS 13+" src="https://img.shields.io/badge/macOS-13%2B-6B5CFF?labelColor=4A38DB">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-6B5CFF?labelColor=4A38DB">
  <img alt="MIT license" src="https://img.shields.io/badge/license-MIT-6B5CFF?labelColor=4A38DB">
</p>

tagup is a Claude Code hook that asks for your fingerprint before the kinds of action you choose: pushing code, deleting files, deploying, reading secrets, sending messages, or controlling your browser or desktop. Everything else runs as normal.

<p align="center">
  <img src="docs/demo-tight.gif" alt="Claude tries to place a $14.99 order on a local demo checkout page. tagup asks for Touch ID, showing the amount and the money category; the user clicks Cancel and the order is not placed." width="640">
  <br>
  <sub>Claude tries to place an order on a <a href="demo/">local demo checkout page</a>. tagup stops it, and Cancel blocks it.</sub>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/dialog-delete-dark.png">
    <img src="docs/screenshots/dialog-delete-light.png" alt="The tagup Touch ID dialog asking to confirm Claude can delete files: the rm -rf command, 412 files (38 MB) to be deleted, and Claude's own description" width="444">
  </picture>
</p>

The dialog shows the exact command, Claude's own description of it (marked as Claude's), and tagup's count of what will change: files and bytes for a delete, uncommitted files for a `reset --hard`, rows for a `DELETE` with no `WHERE`, recipients for a message, commits for a push.

> **Using Codex or ChatGPT?** There's an early preview: see [docs/codex.md](docs/codex.md).

## How it works

- **A managed hook.** Claude Code runs `tagup hook` before every tool call. tagup checks the action against your policy, then lets it through, asks for Touch ID, or blocks it. It never approves anything itself, so Claude Code's own permission prompts still apply.
- **Root-owned.** The binary, policy and hook entry are owned by root, and the hook lives in Claude Code's managed settings, where user and project settings (including `disableAllHooks`) can't remove it.
- **Fails closed.** If the hook crashes or times out, Claude Code blocks the action (Claude Code 2.1.295 and later). An unreadable policy is treated as strict.
- **Biometrics only.** A password can't approve a stop unless you turn on the fallback.
- **Local.** The hook is one binary that runs per tool call: no daemon, and no network access unless you turn on the AI check. Decisions go to the macOS unified log and a local log file. The menu bar app is optional and only shows what happened.

## Install

Requires macOS 13 or later, Touch ID (built in or on a Magic Keyboard), Claude Code 2.1.295 or later, and a Swift 6 toolchain (Xcode 16 or later, or its Command Line Tools).

```bash
git clone https://github.com/acseguin21/tagup.git && cd tagup
./install.sh                  # balanced preset; --preset relaxed|strict to change
                              # --codex to guard Codex (ChatGPT) too
```

The installer builds tagup from source and asks for your admin password once, to install the hook and policy as root. It also starts the menu bar app at login (`--no-menubar` to skip). Restart Claude Code so new sessions load the hook, run any command in it, then check:

```bash
tagup status    # install state, warnings, and when the hook last ran
tagup test      # show a sample Touch ID prompt
```

If your organization manages Claude Code with a configuration profile or server-managed settings, Claude Code may ignore `managed-settings.json`. `tagup status` warns about a profile; for server-managed settings, run `/status` in Claude Code to see which managed source it uses.

## Choose what stops

Use the menu bar app's **Rules** tab, or the CLI:

```bash
tagup configure                                   # guided
tagup configure --preset strict
tagup configure --set money=deny --set install=allow --grace 120
```

| Preset | Stops before |
|---|---|
| `relaxed` | desktop and browser control, git pushes, GitHub writes, data leaving your Mac, changes to Claude's own setup |
| `balanced` | everything in relaxed, plus destructive commands, deploys, installs, messages, money, secrets, sharing, databases, system files, files outside the project and your accounts' data |
| `strict` | all of the above, every time, with no grace window |

| Mode | Meaning |
|---|---|
| `allow` | No stop. Claude Code's own permission prompts still apply. |
| `touch` | Touch ID, then a grace window (5 minutes by default) for that kind of action in that session |
| `touch-always` | Touch ID every time |
| `deny` | Always blocked |

<details>
<summary><b>All 18 categories</b></summary>

| Category | Covers |
|---|---|
| `computer_use` | Desktop control (screenshots, clicks, typing) |
| `browser` | Claude in Chrome and the built-in browser |
| `git_push` | Shell commands that push with git |
| `github_write` | `gh pr create/merge`, releases, repo and issue edits, `gh api` writes, GitHub MCP writes |
| `destructive_shell` | `rm -r/-f`, `reset --hard`, force push, `git clean -f`, `sudo`, `dd`, disk erase, `DROP TABLE`, `find -delete` |
| `deploy` | `terraform apply`, `kubectl apply/delete`, `helm`, `aws`/`gcloud`/`az` writes, publishing, `docker push` |
| `install` | `brew install`, global `npm`, `pip install`, `curl … \| sh`, `.pkg` installers |
| `send_message` | Sending email, posting messages, creating or changing calendar events |
| `money` | Write actions in banking, payments, budgeting and trading tools, and browser actions on checkout, payment and refund pages |
| `secrets` | Reading or changing `.env`, SSH and cloud keys, tokens, keychain items |
| `outside_project` | Writing files outside the git repository (or folder) Claude is working in |
| `system` | Shell profiles, launch agents, cron, `defaults write`, `/etc` |
| `claude_setup` | Claude's settings, hooks, MCP servers, `CLAUDE.md`, memory, and tagup's own policy |
| `database` | Migrations, `DROP`, `DELETE` or `UPDATE` without `WHERE`, production databases |
| `account_data` | Changing or deleting data in connected apps (Drive, calendar, mail, docs) |
| `sharing` | Repository visibility, link sharing, open permissions, tunnels |
| `data_leaving` | Uploads, POSTs, paste sites, `scp` and `rsync` to other hosts |
| `off_task` | Actions that don't match what you asked for (needs the AI check) |

When an action matches several categories, the strictest applies. Custom rules match on tool name and command:

```json
"customRules": [
  { "name": "no-prod-db", "tool": "^Bash$", "command": "psql.*prod", "mode": "deny" }
]
```
</details>

## AI check (optional)

Rules are predictable but literal. With the AI check on, a small Claude model (Claude Haiku 5.5 by default) looks at browser and desktop actions and at anything a rule has already flagged. It writes the dialog's one-line summary, can add a stop the rules didn't, and compares the action with your latest request to Claude.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/dialog-offtask-dark.png">
    <img src="docs/screenshots/dialog-offtask-light.png" alt="The tagup Touch ID dialog stopping an upload of a database dump to a paste site because it doesn't match what the user asked for" width="444">
  </picture>
</p>

It can only make tagup stricter: it can add a stop, but never remove or shorten one, and it never approves anything. Text on a web page that tries to talk the model into "this is harmless" changes nothing, because the rules still apply. If the model is slow (over 4 seconds by default), unreachable or has no key, tagup uses the rules alone.

```bash
tagup smart-key                # paste an Anthropic API key; it's stored in your login keychain
tagup configure --smart on
```

Each check sends the tool name, its input, the current page URL and your latest request to the Anthropic API. It usually adds about a second and costs a small fraction of a cent.

## The menu bar app

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/panel-dark.png">
    <img src="docs/screenshots/panel-light.png" alt="The tagup menu bar panel: guarding status, today's approved, held and blocked stops, and the latest actions Claude asked for" width="348">
  </picture>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/activity-dark.png">
    <img src="docs/screenshots/activity-light.png" alt="tagup Activity tab: stops by day, top categories, and a searchable timeline of every action tagup stopped" width="820">
  </picture>
</p>

<table>
  <tr>
    <td width="50%"><img src="docs/screenshots/rules-dark.png" alt="tagup Rules tab: presets and an Allow, Touch, Always or Deny control for each kind of action"></td>
    <td width="50%"><img src="docs/screenshots/activity-detail-light.png" alt="tagup activity detail: when, category, rule, tool and Claude session for one stop"></td>
  </tr>
  <tr>
    <td align="center">Rules: a preset, then each kind of action</td>
    <td align="center">Details: what Claude tried and which rule applied</td>
  </tr>
</table>

The panel shows today's stops and the latest actions. The dashboard has a searchable activity timeline (filter by outcome, category or Claude session, and export to CSV or JSON), your rules, and settings. The panel's **System** shortcut opens the macOS privacy settings (Accessibility, Screen Recording, Automation), where you can turn Claude's access off entirely.

## Limits

tagup is a tripwire for actions you want to see first, not a sandbox. It recognizes the common forms of each kind of action, and it doesn't follow everything a command can go on to do. Known gaps:

- **Indirect execution.** Work done through an interpreter or another program isn't recognized: `python -c`, `node -e`, a script file, `make`, `find -exec`, or a command assembled from variables. If you need containment, run Claude Code in a sandbox or VM, with tagup on top.
- **Other managed settings.** A Claude Code configuration profile or server-managed settings take priority over `managed-settings.json`, and Claude Code then skips tagup's hook without a warning.
- **Older Claude Code.** Before 2.1.295, Claude Code lets an action through if the hook crashes or times out.
- **Grace windows.** A `touch` approval covers that category in that session until the window ends. Use `touch-always` where that matters.
- **Admin rights.** Anything running as root can change tagup, and so can a modified Claude Code or a tool run outside Claude Code.
- **Other Claude apps.** The Claude desktop app's chat, Cowork and the Chrome extension's side panel don't run Claude Code hooks. tagup covers Claude Code in the terminal, the desktop app's Code tab and IDE extensions.

What it holds up against, from code running as you without admin rights:

| Attempt | Result |
|---|---|
| Edit or remove the hook, policy or binary | Blocked: root-owned |
| `disableAllHooks` in user or project settings | Blocked: managed hooks can't be turned off there |
| `DYLD_INSERT_LIBRARIES` injection or attaching a debugger | Blocked: hardened runtime |
| Let the prompt time out, kill the hook, or corrupt the policy | Blocked: 90-second timeout, signals block, a broken policy means strict |
| Talk the AI check into allowing something | Blocked: it can only add stops |

## FAQ

<details>
<summary><b>Doesn't Claude Code already ask for permission?</b></summary>

It does, and you should keep those prompts. tagup adds a short list of actions that need a fingerprint, which is harder to approve on reflex than a click.
</details>

<details>
<summary><b>I wrote a rule in CLAUDE.md. Why isn't that enough?</b></summary>

CLAUDE.md is guidance for the model, not something enforced. A hook runs outside the model.
</details>

<details>
<summary><b>Does it work with <code>--dangerously-skip-permissions</code>?</b></summary>

Yes. That flag skips Claude Code's own permission prompts, but Claude Code still runs hooks in that mode (it reports the mode to hooks as `bypassPermissions`), so tagup's stops still apply. The managed hook can't be removed from user settings.
</details>

<details>
<summary><b>Does it slow Claude down?</b></summary>

An action that doesn't stop adds about 10 ms. With the AI check on, the actions it checks take about a second longer.
</details>

<details>
<summary><b>Linux, Windows, or Macs without Touch ID?</b></summary>

No. Without Touch ID, actions that need a stop are blocked.
</details>

## Related projects

- [touchid-agent-guard](https://github.com/nipun-arora/touchid-agent-guard): Touch ID confirmation for AI coding agents on macOS.
- [cc-safety-net](https://github.com/kenryu42/cc-safety-net): blocks destructive Git and file system commands, and attempts to read sensitive files, for many coding agents.
- [Agent Safehouse](https://github.com/eugene1g/agent-safehouse): sandboxes local AI agents so they can read and write only what they need.

## Development

```bash
./scripts/build.sh          # build/tagup.app: universal, hardened runtime
./scripts/test.sh           # unit tests (works with only the Command Line Tools)
./scripts/screenshots.sh    # render the app's screens with sample data
```

See [CONTRIBUTING.md](CONTRIBUTING.md) and the [changelog](CHANGELOG.md).

## Uninstall

```bash
./uninstall.sh    # keeps your policy file; removes the AI check's key from your keychain
```

## Security

Please report a way around tagup privately. See [SECURITY.md](SECURITY.md).

MIT License. Not affiliated with Anthropic. Claude and Claude Code are trademarks of Anthropic.
