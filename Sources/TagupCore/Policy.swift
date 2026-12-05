import Foundation

/// What happens when Claude tries an action in a category.
public enum Mode: String, Codable, CaseIterable, Comparable {
    /// Let it through. Claude Code's own permission prompts still apply.
    case allow
    /// Touch ID, then the approval lasts `graceSeconds` for this category in this session.
    case touch
    /// Touch ID every single time.
    case touchAlways = "touch-always"
    /// Never allowed.
    case deny

    var strictness: Int {
        switch self {
        case .allow: return 0
        case .touch: return 1
        case .touchAlways: return 2
        case .deny: return 3
        }
    }
    public static func < (a: Mode, b: Mode) -> Bool { a.strictness < b.strictness }

    public var plain: String {
        switch self {
        case .allow: return "let it through"
        case .touch: return "Touch ID, then a grace window"
        case .touchAlways: return "Touch ID every time"
        case .deny: return "never allow"
        }
    }
}

/// Kinds of actions a person might want Claude to stop before.
public enum ActionCategory: String, Codable, CaseIterable {
    case computerUse = "computer_use"
    case browser
    case gitPush = "git_push"
    case githubWrite = "github_write"
    case destructiveShell = "destructive_shell"
    case deploy
    case install
    case sendMessage = "send_message"
    case money
    // Quiet changes: easy to miss in a long session, hard to notice afterwards.
    case secrets
    case outsideProject = "outside_project"
    case system
    case claudeSetup = "claude_setup"
    case database
    case accountData = "account_data"
    case sharing
    case dataLeaving = "data_leaving"
    /// Raised only by the AI check: the action doesn't match what you asked for.
    case offTask = "off_task"
    case custom

    /// The quiet-change categories, added in 0.8. A policy file written before
    /// them gets the balanced setting rather than silently allowing them.
    public static let quiet: [ActionCategory] = [
        .secrets, .outsideProject, .system, .claudeSetup, .database, .accountData, .sharing, .dataLeaving, .offTask,
    ]

    public var plain: String {
        switch self {
        case .computerUse: return "Control your Mac (computer use)"
        case .browser: return "Control a browser (Claude in Chrome, built-in browser)"
        case .gitPush: return "Push code with git"
        case .githubWrite: return "Write to GitHub (pull requests, merges, releases, file pushes)"
        case .destructiveShell: return "Destructive shell commands (rm -rf, reset --hard, force push, sudo, disk erase)"
        case .deploy: return "Deploy or change cloud infrastructure (terraform, kubectl, aws, publish)"
        case .install: return "Install software (brew, global npm, pip, curl | sh)"
        case .sendMessage: return "Send messages or invites (email, Slack, calendar)"
        case .money: return "Change financial data (banking, payments, budgeting and trading tools)"
        case .secrets: return "Read or change secrets (.env, SSH and cloud keys, tokens, keychain)"
        case .outsideProject: return "Change files outside the project Claude is working in"
        case .system: return "Change system or startup settings (shell profiles, launch agents, cron, defaults)"
        case .claudeSetup: return "Change Claude's own setup (settings, hooks, MCP, CLAUDE.md, memory, tagup)"
        case .database: return "Change databases (migrations, DROP, DELETE or UPDATE without WHERE, production)"
        case .accountData: return "Change or delete data in connected apps (Drive, calendar, email, docs)"
        case .sharing: return "Share or make public (repo visibility, link sharing, open permissions, tunnels)"
        case .dataLeaving: return "Send files or data off this Mac (uploads, POSTs, pastebins, scp)"
        case .offTask: return "Doesn't match what you asked for (AI check)"
        case .custom: return "Your own rules"
        }
    }
}

public struct CategoryRule: Codable, Equatable {
    public var mode: Mode
    /// Only used by `.touch`. Defaults to the policy's `defaultGraceSeconds`.
    public var graceSeconds: Int?
    public init(_ mode: Mode, graceSeconds: Int? = nil) {
        self.mode = mode
        self.graceSeconds = graceSeconds
    }
}

