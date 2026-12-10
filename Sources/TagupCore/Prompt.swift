import Foundation

/// Plain-English text for the Touch ID dialog. macOS shows it as
/// "tagup is trying to <reason>." so the first line is a lowercase verb phrase.
public enum PromptText {

    /// Dialog body. macOS shows "tagup is trying to confirm Claude can <this>." and
    /// adds the final full stop itself. Headline first, risk second, details last,
    /// with a blank line between each group:
    ///
    ///   delete a folder
    ///
    ///   🔴 destructive command · asks every time
    ///
    ///   $ rm -rf …/scratchpad/junk
    ///
    ///   🤖 Recursively deletes the test folder. Can't be undone
    public static func reason(for d: Decision, tool: String, input: [String: Any],
                              cwd: String? = nil, page: String? = nil, request: String? = nil) -> String {
        var groups: [String] = []

        // 1. Headline: the AI's few words when it answered, else a short rules-based phrase.
        //    The judge reads untrusted text, so it only gets the headline where the rules'
        //    own phrase is vague (browser, desktop) or where it raised the stop itself;
        //    a precise "delete files" or "push to origin/main" is never replaced.
        let judged = d.classification.judged
        let vague = d.category == nil || d.category == .browser || d.category == .computerUse
        if let j = judged, !j.short.isEmpty, vague || (j.category != nil && j.category == d.category) {
            groups.append(j.short)
        } else {
            groups.append(headline(d, tool: tool, input: input, page: page, cwd: cwd))
        }

        // 2. How strict this stop is.
        groups.append(badge(for: d))

        // 3. The facts: the command or steps, where, and for pushes what ships.
        var details: [String] = []
        if let detail = detailLine(tool: tool, input: input, page: page, cwd: cwd),
           !groups[0].hasPrefix(detail.drop(while: { $0 != " " }).dropFirst()) {   // skip if it repeats the headline
            details.append(detail)
        }
        if d.classification.categories.contains(.gitPush),
           let cmd = str(input["command"]), let shipping = GitPreview.line(command: cmd, cwd: cwd) {
            details.append(shipping)
        }
        if let amount = Amount.line(for: d, tool: tool, input: input, cwd: cwd) {
            details.append(amount)
        }
        if d.classification.categories.contains(.offTask), let request {
            details.append("🎯 You asked: “\(Classifier.clip(request.split(whereSeparator: \.isNewline).joined(separator: " "), 80))”")
        }
        if judged == nil, let said = claudeSays(input) ?? batchSays(tool: tool, input: input) {
            details.append(said)
        }
        if !details.isEmpty { groups.append(details.joined(separator: "\n")) }

        // 4. The AI's read of the consequence: on red stops, or when it raised the risk.
        //    A routine yellow browse with nothing to flag stays short.
        if let j = judged, !j.summary.isEmpty, d.mode == .touchAlways || j.risk != .none {
            groups.append("🤖 " + j.summary)
        }

        var text = groups.joined(separator: "\n\n")
        while text.hasSuffix(".") { text.removeLast() }   // macOS adds its own
        return text
    }

    /// A short phrase that completes "confirm Claude can …", from the rules alone.
    static func headline(_ d: Decision, tool: String, input: [String: Any], page: String?, cwd: String? = nil) -> String {
        if let c = d.category, let h = quietHeadline(c, tool: tool, input: input) { return h }
        let rules = rulesHeadline(d, tool: tool, input: input, page: page)
        // A generic phrase loses to a specific quiet change ("share or open up access").
        let generic: Set = ["run a destructive command", "run a command", "change things on GitHub", "send a message"]
        if generic.contains(rules), let h = d.classification.categories.lazy
            .filter({ ActionCategory.quiet.contains($0) }).compactMap({ quietHeadline($0, tool: tool, input: input) }).first {
            return h
        }
        return rules
    }

