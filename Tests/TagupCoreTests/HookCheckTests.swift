import Foundation
import Testing
@testable import TagupCore

@Suite struct HookCheckTests {
    private func entry(_ json: String) -> HookCheck.Entry? { HookCheck.entry(in: Data(json.utf8)) }
    private let installed = #"""
        {"hooks": {"PreToolUse": [{"matcher": ".*", "hooks": [{"type": "command",
         "command": "/usr/local/libexec/tagup.app/Contents/MacOS/tagup hook", "timeout": 120, "onFailure": "block"}]}]}}
        """#

    @Test func findsTheInstalledEntry() {
        #expect(entry(installed) == HookCheck.Entry(failsClosed: true))
        #expect(entry(installed.replacingOccurrences(of: #", "onFailure": "block""#, with: ""))
            == HookCheck.Entry(failsClosed: false))
    }

    @Test func aMentionOutsidePreToolUseDoesNotCount() {
        #expect(entry(#"{"note": "tagup hook"}"#) == nil)
        #expect(entry(#"{"hooks": {"PostToolUse": [{"hooks": [{"command": "/x/tagup hook"}]}]}}"#) == nil)
        #expect(entry(#"{"hooks": {"PreToolUse": [{"hooks": [{"command": "/x/tagup hooks-helper"}]}]}}"#) == nil)
        #expect(entry("not json") == nil)
    }

    @Test func aCleanManagedInstallHasNoWarnings() {
        let c = HookCheck.evaluate(managed: .init(failsClosed: true), user: nil, profiles: [],
                                   claudeVersion: "2.1.307 (Claude Code)")
        #expect(c == HookCheck(install: .managed, failsClosed: true, warnings: []))
        #expect(c.isInstalled)
    }

    @Test func weakerSetupsWarn() {
        let user = HookCheck.evaluate(managed: nil, user: .init(failsClosed: true), profiles: [], claudeVersion: nil)
        #expect(user.install == .userSettings && user.warnings.count == 1)
        let open = HookCheck.evaluate(managed: .init(failsClosed: false), user: nil, profiles: [], claudeVersion: nil)
        #expect(open.warnings.count == 1)
        let none = HookCheck.evaluate(managed: nil, user: nil, profiles: [], claudeVersion: nil)
        #expect(none.install == .missing && !none.isInstalled)
    }

    @Test func aProfileThatTakesOverWarns() {
        #expect(HookCheck.replacesSettingsFile(["permissions": ["deny": ["Bash(rm:*)"]]]))
        #expect(HookCheck.replacesSettingsFile(["managedSourcesBehavior": "merge", "hooks": [:]]))
        #expect(!HookCheck.replacesSettingsFile(["managedSourcesBehavior": "merge", "permissions": [:]]))
        #expect(!HookCheck.replacesSettingsFile(["managedSourcesBehavior": "first-wins"]))
        let c = HookCheck.evaluate(managed: .init(failsClosed: true), user: nil, profiles: [["model": "x"]],
                                   claudeVersion: nil)
        #expect(c.warnings.count == 1)
    }

    @Test func anOldClaudeCodeWarns() {
        #expect(HookCheck.version(from: "2.1.307 (Claude Code)") == "2.1.307")
        #expect(HookCheck.version(from: "Claude Code") == nil)
        #expect(HookCheck.isAtLeast("2.1.295", "2.1.295"))
        #expect(HookCheck.isAtLeast("2.1.307", "2.1.295"))
        #expect(HookCheck.isAtLeast("3.0", "2.1.295"))
        #expect(!HookCheck.isAtLeast("2.1.29", "2.1.295"))
        let c = HookCheck.evaluate(managed: .init(failsClosed: true), user: nil, profiles: [],
                                   claudeVersion: "2.1.200 (Claude Code)")
        #expect(c.warnings.count == 1)
    }

    @Test func keychainOnlyTakesPlainTokens() {
        #expect(Keychain.isPlainToken("sk-ant-api03-AbC_123-xyz"))
        #expect(!Keychain.isPlainToken("sk-ant-x -A"))
        #expect(!Keychain.isPlainToken("sk-ant-x\nadd-generic-password -A"))
        #expect(!Keychain.isPlainToken("sk-ant-é"))
        #expect(!Keychain.isPlainToken(""))
    }
}