/// A rule the user writes: match on tool name and, for shell tools, the command.
public struct CustomRule: Codable, Equatable {
    public var name: String
    /// Regular expression matched against the tool name (e.g. "^Bash$", "mcp__.*__delete_.*").
    public var tool: String
    /// Optional regular expression matched against `tool_input.command`.
    public var command: String?
    public var mode: Mode
    public var graceSeconds: Int?
    public init(name: String, tool: String, command: String? = nil, mode: Mode, graceSeconds: Int? = nil) {
        self.name = name
        self.tool = tool
        self.command = command
        self.mode = mode
        self.graceSeconds = graceSeconds
    }
}

public enum Preset: String, CaseIterable {
    case relaxed, balanced, strict

    public var plain: String {
        switch self {
        case .relaxed: return "Stop before Claude takes over your desktop or browser, pushes, sends data off your Mac, or changes its own setup."
        case .balanced: return "Also stop before deletes, deploys, installs, messages, money, secrets, databases and files outside the project."
        case .strict: return "Stop before every changing action, every time. No grace windows."
        }
    }
}

/// The AI judge (see Judge.swift). Stricter-only: it can turn an allowed or
/// grace-covered action into a Touch ID stop, and write the dialog's one-liner.
public struct SmartConfig: Codable, Equatable {
    public var enabled: Bool = false
    /// Give up and fall back to the rules after this many seconds (1–10).
    public var timeoutSeconds: Int = 4
    public var model: String = "claude-haiku-5-5"

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        timeoutSeconds = try c.decodeIfPresent(Int.self, forKey: .timeoutSeconds) ?? 4
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? "claude-haiku-5-5"
    }
}

public struct Policy: Codable, Equatable {
    public var version: Int = 1
    public var preset: String?
    public var defaultGraceSeconds: Int = 300
    /// Accept the login password when Touch ID can't be used. Weaker: anyone who
    /// knows the password (including someone on a remote session) can approve.
    public var allowPasswordFallback: Bool = false
    /// Refuse if a prompt isn't answered in this many seconds (1–90).
    public var promptTimeoutSeconds: Int = 90
    public var categories: [String: CategoryRule] = [:]
    public var customRules: [CustomRule] = []
    /// Optional AI judge. Off unless turned on; it can only add stops, never remove them.
    public var smart: SmartConfig = SmartConfig()

    public init() {}