    static func rulesHeadline(_ d: Decision, tool: String, input: [String: Any], page: String?) -> String {
        let cats = d.classification.categories
        if tool == "Bash" {
            let cmd = str(input["command"]) ?? ""
            if cats.contains(.gitPush) {
                let pos = GitPreview.positional(GitPreview.pushArgs(cmd) ?? [])
                guard pos.count == 2 else { return "push with git" }
                return pos[1] == "HEAD" ? "push the current branch to \(pos[0])" : "push to \(pos[0])/\(pos[1])"
            }
            if cats.contains(.destructiveShell) {
                if Classifier.matches(cmd, #"\b(rm|rmdir|unlink|shred)\b|find\b.*-delete|git\s+clean"#) { return "delete files" }
                if Classifier.matches(cmd, #"reset\s+--hard|push\b.*(-f\b|--force)"#) { return "rewrite git history" }
                if Classifier.matches(cmd, #"drop\s+(table|database)|truncate\s"#) { return "drop data" }
                if Classifier.generatedCodePatterns.contains(where: { Classifier.matches(cmd, $0) }) {
                    return "run code that isn't shown in the command"
                }
                return "run a destructive command"
            }
            if cats.contains(.deploy) {
                let tool = cmd.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? "a tool"
                return "deploy with \(tool)"
            }
            if cats.contains(.install) { return "install software" }
            if cats.contains(.sendMessage) { return "send a message" }
            if cats.contains(.githubWrite) { return "change things on GitHub" }
            if cats.contains(.money) { return "move money" }
            if cats.contains(.custom) { return "run “\(d.classification.customRule ?? "a rule")”" }
            return "run a command"
        }
        if cats.contains(.browser), let (_, action) = Classifier.mcpParts(tool) {
            guard let site = siteName(Classifier.browserNavigations(tool: tool, input: input).last ?? page) else {
                return describe(tool: tool, input: input)   // no page known: "see the page in Chrome"
            }
            let changes = Classifier.steps(action: action, input: input)
                .contains { Classifier.isBrowserChange(action: $0.0, input: $0.1) && !$0.0.contains("navigate") }
            if cats.contains(.money) { return changes ? "act on a payment page on \(site)" : "open a payment page on \(site)" }
            return changes ? "act on \(site)" : "browse \(site)"
        }
        return describe(tool: tool, input: input)
    }

    /// Headlines for the quiet-change categories, which say what is touched, not just how.
    static func quietHeadline(_ c: ActionCategory, tool: String, input: [String: Any]) -> String? {
        let file = Sensitive.toolPaths(tool: tool, input: input).first.map { ($0 as NSString).lastPathComponent }
        let writes = Sensitive.fileWriteTools.contains(tool)
        let cmd = str(input["command"]) ?? ""
        switch c {
        case .secrets:
            if let file { return writes ? "change a secrets file (\(file))" : "read a secrets file (\(file))" }
            return "read or use your secrets"
        case .claudeSetup:
            let own = "change \(Agent.current.displayName)'s own setup"
            return file.map { "\(own) (\($0))" } ?? own
        case .system:
            if let file, Classifier.matches(file, #"^\.(zsh|bash|profile|zlogin|inputrc)"#) { return "change your shell startup (\(file))" }
            if let file { return "change system settings (\(file))" }
            if Classifier.matches(cmd, #"\bcrontab\b"#) { return "change your scheduled jobs (crontab)" }
            if Classifier.matches(cmd, #"\blaunchctl\b|LaunchAgents|LaunchDaemons"#) { return "add something that runs at login" }
            if Classifier.matches(cmd, #"\.(zshrc|zshenv|zprofile|bashrc|bash_profile|profile)\b"#) { return "change your shell startup" }
            return "change system settings"
        case .outsideProject:
            return file.map { "change \($0) outside this project" } ?? "change files outside this project"
        case .database:
            return Classifier.matches(cmd, #"\b(migrat|db:|db\s+push|upgrade|downgrade)"#) ? "run a database migration" : "change a database"
        case .sharing:
            if Classifier.matches(cmd, #"ngrok|tunnel|funnel|0\.0\.0\.0|localtunnel"#) { return "open this Mac to the internet" }
            return "share or open up access"
        case .dataLeaving:
            if let url = Sensitive.matchesOf(cmd, #"https?://[^\s'"]+"#).first { return "send data to \(siteName(url) ?? "a server")" }
            if let host = Sensitive.matchesOf(cmd, #"[\w.-]+@[\w.-]+(?=:)|(?<=\s)[\w-]+(\.[\w-]+)+(?=:)"#).first { return "copy files to \(host)" }
            return "send data off this Mac"
        case .offTask:
            return nil   // keeps the headline of the action itself; the 🎯 line says why
        default:
            return nil
        }
    }

    /// The facts line: "$ rm -rf …/junk", "🧭 open canadalife.com, read the page (3 steps)",
    /// "🖱 click · checkout.html". Nil when the headline already says it all.
    static func detailLine(tool: String, input: [String: Any], page: String?, cwd: String? = nil) -> String? {
        if tool == "Bash" {
            return "$ " + Classifier.clip(shortenPaths(str(input["command"]) ?? ""), 80)
        }
        if let raw = Sensitive.toolPaths(tool: tool, input: input).first {
            let resolved = Sensitive.resolve(raw, cwd: cwd)
            let outside = Sensitive.fileWriteTools.contains(tool)
                && Sensitive.isOutside(resolved, root: Sensitive.projectRoot(cwd: cwd))
            return "📄 " + Classifier.clip(shortenPaths(resolved), 70) + (outside ? " · outside this project" : "")
        }
        guard let (server, action) = Classifier.mcpParts(tool) else { return nil }
        let s = server.lowercased(), a = action.lowercased()
        if Classifier.isBrowserTool(server: s, action: a) {
            if let steps = Classifier.batchSteps(action: a, input: input), !steps.isEmpty {
                let list = stepList(server: server, steps: steps)
                return "🧭 " + (list.isEmpty ? "several steps" : list) + " (\(steps.count) step\(steps.count == 1 ? "" : "s"))"
            }
            let what = browserPhrase(action: a, input: input) ?? "use the page"
            if a.contains("navigate") { return "🧭 \(what)" }
            let site = siteName(page).map { " · \($0)" } ?? ""
            let icon = what.hasPrefix("type") || a.contains("form") ? "⌨️" : "👆"
            return "\(icon) \(what)\(site)"
        }
        if Classifier.isDesktopTool(server: s, action: a) {
            return "🖥 " + describe(tool: tool, input: input)
        }
        return nil
    }

    /// "https://www.amazon.com/x" -> "amazon.com"; "file:///…/checkout.html" -> "checkout.html (local file)".
    static func siteName(_ url: String?) -> String? {
        guard let url, !url.isEmpty else { return nil }
        if url.hasPrefix("file://") {
            return (URL(string: url)?.lastPathComponent).map { "\($0) (local file)" } ?? "a local file"
        }
        let h = host(url)
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }

    private static let pathPattern = try! NSRegularExpression(pattern: #"(?<![\w.])(~?/[^\s'"]+)"#)

    /// Long absolute paths become "…/last/two"; the home folder becomes "~".
    static func shortenPaths(_ cmd: String) -> String {
        let home = NSHomeDirectory()
        var out = cmd.replacingOccurrences(of: home, with: "~")
        let ns = out as NSString
        for m in pathPattern.matches(in: out, range: NSRange(location: 0, length: ns.length)).reversed() {
            let path = ns.substring(with: m.range)
            let parts = path.split(separator: "/", omittingEmptySubsequences: true)
            guard path.count > 28, parts.count > 3 else { continue }
            out = (out as NSString).replacingCharacters(in: m.range, with: "…/" + parts.suffix(2).joined(separator: "/"))
        }
        return out
    }

    /// Claude's one-line description of the tool call, in quotes so it reads as
    /// Claude's claim, not tagup's. The command itself is always shown above it.
    static func claudeSays(_ input: [String: Any]) -> String? {
        // Bash calls carry `description`; browser and desktop actions carry `action_summary`.
        guard let s = str(input["description"]) ?? str(input["action_summary"]) else { return nil }
        let one = s.split(whereSeparator: \.isNewline).joined(separator: " ")
        return "💬 \(Agent.current.displayName): “\(Classifier.clip(one, 80))”"
    }

    /// Second line: how strict this stop is, in a few words.
    static func badge(for d: Decision) -> String {
        let cat = d.category.map { $0 == .custom ? (d.classification.customRule ?? "custom rule") : label($0) } ?? "stop"
        switch d.mode {
        case .touch:
            return "🟡 \(cat) · one touch covers \(duration(d.graceSeconds))"
        case .touchAlways, .deny, .allow:
            return "🔴 \(cat) · asks every time"
        }
    }

    static func label(_ c: ActionCategory) -> String {
        switch c {
        case .computerUse: return "desktop control"
        case .browser: return "browser"
        case .gitPush: return "git push"
        case .githubWrite: return "GitHub"
        case .destructiveShell: return "destructive command"
        case .deploy: return "deploy"
        case .install: return "install"
        case .sendMessage: return "message"
        case .money: return "money"
        case .secrets: return "secrets"
        case .outsideProject: return "outside the project"
        case .system: return "system settings"
        case .claudeSetup: return "\(Agent.current.displayName)'s own setup"
        case .database: return "database"
        case .accountData: return "your accounts' data"
        case .sharing: return "sharing"
        case .dataLeaving: return "data leaving your Mac"
        case .offTask: return "not what you asked"
        case .custom: return "custom rule"
        }
    }

    public static func duration(_ s: Int) -> String {
        if s <= 0 { return "this action" }
        if s % 3600 == 0 { return "\(s / 3600) h" }
        if s % 60 == 0 { return "\(s / 60) min" }
        return "\(s) s"
    }

    static func str(_ v: Any?) -> String? {
        if let s = v as? String, !s.isEmpty { return s }
        if let a = v as? [Any], !a.isEmpty { return a.map { "\($0)" }.joined(separator: ", ") }
        return nil
    }

    /// "com.apple.calculator" -> "Calculator"; names pass through unchanged.
    static func appName(_ s: String) -> String {
        s.split(separator: ",").map { part -> String in
            let t = part.trimmingCharacters(in: .whitespaces)
            guard !t.contains(" "), t.split(separator: ".").count >= 3, let last = t.split(separator: ".").last
            else { return t }
            return last.prefix(1).uppercased() + last.dropFirst()
        }.joined(separator: ", ")
    }

    static func host(_ url: String) -> String {
        URL(string: url)?.host ?? Classifier.clip(url, 40)
    }

    static func words(_ action: String) -> String {
        action.replacingOccurrences(of: "_", with: " ")
    }

    /// Claude's summaries of the steps in a batch: "💬 Claude: “Opens returns” → “Clicks Return item” (+2 more)".
    static func batchSays(tool: String, input: [String: Any]) -> String? {
        guard let (_, action) = Classifier.mcpParts(tool),
              let steps = Classifier.batchSteps(action: action.lowercased(), input: input) else { return nil }
        let said = steps.compactMap { str($0.1["action_summary"]) ?? str($0.1["description"]) }
        guard !said.isEmpty else { return nil }
        let shown = said.prefix(2).map { "“\(Classifier.clip($0, 60))”" }.joined(separator: " → ")
        return "💬 \(Agent.current.displayName): " + shown + (said.count > 2 ? " (+\(said.count - 2) more)" : "")
    }

    /// "open amazon.com, click, type": the distinct steps of a batch, at most three.
    /// Browser steps we can't name (waits, tab lookups) are left out: noise, not meaning.
    static func stepList(server: String, steps: [(String, [String: Any])]) -> String {
        let browser = Classifier.isBrowserTool(server: server.lowercased(), action: "browser_batch")
        var parts: [String] = []
        for (name, stepInput) in steps {
            let d = browser ? browserPhrase(action: name, input: stepInput)
                            : describe(tool: "mcp__\(server)__\(name)", input: stepInput)
            if let d, !parts.contains(d) { parts.append(d) }
        }
        return parts.prefix(3).joined(separator: ", ") + (parts.count > 3 ? ", …" : "")
    }

    /// "take 3 steps in Chrome: open amazon.com, click, type"
    static func describeBatch(server: String, steps: [(String, [String: Any])]) -> String {
        let s = server.lowercased()
        let place = Classifier.isBrowserTool(server: s, action: "browser_batch") ? Classifier.browserPlace(server: s) : ""
        let n = steps.count, list = stepList(server: server, steps: steps)
        return "take \(n) step\(n == 1 ? "" : "s")\(place)" + (list.isEmpty ? "" : ": \(list)")
    }

    /// What one browser action does, without saying where ("click", "open amazon.com").
    /// Nil when the action says nothing useful (a wait, a lookup).
    static func browserPhrase(action a: String, input: [String: Any]) -> String? {
        if a.contains("navigate"), let url = str(input["url"]) { return "open \(host(url))" }
        let act = (str(input["action"]) ?? "").lowercased()
        if a == "computer" || a.hasSuffix("computer") || !act.isEmpty {
            if act.contains("screenshot") || act.contains("zoom") { return "see the page" }
            if act.contains("scroll") { return "scroll" }
            if act.contains("click") || act.contains("drag") || act.contains("hover") { return "click" }
            if act.contains("type") || act.contains("key") { return "type" }
        }
        if a.contains("form") { return "fill in a form" }
        if a.contains("javascript") { return "run JavaScript" }
        if a.contains("read_page") || a.contains("page_text") || a.contains("find") { return "read the page" }
        if a.contains("tabs") { return "use your tabs" }
        if a.contains("upload") { return "upload a file" }
        return nil
    }

    /// "run “git push origin main”", "take a screenshot in Chrome", ...
    public static func describe(tool: String, input: [String: Any]) -> String {
        if tool == "Bash" {
            return "run “" + Classifier.clip(str(input["command"]) ?? "a shell command", 90) + "”"
        }
        if let raw = Sensitive.toolPaths(tool: tool, input: input).first {
            let name = (raw as NSString).lastPathComponent
            switch tool {
            case "Read", "NotebookRead": return "read \(name)"
            case "Write": return "write \(name)"
            case "Grep", "Glob": return "search \(Classifier.clip(shortenPaths(raw), 40))"
            default: return "edit \(name)"
            }
        }
        guard let (server, action) = Classifier.mcpParts(tool) else { return "use \(tool)" }
        let s = server.lowercased(), a = action.lowercased()
        if let steps = Classifier.batchSteps(action: a, input: input), !steps.isEmpty {
            return describeBatch(server: server, steps: steps)
        }
        let app = (str(input["app"]) ?? str(input["apps"])).map(appName)

        // Desktop control
        if Classifier.isDesktopTool(server: s, action: a) {
            let inApp = app.map { " in \(Classifier.clip($0, 30))" } ?? ""
            if a.contains("request_access") { return "get access to \(app.map { Classifier.clip($0, 40) } ?? "apps on your Mac")" }
            if a.contains("screenshot") || a.contains("zoom") { return "see your screen\(inApp)" }
            if a.contains("click") || a.contains("drag") || a.contains("scroll") { return "click and scroll\(inApp)" }
            if a.contains("type") || a.contains("key") { return "type on your Mac\(inApp)" }
            if a.contains("open_application") { return "open \(app ?? "an app")" }
            if a.contains("clipboard") { return "use your clipboard" }
            return "control your Mac\(inApp)"
        }

        // Browser
        if Classifier.isBrowserTool(server: s, action: a) {
            let place = Classifier.browserPlace(server: s)
            guard let phrase = browserPhrase(action: a, input: input) else {
                return s == "claude-in-chrome" ? "use Chrome" : "use the browser"
            }
            return phrase + place
        }

        // GitHub
        if s.contains("github") {
            let repo = str(input["repo"]).map { " in \($0)" } ?? ""
            return "\(words(action)) on GitHub\(repo)"
        }

        // Messages and invites
        if Classifier.matches(a, Classifier.sendActionPattern) {
            let who = str(input["to"]) ?? str(input["recipient"]) ?? str(input["recipients"])
                ?? str(input["channel"]) ?? str(input["attendees"])
            let subj = str(input["subject"]) ?? str(input["summary"]) ?? str(input["title"])
            var out = words(action)
            if let w = who { out += " to \(Classifier.clip(w, 40))" }
            if let t = subj { out += ": “\(Classifier.clip(t, 40))”" }
            return out
        }

        // Finance and everything else
        let serverName = server.count > 30 ? "a connector" : server
        let verb = words(action)
            .replacingOccurrences(of: "([a-z])([A-Z])", with: "$1 $2", options: .regularExpression)
            .lowercased()
        return "\(verb) in \(serverName.prefix(1).uppercased() + serverName.dropFirst())"
    }
}
