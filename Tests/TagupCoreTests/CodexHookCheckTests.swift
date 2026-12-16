import Foundation
import Testing
@testable import TagupCore

@Suite("Codex hook check")
struct CodexHookCheckTests {
    /// What install.sh --codex writes.
    static let installed = """
        allowed_approval_policies = ["on-request"]

        # >>> tagup: Touch ID approval (managed by tagup install.sh; edits here are replaced) >>>
        [features]
        hooks = true   # pinned

        [hooks]
        managed_dir = "/usr/local/libexec/tagup.app/Contents/MacOS"

        [[hooks.PreToolUse]]
        matcher = ".*"

        [[hooks.PreToolUse.hooks]]
        type = "command"
        command = "/usr/local/libexec/tagup.app/Contents/MacOS/tagup hook --agent codex"
        timeout = 120
        # <<< tagup <<<
        """

    static let userHooks = Data(#"""
        {"hooks": {"PreToolUse": [{"matcher": ".*", "hooks": [{"type": "command",
         "command": "/Users/me/.local/libexec/tagup.app/Contents/MacOS/tagup hook --agent codex"}]}]}}
        """#.utf8)

    private func check(_ req: String? = nil, user: Data? = nil, config: String? = nil) -> CodexHookCheck {
        CodexHookCheck.evaluate(requirements: req.map(TOMLLines.init), userHooks: user, userConfig: config.map(TOMLLines.init))
    }

    @Test func readsTheTOMLTagupWrites() {
        let t = TOMLLines(Self.installed)
        #expect(t.values("features.hooks") == ["true"])
        #expect(t.values("hooks.managed_dir") == ["/usr/local/libexec/tagup.app/Contents/MacOS"])
        #expect(t.values("hooks.PreToolUse.hooks.command")
            == ["/usr/local/libexec/tagup.app/Contents/MacOS/tagup hook --agent codex"])
        #expect(t.values("hooks.PreToolUse.hooks.timeout") == ["120"])
    }

    @Test func tomlQuotingAndDottedKeys() {
        let t = TOMLLines(#"""
            features.hooks = false
            [ "hooks" . PreToolUse ]
            a = 'lit # not a comment'
            b = "esc \"q\" # still string" # comment
            """#)
        #expect(t.values("features.hooks") == ["false"])
        #expect(t.values("hooks.PreToolUse.a") == ["lit # not a comment"])
        #expect(t.values("hooks.PreToolUse.b") == [#"esc "q" # still string"#])
    }

    @Test func aCleanManagedInstallHasNoWarnings() {
        let c = check(Self.installed)
        #expect(c == CodexHookCheck(install: .managed, hooksPinned: true, warnings: []))
    }

    @Test func managedWithoutThePinWarns() {
        let unpinned = Self.installed.replacingOccurrences(of: "hooks = true   # pinned", with: "")
        #expect(check(unpinned).warnings.count == 1)
        let off = check(unpinned, config: "[features]\nhooks = false\n")
        #expect(off.warnings.first?.contains("turned off") == true)
        // Pinned: the user's switch doesn't matter.
        #expect(check(Self.installed, config: "[features]\nhooks = false\n").warnings.isEmpty)
    }

    @Test func userHooksOnlyWarn() {
        let c = check(user: Self.userHooks)
        #expect(c.install == .userHooks && c.warnings.count == 1)
        let ignored = check("allow_managed_hooks_only = true\n", user: Self.userHooks)
        #expect(ignored.warnings.first?.contains("ignores") == true)
    }

    @Test func otherHooksDontCount() {
        #expect(check("[[hooks.PreToolUse.hooks]]\ncommand = \"/x/tagup hook\"\n").install == .missing)
        #expect(check("# command = \"/x/tagup hook --agent codex\"\n").install == .missing)
        #expect(check("[[hooks.PostToolUse.hooks]]\ncommand = \"/x/tagup hook --agent codex\"\n").install == .missing)
        #expect(check(user: Data("not json".utf8)).install == .missing)
        #expect(check().install == .missing && check().warnings.isEmpty)
    }

    @Test func heartbeatsAreKeptPerAgent() {
        #expect(HookCheck.heartbeat(.claude).lastPathComponent == "last-hook-run")
        #expect(HookCheck.heartbeat(.codex).lastPathComponent == "last-hook-run-codex")
    }
}
