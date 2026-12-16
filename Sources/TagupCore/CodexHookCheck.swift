import Foundation

/// Whether Codex (the ChatGPT desktop app and the Codex CLI) will run tagup's
/// hook on this Mac, the Codex counterpart of `HookCheck`.
///
/// Codex reads managed hooks from /etc/codex/requirements.toml, and the user's
/// own from ~/.codex/hooks.json (or $CODEX_HOME). Unlike Claude Code it has no
/// way to block an action when the hook itself fails, so `tagup status` always
/// says so.
public struct CodexHookCheck: Equatable {
    public enum Install: Equatable {
        /// In /etc/codex/requirements.toml, which user and project settings can't override.
        case managed
        /// Only in the user's hooks.json, which anything running as you can edit.
        case userHooks
        case missing
    }

    public var install: Install
    /// requirements.toml pins `[features] hooks = true`, so users can't turn hooks off.
    public var hooksPinned: Bool
    public var warnings: [String]

    public init(install: Install, hooksPinned: Bool, warnings: [String]) {
        self.install = install
        self.hooksPinned = hooksPinned
        self.warnings = warnings
    }

    public var isInstalled: Bool { install != .missing }

    public static let requirementsPath = "/etc/codex/requirements.toml"
    public static var codexHome: String {
        ProcessInfo.processInfo.environment["CODEX_HOME"].flatMap { $0.isEmpty ? nil : $0 }
            ?? NSString(string: "~/.codex").expandingTildeInPath
    }
    public static var userHooksPath: String { codexHome + "/hooks.json" }
    public static var userConfigPath: String { codexHome + "/config.toml" }

    /// Checks this Mac.
    public static func current() -> CodexHookCheck {
        func read(_ path: String) -> String? {
            (try? Data(contentsOf: URL(fileURLWithPath: path))).map { String(decoding: $0, as: UTF8.self) }
        }
        return evaluate(requirements: read(requirementsPath).map(TOMLLines.init),
                        userHooks: (try? Data(contentsOf: URL(fileURLWithPath: userHooksPath))),
                        userConfig: read(userConfigPath).map(TOMLLines.init))
    }

    /// The verdict, kept apart from the file reads so it can be tested.
    static func evaluate(requirements: TOMLLines?, userHooks: Data?, userConfig: TOMLLines?) -> CodexHookCheck {
        let managed = requirements?.values("hooks.PreToolUse.hooks.command").contains(where: isTagupCommand) ?? false
        let user = userHooks.map(hasUserEntry) ?? false
        let install: Install = managed ? .managed : (user ? .userHooks : .missing)
        let pinned = requirements?.values("features.hooks").last == "true"
        let managedOnly = requirements?.values("allow_managed_hooks_only").last == "true"
        let userOff = userConfig.map { $0.values("features.hooks").last == "false"
            || $0.values("features.codex_hooks").last == "false" } ?? false

        var warnings: [String] = []
        switch install {
        case .managed:
            if !pinned, userOff {
                warnings.append("Hooks are turned off in \(userConfigPath), so Codex skips tagup. "
                    + "Run ./install.sh --codex again to pin them on.")
            } else if !pinned {
                warnings.append("\(requirementsPath) doesn't pin [features] hooks = true, so anyone can turn "
                    + "Codex's hooks off. Run ./install.sh --codex again.")
            }
        case .userHooks:
            if managedOnly {
                warnings.append("\(requirementsPath) sets allow_managed_hooks_only, so Codex ignores tagup's "
                    + "hook in \(userHooksPath). Run ./install.sh --codex for a managed install.")
            } else {
                warnings.append("The Codex hook is only in \(userHooksPath), which Codex can edit. "
                    + "Run ./install.sh --codex for a root-owned install.")
            }
            if userOff, !pinned {
                warnings.append("Hooks are turned off in \(userConfigPath), so Codex skips tagup.")
            }
        case .missing:
            break
        }
        return CodexHookCheck(install: install, hooksPinned: pinned, warnings: warnings)
    }

    /// `…/tagup hook --agent codex`. Without `--agent codex` the hook still
    /// guards, but the dialog says Claude and patches aren't read.
    static func isTagupCommand(_ cmd: String) -> Bool {
        let c = cmd.trimmingCharacters(in: .whitespaces)
        return c == "tagup hook --agent codex" || c.hasSuffix("/tagup hook --agent codex")
    }

    /// Finds tagup's PreToolUse entry in a Codex hooks.json, which has the same
    /// shape as Claude Code's settings.
    static func hasUserEntry(_ data: Data) -> Bool {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let hooks = obj["hooks"] as? [String: Any],
              let pre = hooks["PreToolUse"] as? [[String: Any]] else { return false }
        return pre.contains { group in
            (group["hooks"] as? [[String: Any]] ?? []).contains { isTagupCommand($0["command"] as? String ?? "") }
        }
    }

    /// `codex --version` from the first Codex CLI on PATH or in the usual
    /// install folders, or nil.
    public static func codexVersion() -> String? {
        let fm = FileManager.default
        let dirs = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
            + ["/opt/homebrew/bin", "/usr/local/bin", NSString(string: "~/.local/bin").expandingTildeInPath]
        guard let exe = dirs.map({ $0 + "/codex" }).first(where: { fm.isExecutableFile(atPath: $0) }),
              let r = ChildProcess.run(exe, ["--version"], timeout: 5), r.status == 0 else { return nil }
        return r.output.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Just enough TOML to read Codex's settings: `key = value` lines under
/// `[table]` and `[[array]]` headers, keyed by their full dotted name
/// ("hooks.PreToolUse.hooks.command"). Strings and booleans only; multi-line
/// values and inline tables are skipped. Good for finding a setting, not for
/// validating a file.
struct TOMLLines: Equatable {
    private(set) var pairs: [(key: String, value: String)] = []

    static func == (a: TOMLLines, b: TOMLLines) -> Bool {
        a.pairs.map(\.key) == b.pairs.map(\.key) && a.pairs.map(\.value) == b.pairs.map(\.value)
    }

    init(_ text: String) {
        var table = ""
        for raw in text.split(omittingEmptySubsequences: true, whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if line.hasPrefix("[") {
                let name = line.drop(while: { $0 == "[" }).prefix(while: { $0 != "]" })
                table = Self.unquoteKey(String(name))
                continue
            }
            guard let eq = line.firstIndex(of: "=") else { continue }
            let key = Self.unquoteKey(String(line[..<eq]))
            guard let value = Self.value(String(line[line.index(after: eq)...])) else { continue }
            pairs.append((table.isEmpty ? key : table + "." + key, value))
        }
    }

    func values(_ key: String) -> [String] { pairs.filter { $0.key == key }.map(\.value) }

    /// `a . "b" .c` -> `a.b.c`.
    private static func unquoteKey(_ s: String) -> String {
        s.split(separator: ".").map {
            $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        }.joined(separator: ".")
    }

    /// A basic or literal string, or a bare word such as true; trailing comments dropped.
    private static func value(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard let first = t.first else { return nil }
        if first == "'" {
            return t.dropFirst().split(separator: "'", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init)
        }
        if first == "\"" {
            var out = "", escaped = false
            for ch in t.dropFirst() {
                if escaped { out.append(ch == "n" ? "\n" : ch == "t" ? "\t" : ch); escaped = false }
                else if ch == "\\" { escaped = true }
                else if ch == "\"" { return out }
                else { out.append(ch) }
            }
            return nil   // unterminated, or a multi-line string
        }
        let bare = t.prefix(while: { $0 != "#" }).trimmingCharacters(in: .whitespaces)
        return bare.isEmpty ? nil : bare
    }
}
