# Contributing

Bug reports, reports of false stops, and pull requests are welcome.

If you found a way around tagup, please don't open an issue. Report it privately as described in [SECURITY.md](SECURITY.md).

## Build and test

You need macOS 13 or later and a Swift 6 toolchain (Xcode 16 or later, or its Command Line Tools).

```bash
./scripts/build.sh     # build/tagup.app (universal, hardened runtime)
./scripts/test.sh      # unit tests; works with only the Command Line Tools
```

`swift build` and `swift test` work too when Xcode is installed.

To see how a build treats an action without installing it, pipe a hook event into `classify`. It prints the decision, never prompts, and always exits with status 2 so it can't approve anything:

```bash
echo '{"tool_name": "Bash", "tool_input": {"command": "git push origin main"}}' \
  | build/tagup.app/Contents/MacOS/tagup classify
```

## Pull requests

- Keep each change focused, and add tests for classifier changes in `Tests/TagupCoreTests`.
- A change shouldn't let through an action the current rules stop, unless that's its purpose and the description says so.
- No new dependencies.
- If you change the app's look, render it with `./scripts/screenshots.sh` and check light and dark. Update the images in `docs/screenshots` that the README uses.
- Add a line to the Unreleased section of [CHANGELOG.md](CHANGELOG.md) for anything a user would notice.
