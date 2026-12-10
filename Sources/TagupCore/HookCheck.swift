import Foundation

/// Whether Claude Code will actually run tagup's hook on this Mac.
///
/// A hook entry in a settings file isn't proof on its own. Claude Code skips
/// managed-settings.json when a configuration profile manages it, and before
/// version 2.1.295 it lets an action through when a hook crashes or times out.
public struct HookCheck: Equatable {
    public enum Install: Equatable {
        /// In Claude Code's managed settings file.
        case managed
        /// Only in ~/.claude/settings.json, which anything running as you can edit.
        case userSettings
        case missing
    }

    public var install: Install
    /// The entry tells Claude Code to block the action if the hook fails.
    public var failsClosed: Bool
    /// What needs attention, in plain sentences. Empty when all is well.
    public var warnings: [String]

    public init(install: Install, failsClosed: Bool, warnings: [String]) {
        self.install = install
        self.failsClosed = failsClosed
        self.warnings = warnings
    }

    public var isInstalled: Bool { install != .missing }

    public static let managedSettingsPath = "/Library/Application Support/ClaudeCode/managed-settings.json"
    public static var userSettingsPath: String { NSString(string: "~/.claude/settings.json").expandingTildeInPath }
    /// Claude Code's configuration profiles: for the whole Mac, then for this user.
    public static var profilePaths: [String] {
        ["/Library/Managed Preferences/com.anthropic.claudecode.plist",
         "/Library/Managed Preferences/\(NSUserName())/com.anthropic.claudecode.plist"]
    }
    /// The first Claude Code release that honors `"onFailure": "block"`.
    public static let minimumClaudeVersion = "2.1.295"

    /// Checks this Mac. Pass the output of `claude --version` to check that too.
    public static func current(claudeVersion: String? = nil) -> HookCheck {
        func entry(at path: String) -> Entry? {
            (try? Data(contentsOf: URL(fileURLWithPath: path))).flatMap(entry(in:))
        }
        let managed = entry(at: managedSettingsPath)
        let user = managed == nil ? entry(at: userSettingsPath) : nil
        let profiles = profilePaths.compactMap { NSDictionary(contentsOfFile: $0) as? [String: Any] }
        return evaluate(managed: managed, user: user, profiles: profiles, claudeVersion: claudeVersion)
    }

    /// The verdict, kept apart from the file reads so it can be tested.
    static func evaluate(managed: Entry?, user: Entry?, profiles: [[String: Any]],
                         claudeVersion: String?) -> HookCheck {
        let install: Install = managed != nil ? .managed : (user != nil ? .userSettings : .missing)
        let failsClosed = (managed ?? user)?.failsClosed ?? false
        var warnings: [String] = []
        if install == .userSettings {
            warnings.append("The hook is only in your user settings, which Claude can edit. "
                + "Run ./install.sh for a root-owned install.")
        }
        if install != .missing, !failsClosed {
            warnings.append("The hook isn't set to block the action if it fails. Run ./install.sh again.")
        }
        if install == .managed, profiles.contains(where: replacesSettingsFile) {
            warnings.append("A configuration profile manages Claude Code on this Mac, so Claude Code may skip "
                + "managed-settings.json. Run /status in Claude Code to see which source it uses.")
        }
        if let v = claudeVersion.flatMap(version(from:)), !isAtLeast(v, minimumClaudeVersion) {
            warnings.append("Claude Code \(v) lets an action through if the hook crashes or times out. "
                + "Update to \(minimumClaudeVersion) or later.")
        }
        return HookCheck(install: install, failsClosed: failsClosed, warnings: warnings)
    }

    struct Entry: Equatable {
        var failsClosed: Bool
    }

    /// Finds tagup's PreToolUse entry in a settings file. Parses the JSON, so a
    /// mention of tagup anywhere else in the file doesn't count.
    static func entry(in data: Data) -> Entry? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let hooks = obj["hooks"] as? [String: Any],
              let pre = hooks["PreToolUse"] as? [[String: Any]] else { return nil }
        for group in pre {
            for h in group["hooks"] as? [[String: Any]] ?? [] {
                guard let cmd = (h["command"] as? String)?.trimmingCharacters(in: .whitespaces),
                      cmd == "tagup hook" || cmd.hasSuffix("/tagup hook") else { continue }
                return Entry(failsClosed: h["onFailure"] as? String == "block")
            }
        }
        return nil
    }

    /// Whether a profile takes over from managed-settings.json. Under Claude Code's
    /// default "first-wins" rule, any profile that sets a policy key does. With
    /// "merge", the file still applies unless the profile brings its own hooks.
    static func replacesSettingsFile(_ profile: [String: Any]) -> Bool {
        let control: Set<String> = ["managedSourcesBehavior", "wslInheritsWindowsSettings"]
        guard profile.keys.contains(where: { !control.contains($0) }) else { return false }
        if profile["managedSourcesBehavior"] as? String == "merge" { return profile["hooks"] != nil }
        return true
    }

    // MARK: Claude Code version

    /// "2.1.307 (Claude Code)" -> "2.1.307".
    public static func version(from output: String) -> String? {
        output.split(whereSeparator: \.isWhitespace).map(String.init)
            .first { $0.range(of: #"^\d+(\.\d+)+$"#, options: .regularExpression) != nil }
    }

    static func isAtLeast(_ version: String, _ minimum: String) -> Bool {
        let a = version.split(separator: ".").map { Int($0) ?? 0 }
        let b = minimum.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return true
    }

    /// `claude --version` from the first Claude Code CLI on PATH or in the usual
    /// install folders, or nil. Takes a moment, so don't call it per tool call.
    public static func claudeVersion() -> String? {
        let fm = FileManager.default
        let dirs = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
            + [NSString(string: "~/.local/bin").expandingTildeInPath, "/opt/homebrew/bin", "/usr/local/bin"]
        guard let exe = dirs.map({ $0 + "/claude" }).first(where: { fm.isExecutableFile(atPath: $0) }),
              let r = ChildProcess.run(exe, ["--version"], timeout: 5), r.status == 0 else { return nil }
        return r.output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Last run

    /// Touched by `tagup hook` at most once a minute, so status can say when
    /// each agent last ran the hook. Claude Code keeps the original file name.
    public static func heartbeat(_ agent: Agent = .claude) -> URL {
        Audit.file.deletingLastPathComponent()
            .appendingPathComponent(agent == .claude ? "last-hook-run" : "last-hook-run-\(agent.rawValue)")
    }

    public static func recordRun(_ agent: Agent = .claude, now: Date = Date()) {
        let fm = FileManager.default
        if let last = lastRun(agent), now.timeIntervalSince(last) < 60 { return }
        let url = heartbeat(agent)
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        _ = fm.createFile(atPath: url.path, contents: nil)
    }

    public static func lastRun(_ agent: Agent = .claude) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: heartbeat(agent).path))?[.modificationDate] as? Date
    }
}
