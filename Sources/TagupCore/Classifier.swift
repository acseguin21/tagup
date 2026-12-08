import Foundation

/// The outcome of looking at one tool call.
public struct Classification: Equatable {
    /// Every category the call falls into (a command can be both a push and destructive).
    public var categories: [ActionCategory]
    /// Name of the custom rule that matched, if any.
    public var customRule: String?
    /// The AI judge's read, when it ran (see Judge.swift).
    public var judged: JudgeResult?
    /// Short human description for the Touch ID prompt and the audit log.
    public var summary: String
}

/// The decision for one call once the policy is applied.
public struct Decision: Equatable {
    public var mode: Mode
    /// The category whose rule produced `mode` (the strictest one).
    public var category: ActionCategory?
    public var graceSeconds: Int
    public var classification: Classification
}

public enum Classifier {

    // MARK: Shell command patterns

    /// Compiled patterns, so a pattern used on every hook call is compiled once.
    private static let regexCache = NSCache<NSString, NSRegularExpression>()

    static func matches(_ s: String, _ pattern: String) -> Bool {
        let key = pattern as NSString
        let re: NSRegularExpression
        if let cached = regexCache.object(forKey: key) {
            re = cached
        } else {
            guard let made = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return false }
            regexCache.setObject(made, forKey: key)
            re = made
        }
        return re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }

    // MARK: Tool surfaces

    /// Claude in Chrome, the desktop app's browser pane, or a linked device's browser.
    public static func isBrowserTool(server s: String, action a: String) -> Bool {
        s == "claude-in-chrome" || s == "claude_browser" || (s == "remote-devices" && a.contains("browser"))
    }

    /// Computer use on this Mac or on a linked device.
    public static func isDesktopTool(server s: String, action a: String) -> Bool {
        s == "computer-use" || (s == "remote-devices" && a.hasPrefix("computer"))
    }

    /// How the dialog names the browser: " in Chrome", " in the browser".
    static func browserPlace(server s: String) -> String {
        s == "claude-in-chrome" ? " in Chrome" : " in the browser"
    }

    /// The steps of a call: each step of a batch, or the call itself (lowercased action).
    public static func steps(action: String, input: [String: Any]) -> [(String, [String: Any])] {
        let a = action.lowercased()
        return batchSteps(action: a, input: input) ?? [(a, input)]
    }

    /// Deliberately broad: any command naming both `git` and `push` (catches
    /// `git -C dir push`, `sh -c "git push"`). A false positive costs one Touch ID
    /// prompt; a false negative lets a push through unasked.
    public static func isGitPush(_ cmd: String) -> Bool {
        matches(cmd, #"\bgit\b"#) && matches(cmd, #"\bpush\b"#)
    }

    public static func isGitHubWrite(_ cmd: String) -> Bool {
        let seg = #"[^;&|\n]*"#
        return matches(cmd, #"\bgh\b"# + seg + #"\bpr\b"# + seg + #"\b(create|merge|close|edit|review)\b"#)
            || matches(cmd, #"\bgh\b"# + seg + #"\b(release\s+(create|delete|edit|upload)|repo\s+(create|delete|sync|edit|rename|archive))\b"#)
            || matches(cmd, #"\bgh\b"# + seg + #"\bissue\b"# + seg + #"\b(create|close|delete|edit|comment)\b"#)
            || matches(cmd, #"\bgh\b"# + seg + #"\bapi\b"# + seg + #"(-X|--method)\s*(POST|PUT|PATCH|DELETE)\b"#)
            || matches(cmd, #"\bgh\b"# + seg + #"\bapi\b"# + seg + #"\s(-f|-F|--field|--raw-field|--input)\s"#)
    }

    /// Shell commands that send a message: webhooks and mail APIs hit with curl,
    /// wget, httpie or a mail CLI.
    static let sendPatterns = [
        #"(curl|wget|http|https|xh)\b.*(hooks\.slack\.com|slack\.com/api/chat\.post|discord(app)?\.com/api/webhooks|webhook\.office\.com|outlook\.office\.com/webhook|api\.telegram\.org/bot.*/send|api\.twilio\.com/.*/Messages|api\.sendgrid\.com/v3/mail|api\.mailgun\.net/.*/messages|api\.postmarkapp\.com/email|api\.resend\.com/emails)"#,
        #"(^|[;&|]\s*)(sendmail|mail|mailx|mutt)\s"#,
        #"\bslack(-cli)?\s+(chat\s+)?send\b"#,
    ]

    static let destructivePatterns = [
        #"\brm\s+(-[a-z]*\s+)*-[a-z]*[rf]"#,                // rm -r / -f / -rf
        #"\bgit\b[^;&|\n]*\breset\b[^;&|\n]*--hard"#,
        #"\bgit\b[^;&|\n]*\bpush\b[^;&|\n]*(--force|--force-with-lease|\s-f\b|\s\+\S)"#,
        #"\bgit\b[^;&|\n]*\bclean\b[^;&|\n]*\s-[a-z]*f"#,
        #"\bgit\b[^;&|\n]*\bbranch\b[^;&|\n]*\s-D\b"#,
        #"\bgit\b[^;&|\n]*\b(checkout|restore)\b[^;&|\n]*\s(--\s|\.\s*$|--staged)"#,
        #"\bgit\b[^;&|\n]*\bfilter-(branch|repo)\b"#,
        #"\bsudo\b"#,
        #"\bdd\b[^;&|\n]*\bof="#,
        #"\bdiskutil\b[^;&|\n]*\b(erase\w*|partition\w*|zero\w*|secureErase|apfs\s+delete\w*)\b"#,
        #"\bmkfs\b"#, #"\bshred\b"#, #"\bsrm\b"#,
        #"\bchmod\s+(-R\s+)?[0-7]*7[0-7]{0,2}7\b"#,
        #"\b(drop|truncate)\s+(table|database|schema)\b"#,
        #"\bdelete\s+from\b"#,
        #"\bkillall\b"#, #"\bpkill\b"#,
        #"\blaunchctl\s+(unload|bootout|remove|disable)\b"#,
        #"\bcsrutil\b"#, #"\bspctl\s+--master-disable"#, #"\btmutil\s+(delete|disable)"#,
        #"\bfind\b[^;&|\n]*\s-delete\b"#,
        #"\bxargs\b[^;&|\n]*\brm\b"#,
        #">\s*/dev/(disk|rdisk)"#,
    ] + generatedCodePatterns

    /// Code a shell or interpreter runs without it appearing in the command itself:
    /// anything piped into a shell (`base64 -d | sh`), a shell reading a process
    /// substitution, `eval` of a command substitution, or code piped into an interpreter.
    static let generatedCodePatterns = [
        #"(?<![|>])\|(?![|&])\s*(sudo\s+)?(env\s+)?(/[\w/.-]*/)?(ba|z|da|fi|k)?sh\b"#,
        #"\b(ba|z|da|fi|k)?sh\s+(-\w+\s+)*<\("#,
        #"(^|[;&|(]\s*)(source|\.)\s+<\("#,
        #"\beval\s+["']?(\$\(|`)"#,
        #"(?<![|>])\|(?![|&])\s*(sudo\s+)?(python3?|node|perl|ruby|php|osascript)(\s+-)?\s*($|[;&|)\n])"#,
    ]

    static let deployPatterns = [
        #"\bterraform\b[^;&|\n]*\b(apply|destroy|import|state\s+(rm|mv|push))\b"#,
        #"\btofu\b[^;&|\n]*\b(apply|destroy)\b"#,
        #"\bpulumi\b[^;&|\n]*\b(up|destroy)\b"#,
        #"\bkubectl\b[^;&|\n]*\b(apply|delete|replace|patch|scale|rollout|create|edit|drain|cordon|set)\b"#,
        #"\bhelm\b[^;&|\n]*\b(install|upgrade|uninstall|rollback|delete)\b"#,
        #"\baws\b\s+\S+\s+[^;&|\n]*\b(create|delete|put|update|terminate|run|start|stop|deploy|modify|attach|detach|remove|rm|cp|mv|sync|invoke)\b"#,
        #"\bgcloud\b[^;&|\n]*\b(deploy|create|delete|update|set|add-iam-policy-binding|remove-iam-policy-binding)\b"#,
        #"\baz\b\s+[^;&|\n]*\b(create|delete|update|deploy|set|start|stop|restart)\b"#,
        #"\b(npm|pnpm|yarn)\s+publish\b"#, #"\bcargo\s+publish\b"#, #"\btwine\s+upload\b"#,
        #"\bgem\s+push\b"#, #"\bdocker\s+push\b"#, #"\bpod\s+trunk\s+push\b"#,
        #"\bvercel\b[^;&|\n]*(--prod|\bdeploy\b)"#, #"\bnetlify\b[^;&|\n]*\bdeploy\b"#,
        #"\b(fly|flyctl)\s+deploy\b"#, #"\bfirebase\b[^;&|\n]*\bdeploy\b"#,
        #"\bheroku\b[^;&|\n]*\b(deploy|releases:rollback|ps:scale|config:set)\b"#,
        #"\bwrangler\b[^;&|\n]*\b(deploy|publish)\b"#,
        #"\bansible-playbook\b"#,
    ]

    static let installPatterns = [
        #"\bbrew\s+(install|reinstall|upgrade|uninstall|tap|services\s+start)\b"#,
        #"\b(npm|pnpm)\s+(i|install|add)\b[^;&|\n]*(\s-g\b|--global)"#,
        #"\byarn\s+global\s+add\b"#,
        #"\bpip3?\s+install\b"#, #"\bpython3?\s+-m\s+pip\s+install\b"#, #"\bpipx\s+install\b"#,
        #"\buv\s+(tool|pip)\s+install\b"#,
        #"\bgem\s+install\b"#, #"\bcargo\s+install\b"#, #"\bgo\s+install\b"#,
        #"\b(curl|wget)\b[^|;&\n]*\|\s*(sudo\s+)?(ba|z|da|fi)?sh\b"#,
        #"\b(curl|wget)\b[^|;&\n]*\|\s*(sudo\s+)?python3?\b"#,
        #"\bsoftwareupdate\b[^;&|\n]*\s(-i|--install)\b"#,
        #"\binstaller\s+-pkg\b"#,
        #"\bhdiutil\s+attach\b"#,
        #"\bmas\s+install\b"#,
    ]

    // MARK: Tool name patterns

    /// Splits "mcp__server__action" into (server, action).
    public static func mcpParts(_ tool: String) -> (server: String, action: String)? {
        let parts = tool.components(separatedBy: "__")
        guard parts.count >= 3, parts[0] == "mcp" else { return nil }
        return (parts[1], parts[2...].joined(separator: "__"))
    }

    static let githubWriteActions = [
        "push", "create_or_update_file", "delete_file", "merge", "create_branch",
        "create_pull_request", "update_pull_request", "create_repository", "fork_repository",
        "create_issue", "update_issue", "add_issue_comment", "create_release",
    ]

    /// Action names that send something to other people. Claude.ai connectors use
    /// opaque server ids, so this looks at the action name, not the server.
    static let sendActionPattern =
        #"^(send|reply|forward|post|chat_post|send_message|send_email|reply_all|create_event|update_event|delete_event|respond_to_event|invite|share|share_file|schedule_message|publish)(_|$)"#

    static let financeServers =
        #"(monarch|ynab|plaid|stripe|quickbooks|xero|paypal|venmo|wise|mercury|brex|ramp|robinhood|schwab|fidelity|vanguard|coinbase|kraken|alpaca|plaid|bank)"#

    /// Finance tool actions that only read.
    static let readOnlyActionPattern =
        #"^(get|list|search|find|read|preview|fetch|query|describe|lookup|show|view|check|report|download|export)"#

    // MARK: Classify

    /// Pages where a click can spend, refund or move money.
    static let moneyPagePattern =
        #"(checkout|/pay(ment)?s?([/?#]|$)|billing|refund|/returns?([/?#]|$)|/spr/returns|/cart([/?#]|$)|place.?order|subscri|wallet|transfer|donat|paypal\.com|venmo\.com|cash\.app)"#

    /// Claude's own description of a browser action that spends, refunds or moves money.
    static let moneyActionPattern =
        #"\b(refund|(start (a |the )?)?returns? (request|this|that|the|an? |or |items?|order)|checkout|check out|place (the |your |an? )?order|buy|purchase|pay|payment|subscribe|cancel (the |my |your )?(subscription|order)|transfer|donate|tip)\b"#

    /// A browser call that changes something (not a screenshot, scroll or read).
    static func isBrowserChange(action a: String, input: [String: Any]) -> Bool {
        if a.contains("navigate") || a.contains("form") || a.contains("javascript") || a.contains("upload") { return true }
        let act = (input["action"] as? String ?? "").lowercased()
        return ["click", "type", "key", "drag"].contains { act.contains($0) }
    }

    /// Browser actions on checkout, payment, refund or return pages count as money.
    /// Signals: the URL being opened, the last page Claude opened in this session,
    /// and Claude's own summary of the action. Best effort: a page reached by
    /// clicking a link isn't seen, so use browser=touch-always for full coverage.
    static func isBrowserMoney(action a: String, input: [String: Any], lastPage: String?) -> Bool {
        guard isBrowserChange(action: a, input: input) else { return false }
        if let url = input["url"] as? String, matches(url, moneyPagePattern) { return true }
        if !a.contains("navigate"), let last = lastPage, matches(last, moneyPagePattern) { return true }
        let said = [input["action_summary"], input["description"], input["text"]]
            .compactMap { $0 as? String }.joined(separator: " ")
        return matches(said, moneyActionPattern)
    }

    /// The steps inside a batch call (browser_batch, computer_batch), as
    /// (action name, input). Items look like {"name": "navigate", "input": {...}}
    /// or are themselves the input of a `computer` step. nil if not a batch.
    public static func batchSteps(action a: String, input: [String: Any]) -> [(String, [String: Any])]? {
        guard a.hasSuffix("batch"), let items = input["actions"] as? [[String: Any]] else { return nil }
        return items.map { item in
            if let name = item["name"] as? String { return (name.lowercased(), item["input"] as? [String: Any] ?? [:]) }
            return ("computer", item)
        }
    }

    /// URLs a browser call opens, including inside a batch.
    public static func browserNavigations(tool: String, input: [String: Any]) -> [String] {
        guard let (_, action) = mcpParts(tool) else { return [] }
        return steps(action: action, input: input).compactMap { $0.0.contains("navigate") ? $0.1["url"] as? String : nil }
    }

    /// `cwd` is where Claude is working; it decides what "outside the project" means.
    public static func classify(tool: String, input: [String: Any], policy: Policy,
                                lastPage: String? = nil, cwd: String? = nil) -> Classification {
        var cats: [ActionCategory] = []
        var customName: String?
        let command = input["command"] as? String ?? ""

        // Custom rules first (and in addition to built-in categories).
        for rule in policy.customRules {
            guard matches(tool, rule.tool) else { continue }
            if let pattern = rule.command, !matches(command, pattern) { continue }
            cats.append(.custom)
            customName = rule.name
            break
        }

        if tool == "Bash" {
            if isGitPush(command) { cats.append(.gitPush) }
            if isGitHubWrite(command) { cats.append(.githubWrite) }
            if destructivePatterns.contains(where: { matches(command, $0) }) { cats.append(.destructiveShell) }
            if deployPatterns.contains(where: { matches(command, $0) }) { cats.append(.deploy) }
            if installPatterns.contains(where: { matches(command, $0) }) { cats.append(.install) }
            if sendPatterns.contains(where: { matches(command, $0) }) { cats.append(.sendMessage) }
            cats += Sensitive.shellCategories(command, cwd: cwd)
        } else if let (server, action) = mcpParts(tool) {
            let s = server.lowercased(), a = action.lowercased()
            if isDesktopTool(server: s, action: a) {
                cats.append(.computerUse)
            } else if isBrowserTool(server: s, action: a) {
                cats.append(.browser)
                // Judge every step of a batch, tracking the page as it navigates.
                var page = lastPage
                for (step, stepInput) in steps(action: a, input: input) {
                    if isBrowserMoney(action: step, input: stepInput, lastPage: page) { cats.append(.money); break }
                    if step.contains("navigate"), let url = stepInput["url"] as? String { page = url }
                }
            } else if s.contains("github") {
                if githubWriteActions.contains(where: { a.contains($0) }) { cats.append(.githubWrite) }
            } else if matches(s, financeServers) {
                if !matches(a, readOnlyActionPattern) { cats.append(.money) }
            }
            if matches(a, sendActionPattern) && !cats.contains(.money) { cats.append(.sendMessage) }
            if cats.contains(.browser), steps(action: a, input: input).contains(where: { $0.0.contains("upload") }) {
                cats.append(.dataLeaving)
            }
            cats += Sensitive.connectorCategories(server: s, action: a, input: input, already: cats)
        } else {
            cats += Sensitive.fileToolCategories(tool: tool, input: input, cwd: cwd)
        }
        var seen = Set<ActionCategory>()
        cats = cats.filter { seen.insert($0).inserted }

        return Classification(categories: cats, customRule: customName, judged: nil,
                              summary: summarize(tool: tool, input: input, command: command))
    }

    /// Picks the strictest rule among the matched categories.
    public static func decide(tool: String, input: [String: Any], policy: Policy,
                              lastPage: String? = nil, cwd: String? = nil) -> Decision {
        decide(classification: classify(tool: tool, input: input, policy: policy, lastPage: lastPage, cwd: cwd), policy: policy)
    }

    /// Applies the policy to an existing classification (used again after the AI judge adds a category).
    public static func decide(classification cls: Classification, policy: Policy) -> Decision {
        var best = Decision(mode: .allow, category: nil, graceSeconds: 0, classification: cls)
        for c in cls.categories {
            let rule: CategoryRule
            if c == .custom, let r = policy.customRules.first(where: { $0.name == cls.customRule }) {
                rule = CategoryRule(r.mode, graceSeconds: r.graceSeconds)
            } else {
                rule = policy.rule(for: c)
            }
            if best.category == nil || rule.mode > best.mode {
                best = Decision(mode: rule.mode, category: c,
                                graceSeconds: policy.grace(for: rule), classification: cls)
            } else if rule.mode == best.mode, rule.mode == .touch {
                // Same mode: the shorter grace window wins.
                best.graceSeconds = min(best.graceSeconds, policy.grace(for: rule))
            }
        }
        return best
    }

    // MARK: Summary

    public static func clip(_ s: String, _ n: Int) -> String {
        let one = s.replacingOccurrences(of: "\n", with: " ⏎ ")
        return one.count > n ? String(one.prefix(n - 1)) + "…" : one
    }

    public static func summarize(tool: String, input: [String: Any], command: String) -> String {
        if tool == "Bash" { return "run: " + clip(command, 110) }
        if let path = Sensitive.toolPaths(tool: tool, input: input).first {
            return "\(tool.lowercased()): " + clip(path.replacingOccurrences(of: NSHomeDirectory(), with: "~"), 100)
        }
        guard let (server, action) = mcpParts(tool) else { return tool }
        let what = action.replacingOccurrences(of: "_", with: " ")
        // A few input fields that say who or what is affected, when present.
        let keys = ["to", "recipient", "recipients", "channel", "url", "app", "repo", "owner",
                    "branch", "title", "subject", "summary", "path", "amount", "text", "action"]
        var bits: [String] = []
        for k in keys {
            if let v = input[k] {
                let s = (v as? String) ?? ((v as? [Any])?.map { "\($0)" }.joined(separator: ", ")) ?? "\(v)"
                if !s.isEmpty { bits.append("\(k): \(clip(s, 40))") }
            }
            if bits.count == 2 { break }
        }
        let serverName = server.count > 30 ? "connector" : server
        return clip("\(serverName) → \(what)" + (bits.isEmpty ? "" : " (\(bits.joined(separator: "; ")))"), 120)
    }
}
