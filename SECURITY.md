# Security policy

tagup is a security tool, so a way around it is a bug worth fixing quickly.

## Reporting

Please report privately, not in a public issue: open the repository's **Security** tab and choose **Report a vulnerability**. Include the tagup version (`tagup version`), your macOS version, and the steps or command that got past a stop.

## In scope

- An action in an enabled category that runs without a Touch ID approval
- Changing or removing the hook, policy or binary without admin rights
- Getting the AI check to remove, weaken or approve a stop
- Making the dialog show a different action from the one that runs

## Out of scope

These are listed in the README's threat model as known limits:

- Anything that needs admin or root
- A patched Claude Code, or running tools without Claude Code
- Reusing a grace window inside the same session and category (use `touch-always` where that matters)
- Claude surfaces that don't run Claude Code hooks (desktop app chat, Cowork, the Chrome side panel)