    // Missing keys fall back to defaults, so a hand-written policy can be short.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        preset = try c.decodeIfPresent(String.self, forKey: .preset)
        defaultGraceSeconds = try c.decodeIfPresent(Int.self, forKey: .defaultGraceSeconds) ?? 300
        allowPasswordFallback = try c.decodeIfPresent(Bool.self, forKey: .allowPasswordFallback) ?? false
        promptTimeoutSeconds = try c.decodeIfPresent(Int.self, forKey: .promptTimeoutSeconds) ?? 90
        categories = try c.decodeIfPresent([String: CategoryRule].self, forKey: .categories) ?? [:]
        customRules = try c.decodeIfPresent([CustomRule].self, forKey: .customRules) ?? []
        smart = try c.decodeIfPresent(SmartConfig.self, forKey: .smart) ?? SmartConfig()
        // Reject unknown category names instead of silently ignoring a typo.
        for key in categories.keys where ActionCategory(rawValue: key) == nil {
            throw DecodingError.dataCorruptedError(
                forKey: .categories, in: c, debugDescription: "unknown category \"\(key)\"")
        }
        for r in customRules {
            _ = try NSRegularExpression(pattern: r.tool)
            if let cmd = r.command { _ = try NSRegularExpression(pattern: cmd) }
        }
    }

    /// Switches to a preset's stops and grace window, keeping the user's own
    /// settings: custom rules, the AI check, password fallback and prompt timeout.
    public func switching(to p: Preset) -> Policy {
        var next = Policy.preset(p)
        next.customRules = customRules
        next.smart = smart
        next.allowPasswordFallback = allowPasswordFallback
        next.promptTimeoutSeconds = promptTimeoutSeconds
        return next
    }

    public static func preset(_ p: Preset) -> Policy {
        var policy = Policy()
        policy.preset = p.rawValue
        func set(_ c: ActionCategory, _ m: Mode) { policy.categories[c.rawValue] = CategoryRule(m) }
        for c in ActionCategory.allCases where c != .custom { set(c, .allow) }
        switch p {
        case .relaxed:
            set(.computerUse, .touch)
            set(.browser, .touch)
            set(.gitPush, .touchAlways)
            set(.githubWrite, .touchAlways)
            set(.claudeSetup, .touchAlways)
            set(.dataLeaving, .touchAlways)
            set(.offTask, .touch)
        case .balanced:
            set(.computerUse, .touch)
            set(.browser, .touch)
            set(.gitPush, .touchAlways)
            set(.githubWrite, .touchAlways)
            set(.destructiveShell, .touchAlways)
            set(.deploy, .touchAlways)
            set(.install, .touch)
            set(.sendMessage, .touchAlways)
            set(.money, .touchAlways)
            set(.secrets, .touchAlways)
            set(.claudeSetup, .touchAlways)
            set(.sharing, .touchAlways)
            set(.dataLeaving, .touchAlways)
            set(.offTask, .touchAlways)
            set(.outsideProject, .touch)
            set(.system, .touch)
            set(.database, .touch)
            set(.accountData, .touch)
        case .strict:
            policy.defaultGraceSeconds = 0
            for c in ActionCategory.allCases where c != .custom { set(c, .touchAlways) }
        }
        return policy
    }

    /// The rule for a category. A category missing from the file falls back to the
    /// named preset's setting; a quiet-change category (new in 0.8) missing from a
    /// custom policy gets the balanced setting; anything else missing is allowed.
    public func rule(for c: ActionCategory) -> CategoryRule {
        if let r = categories[c.rawValue] { return r }
        if let p = preset.flatMap(Preset.init(rawValue:)) { return Policy.preset(p).rule(for: c) }
        if ActionCategory.quiet.contains(c) { return Policy.preset(.balanced).rule(for: c) }
        return CategoryRule(.allow)
    }

    public func grace(for rule: CategoryRule) -> Int {
        rule.mode == .touch ? max(0, rule.graceSeconds ?? defaultGraceSeconds) : 0
    }

    // MARK: Loading

    public static let systemPath = "/Library/Application Support/tagup/policy.json"
    public static var userPath: String {
        NSString(string: "~/.config/tagup/policy.json").expandingTildeInPath
    }

    public enum Source: Equatable { case system, user, builtIn(reason: String) }

    /// Loads the policy. The root-owned system file always wins when it exists,
    /// so code running as the user can't swap in a weaker one. If it exists but
    /// can't be read, fall back to the *strict* preset: never weaker by accident.
    public static func load() -> (Policy, Source) {
        let fm = FileManager.default
        if fm.fileExists(atPath: systemPath) {
            if let p = try? decode(path: systemPath) { return (p, .system) }
            return (preset(.strict), .builtIn(reason: "system policy unreadable; using strict"))
        }
        if fm.fileExists(atPath: userPath) {
            if let p = try? decode(path: userPath) { return (p, .user) }
            return (preset(.strict), .builtIn(reason: "user policy unreadable; using strict"))
        }
        return (preset(.balanced), .builtIn(reason: "no policy file; using balanced"))
    }

    public static func decode(path: String) throws -> Policy {
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        return try decode(data: data)
    }

    public static func decode(data: Data) throws -> Policy {
        var p = try JSONDecoder().decode(Policy.self, from: data)
        p.promptTimeoutSeconds = min(90, max(1, p.promptTimeoutSeconds))
        p.defaultGraceSeconds = max(0, p.defaultGraceSeconds)
        p.smart.timeoutSeconds = min(10, max(1, p.smart.timeoutSeconds))
        return p
    }

    public func encoded() throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try enc.encode(self)
    }
}
