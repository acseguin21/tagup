import Foundation
import Testing
@testable import TagupCore

private func patch(_ body: String) -> [String: Any] {
    ["command": "*** Begin Patch\n\(body)\n*** End Patch\n"]
}

private func cats(_ tool: String, _ input: [String: Any], cwd: String = "/Users/me/code/app") -> Set<ActionCategory> {
    Set(Classifier.classify(tool: tool, input: input, policy: .preset(.balanced), cwd: cwd).categories)
}

@Suite("Codex")
struct CodexTests {
    @Test func readsEveryFileInAPatch() {
        let p = """
        *** Begin Patch
        *** Add File: src/new.swift
        +let x = 1
        *** Update File: src/old.swift
        *** Move to: src/renamed.swift
        @@
        -a
        +b
        *** Delete File: src/gone.swift
        *** End Patch
        """
        #expect(Agent.patchFiles(p) == [
            .init(kind: .add, path: "src/new.swift"),
            .init(kind: .update, path: "src/old.swift"),
            .init(kind: .moveTo, path: "src/renamed.swift"),
            .init(kind: .delete, path: "src/gone.swift"),
        ])
    }

    @Test func fileContentCannotPoseAsAHeader() {
        // Added lines start with "+", so this is content, not a second file.
        let p = "*** Add File: a.txt\n+*** Delete File: /etc/hosts\n"
        #expect(Agent.patchFiles(p) == [.init(kind: .add, path: "a.txt")])
    }

    @Test func ordinaryEditInTheProjectPassesThrough() {
        #expect(cats("apply_patch", patch("*** Update File: src/main.swift\n@@\n-a\n+b")).isEmpty)
    }

    @Test func patchOutsideTheProjectStops() {
        #expect(cats("apply_patch", patch("*** Add File: /Users/me/elsewhere/x.txt\n+hi")).contains(.outsideProject))
    }

    @Test func patchToASecretStops() {
        #expect(cats("apply_patch", patch("*** Update File: .env\n@@\n-A=1\n+A=2")).contains(.secrets))
    }

    @Test func patchThatDeletesAFileIsDestructive() {
        #expect(cats("apply_patch", patch("*** Delete File: src/gone.swift")).contains(.destructiveShell))
    }

    @Test(arguments: ["/Users/me/.codex/config.toml", "/etc/codex/requirements.toml", "AGENTS.md",
                      "/Users/me/code/app/AGENTS.override.md"])
    func codexSetupIsProtected(path: String) {
        #expect(cats("apply_patch", patch("*** Update File: \(path)\n@@\n-a\n+b")).contains(.claudeSetup), "\(path)")
    }

    @Test(arguments: ["codex mcp add fs -- npx fs", "codex features disable hooks", "codex logout"])
    func codexSetupCommandsStop(cmd: String) {
        #expect(cats("Bash", ["command": cmd]).contains(.claudeSetup), "\(cmd)")
    }

    @Test func shellRulesApplyUnchanged() {
        #expect(cats("Bash", ["command": "git push origin main"]).contains(.gitPush))
        #expect(cats("Bash", ["command": "rm -rf build"]).contains(.destructiveShell))
    }

    @Test func agentFlag() {
        #expect(Agent.from(arguments: []) == .claude)
        #expect(Agent.from(arguments: ["--agent", "codex"]) == .codex)
        #expect(Agent.from(arguments: ["--agent", "Codex"]) == .codex)
        #expect(Agent.from(arguments: ["--agent", "gpt"]) == nil)
        #expect(Agent.from(arguments: ["--agent"]) == nil)
    }
}
