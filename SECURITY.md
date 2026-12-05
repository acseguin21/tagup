# Security policy

tagup is a security tool, so a way around it is treated as a bug.

## Supported versions

Security fixes go into the latest release.

## Reporting

Please report privately, not in a public issue: open the repository's **Security** tab and choose **Report a vulnerability**. Include the tagup version (`tagup version`), your macOS and Claude Code versions, and the steps or command that got past a stop.

You'll get a reply within 7 days. Confirmed issues are fixed in a new release, and you're credited in the release notes unless you'd rather not be.

## In scope

- An action in an enabled category, in a form tagup recognizes, that runs without a Touch ID approval
- Changing or removing the hook, policy or binary without admin rights
- Getting the AI check to remove, weaken or approve a stop
- Making the dialog show a different action from the one that runs
- `tagup status` reporting the hook as working when Claude Code doesn't run it

## Out of scope

These are known limits, listed under [Limits](README.md#limits) in the README:

- Commands run indirectly, through an interpreter, a script, a build tool or variables (suggestions for new patterns are welcome as regular issues)
- Anything that needs admin or root
- A modified Claude Code, or tools run outside Claude Code
- Reusing a grace window inside the same session and category (use `touch-always` where that matters)
- Claude apps that don't run Claude Code hooks (the desktop app's chat, Cowork, the Chrome side panel)
