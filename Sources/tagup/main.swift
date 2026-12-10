// tagup: Touch ID approval for Claude Code. You choose the kinds of action
// that need your fingerprint; the hook enforces it.
//
// As a Claude Code PreToolUse hook (`tagup hook`):
//   exit 0 -> no decision; Claude Code's normal permission flow continues
//   exit 2 -> block; stderr is shown to Claude
// It never returns "allow", so it can only add a stop, never skip one.

#if canImport(TagupCore)
import TagupCore
#endif
import Foundation

let version = "0.8.1"
let installedBinary = "/usr/local/libexec/tagup.app/Contents/MacOS/tagup"

// MARK: - Tamper guards (before anything else)

// A signal-killed hook counts as a non-blocking error in Claude Code, so turn
// catchable termination signals into a block.
for sig in [SIGTERM, SIGINT, SIGHUP, SIGQUIT, SIGPIPE, SIGALRM] {
    signal(sig) { _ in
        let msg = "tagup: interrupted; blocking to be safe\n"
        msg.withCString { _ = write(2, $0, strlen($0)) }
        _exit(2)
    }
}

// Release builds use the hardened runtime, so dyld ignores DYLD_* variables.
// If any are present anyway, someone is trying to inject code: refuse.
if ProcessInfo.processInfo.environment.keys.contains(where: { $0.hasPrefix("DYLD_") }) {
    FileHandle.standardError.write(Data(
        "tagup: DYLD_* environment variables present (possible code injection); blocking\n".utf8))
    exit(2)
}

// MARK: - Helpers

func err(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }

/// The reason `tagup test` and the menu bar's test button show.
let testPromptReason = "show you what a stop looks like\n\nThis is a test. Nothing will run."

func block(_ msg: String) -> Never {
    err("tagup: " + msg)
    exit(2)  // fail closed
}

func usage() {
    print("""
    tagup \(version): Touch ID approval for Claude Code.

    USAGE
      tagup configure              walk through where Claude should stop (Touch ID + admin)
      tagup configure --preset relaxed|balanced|strict [--set CATEGORY=MODE ...] [--grace N]
                      [--smart on|off] [--smart-timeout N] [--yes]
      tagup smart-key              save an Anthropic API key for the AI check in your login keychain
      tagup menubar                the menu bar app: recent stops and a settings window
      tagup policy                 show the policy in effect
      tagup status                 what's installed, any warnings, and when the hook last ran
      tagup log [-n N] [--system]  recent decisions (--system: from the macOS unified log)
      tagup check                  is Touch ID usable right now?
      tagup test                   show one Touch ID prompt
      tagup classify               read a hook event on stdin, print the decision (no prompt)
      tagup hook [--agent codex]   run as a Claude Code (or Codex) PreToolUse hook (reads stdin)

    MODES      allow | touch | touch-always | deny
    CATEGORIES \(ActionCategory.allCases.filter { $0 != .custom }.map(\.rawValue).joined(separator: ", "))
    """)
}

func readHookEvent() -> (tool: String, input: [String: Any], session: String?, cwd: String?, transcript: String?) {
    let data = FileHandle.standardInput.readDataToEndOfFile()
    guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let tool = obj["tool_name"] as? String
    else { block("could not read the hook input; blocking to be safe") }
    return (tool, obj["tool_input"] as? [String: Any] ?? [:], obj["session_id"] as? String, obj["cwd"] as? String,
            obj["transcript_path"] as? String)
}

func describeSource(_ s: Policy.Source) -> String {
    switch s {
    case .system: return "system policy (\(Policy.systemPath))"
    case .user: return "user policy (\(Policy.userPath))"
    case .builtIn(let why): return "built-in default: \(why)"
    }
}

// MARK: - hook

func runHook(classifyOnly: Bool) -> Never {
    if !classifyOnly { HookCheck.recordRun(Agent.current) }
    let ev = readHookEvent()
    let (policy, source) = Policy.load()
    if case .builtIn(let why) = source, why.contains("unreadable") { Audit.tamper(why) }

    // The last page only matters to browser calls; skip the file read for everything else.
    let isBrowser = Classifier.mcpParts(ev.tool).map {
        Classifier.isBrowserTool(server: $0.0.lowercased(), action: $0.1.lowercased())
    } ?? false
    let page = isBrowser ? PageMemory.last(session: ev.session) : nil
    var d = Classifier.decide(tool: ev.tool, input: ev.input, policy: policy, lastPage: page, cwd: ev.cwd)
    // Remember where the browser is going, so later clicks there are judged by the page.
    if !classifyOnly, let url = Classifier.browserNavigations(tool: ev.tool, input: ev.input).last {
        PageMemory.remember(session: ev.session, url: url)
    }

    func graceKey(_ d: Decision) -> String {
        d.category == .custom ? "custom:\(d.classification.customRule ?? "")" : (d.category?.rawValue ?? "-")
    }
    func willPrompt(_ d: Decision) -> Bool {
        d.mode == .touchAlways
            || (d.mode == .touch && !Grace.isFresh(session: ev.session, key: graceKey(d), seconds: d.graceSeconds))
    }

    // Optional AI judge: stricter only. It may add a category (so a stop) and the
    // dialog's one-liner; it never removes a stop. Denied actions skip it.
    // The user's latest request, so the judge can tell when Claude has gone off task.
    var judgeNote: String?
    var request: String?
    if policy.smart.enabled, d.mode != .deny, !d.classification.categories.isEmpty {
        request = Transcript.lastUserRequest(path: ev.transcript)
    }
    if policy.smart.enabled, d.mode != .deny,
       Judge.shouldJudge(d, tool: ev.tool, input: ev.input, willPrompt: willPrompt(d), hasRequest: request != nil) {
        if let j = Judge.run(tool: ev.tool, input: ev.input, page: page, request: request, config: policy.smart) {
            var cls = d.classification
            cls.judged = j
            if let c = j.category, !cls.categories.contains(c) { cls.categories.append(c) }
            if j.offTask, request != nil, !cls.categories.contains(.offTask) { cls.categories.append(.offTask) }
            d = Classifier.decide(classification: cls, policy: policy)
            judgeNote = "judge: \(j.risk.rawValue)\(j.offTask ? " · off task" : "") · \(j.short)"
        } else {
            judgeNote = Judge.apiKey() == nil ? "judge: no API key" : "judge: no answer, rules only"
        }
    }
    let summary = d.classification.summary
    func reasonText() -> String {
        "confirm \(Agent.current.displayName) can " + PromptText.reason(for: d, tool: ev.tool, input: ev.input, cwd: ev.cwd, page: page,
                                                  request: request)
    }

    if classifyOnly {
        // Testing aid. Exits 2 so it can never approve anything.
        let cats = d.classification.categories.map(\.rawValue).joined(separator: ",")
        let prompt = reasonText().replacingOccurrences(of: "\n\n", with: "  ⏐  ").replacingOccurrences(of: "\n", with: "  ⏐  ")
        print("\(d.mode.rawValue)\t\(d.category?.rawValue ?? "-")\t[\(cats)]\tgrace=\(d.graceSeconds)\t\(summary)\n    prompt: \(prompt)")
        if let judgeNote { print("    \(judgeNote)") }
        exit(2)
    }

    func log(_ outcome: String, _ detail: String? = nil) {
        let parts = [detail, judgeNote].compactMap { $0 }
        Audit.record(outcome: outcome, mode: d.mode, category: d.category, tool: ev.tool,
                     summary: summary, session: ev.session, detail: parts.isEmpty ? nil : parts.joined(separator: "; "),
                     judged: d.classification.judged?.short)
    }

    switch d.mode {
    case .allow:
        if d.category != nil { log("allowed-by-policy") }
        exit(0)
    case .deny:
        log("blocked-by-policy")
        block("your tagup policy never allows this (\(d.category?.rawValue ?? "-")): \(summary). "
            + "Don't retry or work around it; tell the user what you wanted to do.")
    case .touch, .touchAlways:
        let key = graceKey(d)
        if !willPrompt(d) {
            log("grace")
            exit(0)
        }
        // Lets the menu bar icon pulse while the prompt is up. Carries no details.
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name(Identity.id + ".prompting"), object: nil, userInfo: nil, deliverImmediately: true)
        switch TouchID.ask(reason: reasonText(), allowPassword: policy.allowPasswordFallback,
                           timeout: policy.promptTimeoutSeconds) {
        case .approved:
            log("approved")
            if d.mode == .touch { Grace.remember(session: ev.session, key: key, seconds: d.graceSeconds) }
            // A touch for a stricter stop also covers the looser categories in the same call
            // (approving a checkout click starts the browser's grace window too).
            for c in d.classification.categories where c != d.category && c != .custom {
                let r = policy.rule(for: c)
                if r.mode == .touch { Grace.remember(session: ev.session, key: c.rawValue, seconds: policy.grace(for: r)) }
            }
            exit(0)
        case .denied(let why):
            log("denied", why)
            block("the user did not approve this with Touch ID (\(why)). Action: \(summary). "
                + "Don't retry or look for another way to do it; tell the user and wait.")
        case .timedOut:
            log("timed-out")
            block("no Touch ID answer within \(policy.promptTimeoutSeconds) s. Action: \(summary). "
                + "Don't retry; tell the user you're waiting for their approval.")
        case .unavailable(let why):
            log("unavailable", why)
            block("Touch ID isn't available (\(why)), so this can't be approved. Action: \(summary).")
        }
    }
}

// MARK: - AI check key

/// Saves the AI check's API key in the login keychain.
/// Paste it at the prompt (not echoed) or pipe it in.
func smartKey() -> Never {
    var key: String
    if isatty(0) != 0 {
        guard let p = getpass("Anthropic API key (input hidden): ") else { exit(1) }
        key = String(cString: p)
    } else {
        key = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
    }
    do { try Judge.saveKey(key) } catch { err("\(error.localizedDescription)"); exit(1) }
    print("Saved in your login keychain. Turn the AI check on with: tagup configure --smart on")
    exit(0)
}

// MARK: - policy / status / log

func printPolicy(_ p: Policy, _ source: Policy.Source) {
    print("Policy: \(describeSource(source))")
    if let preset = p.preset { print("Preset: \(preset)") }
    print("Grace window: \(p.defaultGraceSeconds) s   Prompt timeout: \(p.promptTimeoutSeconds) s   "
        + "Password fallback: \(p.allowPasswordFallback ? "ON (weaker)" : "off")")
    print("AI check: " + (p.smart.enabled
        ? "on (\(p.smart.model), \(p.smart.timeoutSeconds) s cap, \(Judge.apiKey() == nil ? "NO API KEY: run tagup smart-key" : "key found"))"
        : "off"))
    print("")
    for c in ActionCategory.allCases where c != .custom {
        let r = p.rule(for: c)
        let g = r.mode == .touch ? " (\(p.grace(for: r)) s)" : ""
        print("  \(c.rawValue.padding(toLength: 18, withPad: " ", startingAt: 0)) "
            + "\(r.mode.rawValue.padding(toLength: 22, withPad: " ", startingAt: 0))\(g)  \(c.plain)")
    }
    for r in p.customRules {
        print("  custom: \(r.name) -> \(r.mode.rawValue)  tool=/\(r.tool)/\(r.command.map { " command=/\($0)/" } ?? "")")
    }
}

func shell(_ args: [String]) -> (Int32, String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: args[0])
    p.arguments = Array(args.dropFirst())
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = pipe
    do { try p.run() } catch { return (-1, "\(error)") }
    let out = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, String(decoding: out, as: UTF8.self))
}

func ago(_ date: Date) -> String {
    if Date().timeIntervalSince(date) < 60 { return "within the last minute" }
    let f = RelativeDateTimeFormatter()
    f.unitsStyle = .full
    return f.localizedString(for: date, relativeTo: Date())
}

func status() {
    let fm = FileManager.default
    print("tagup \(version)\n")

    func ownerRoot(_ path: String) -> Bool {
        ((try? fm.attributesOfItem(atPath: path))?[.ownerAccountID] as? NSNumber)?.intValue == 0
    }
    func row(_ label: String, _ value: String) {
        print(label.padding(toLength: 17, withPad: " ", startingAt: 0) + value)
    }
    var signing = "not installed"
    if fm.fileExists(atPath: installedBinary) {
        let (_, out) = shell(["/usr/bin/codesign", "-dv", installedBinary])
        signing = out.contains("runtime") ? "hardened runtime" : "NOT hardened"
        signing += ownerRoot(installedBinary) ? ", root-owned" : ", NOT root-owned"
    }
    row("Gate binary", "\(installedBinary): \(signing)")

    let claude = HookCheck.claudeVersion()
    let check = HookCheck.current(claudeVersion: claude)
    switch check.install {
    case .managed:
        row("Claude Code hook", "in managed settings"
            + (ownerRoot(HookCheck.managedSettingsPath) ? ", root-owned" : ", NOT root-owned")
            + (check.failsClosed ? ", blocks if the hook fails" : ""))
    case .userSettings:
        row("Claude Code hook", "in your user settings only (\(HookCheck.userSettingsPath))")
    case .missing:
        row("Claude Code hook", "not installed. Run ./install.sh")
    }
    row("Last hook run", HookCheck.lastRun().map(ago) ?? "not yet")
    row("Claude Code", claude.flatMap(HookCheck.version(from:)) ?? "no claude command found")

    // Codex: shown once it's installed or tagup's hook is set up for it.
    let codexVersion = CodexHookCheck.codexVersion()
    let codex = CodexHookCheck.current()
    if codex.isInstalled || codexVersion != nil {
        switch codex.install {
        case .managed:
            row("Codex hook", "in \(CodexHookCheck.requirementsPath)"
                + (ownerRoot(CodexHookCheck.requirementsPath) ? ", root-owned" : ", NOT root-owned")
                + (codex.hooksPinned ? ", hooks pinned on" : "")
                + ", lets the action through if the hook fails")
        case .userHooks:
            row("Codex hook", "in your hooks only (\(CodexHookCheck.userHooksPath))")
        case .missing:
            row("Codex hook", "not installed. Run ./install.sh --codex")
        }
        if codex.isInstalled { row("Last Codex run", HookCheck.lastRun(.codex).map(ago) ?? "not yet") }
        row("Codex", codexVersion.flatMap(HookCheck.version(from:)) ?? "no codex command found")
    }

    let (ok, why) = TouchID.available()
    row("Touch ID", ok ? "available" : "NOT available (\(why ?? "?"))")
    var warnings = check.warnings
    if codex.install == .managed, !ownerRoot(CodexHookCheck.requirementsPath) {
        warnings.append("\(CodexHookCheck.requirementsPath) isn't owned by root, so it can be edited "
            + "without your admin password. Run ./install.sh --codex again.")
    }
    warnings += codex.warnings
    if !warnings.isEmpty {
        print("\nWarnings")
        for w in warnings { print("  - \(w)") }
    }
    print("")
    let (p, src) = Policy.load()
    printPolicy(p, src)
    print("")
    print("Coverage: Claude Code (terminal, desktop Code tab, IDE extensions) per action.")
    print("          Not covered: desktop app chat, Cowork, the Chrome extension side panel.")
    if codex.isInstalled {
        print("          Codex: shell, apply_patch and MCP tools. Not covered: web search and other hosted tools.")
    }
    let recent = Audit.recent(5)
    if !recent.isEmpty {
        print("\nLast decisions:")
        for e in recent { print("  \(e.time.prefix(19))  \(e.outcome.padding(toLength: 17, withPad: " ", startingAt: 0)) \(e.summary)") }
    }
}

func showLog(_ args: [String]) {
    if args.contains("--system") {
        let (_, out) = shell(["/usr/bin/log", "show", "--last", "7d", "--style", "compact",
                              "--predicate", "subsystem == \"\(Audit.subsystem)\""])
        print(out)
        return
    }
    var n = 30
    if let i = args.firstIndex(of: "-n"), i + 1 < args.count, let v = Int(args[i + 1]) { n = v }
    let entries = Audit.recent(n)
    if entries.isEmpty { print("No decisions recorded yet (\(Audit.file.path))."); return }
    for e in entries {
        print("\(e.time.prefix(19).replacingOccurrences(of: "T", with: " "))  "
            + "\(e.outcome.padding(toLength: 17, withPad: " ", startingAt: 0)) "
            + "\((e.category ?? "-").padding(toLength: 17, withPad: " ", startingAt: 0)) \(e.summary)"
            + (e.detail.map { "  [\($0)]" } ?? ""))
    }
}

// MARK: - configure

func ask(_ q: String) -> String {
    print(q, terminator: " ")
    return (readLine() ?? "").trimmingCharacters(in: .whitespaces)
}

func parseMode(_ s: String) -> Mode? {
    switch s.lowercased() {
    case "a", "allow": return .allow
    case "t", "touch": return .touch
    case "e", "always", "touch-always": return .touchAlways
    case "d", "deny": return .deny
    default: return nil
    }
}

func configure(_ args: [String]) {
    var (policy, _) = Policy.load()
    var toUser = args.contains("--user")
    if !toUser && !FileManager.default.fileExists(atPath: installedBinary) { toUser = true }
    let yes = args.contains("--yes")
    var nonInteractive = false

    var i = 0
    while i < args.count {
        let a = args[i]
        func next() -> String {
            i += 1
            guard i < args.count else { err("\(a) needs a value"); exit(1) }
            return args[i]
        }
        switch a {
        case "--preset":
            guard let p = Preset(rawValue: next()) else { err("presets: relaxed, balanced, strict"); exit(1) }
            policy = policy.switching(to: p)
            nonInteractive = true
        case "--set":
            let kv = next().split(separator: "=", maxSplits: 1).map(String.init)
            guard kv.count == 2, let c = ActionCategory(rawValue: kv[0]), c != .custom, let m = parseMode(kv[1]) else {
                err("--set needs CATEGORY=MODE, e.g. money=touch-always"); exit(1)
            }
            policy.categories[c.rawValue] = CategoryRule(m, graceSeconds: policy.categories[c.rawValue]?.graceSeconds)
            policy.preset = nil
            nonInteractive = true
        case "--grace":
            guard let n = Int(next()), n >= 0 else { err("--grace needs seconds"); exit(1) }
            policy.defaultGraceSeconds = n
            nonInteractive = true
        case "--smart":
            switch next() {
            case "on": policy.smart.enabled = true
            case "off": policy.smart.enabled = false
            default: err("--smart needs on or off"); exit(1)
            }
            nonInteractive = true
        case "--smart-timeout":
            guard let n = Int(next()), (1...10).contains(n) else { err("--smart-timeout needs 1-10 seconds"); exit(1) }
            policy.smart.timeoutSeconds = n
            nonInteractive = true
        case "--allow-password": policy.allowPasswordFallback = true; nonInteractive = true
        case "--no-allow-password": policy.allowPasswordFallback = false; nonInteractive = true
        case "--user", "--yes": break
        default: err("unknown option \(a)"); exit(1)
        }
        i += 1
    }

    if !nonInteractive {
        print("""
        Which actions should need your fingerprint?

        Pick a starting point:
          1) relaxed   \(Preset.relaxed.plain)
          2) balanced  \(Preset.balanced.plain)
          3) strict    \(Preset.strict.plain)
          4) keep my current settings
        """)
        switch ask("Choice [2]:") {
        case "1": policy = Policy.preset(.relaxed)
        case "3": policy = Policy.preset(.strict)
        case "4": break
        default: policy = Policy.preset(.balanced)
        }
        print("""

        Now each kind of action. Press Return to keep it, or type:
          a = allow   t = touch (Touch ID, then a grace window)   e = touch-always   d = deny
        """)
        for c in ActionCategory.allCases where c != .custom {
            let cur = policy.rule(for: c)
            let ans = ask("\n\(c.plain)\n  now: \(cur.mode.rawValue). New [a/t/e/d, Return keeps]:")
            if let m = parseMode(ans) {
                policy.categories[c.rawValue] = CategoryRule(m)
                policy.preset = nil
            }
        }
        let g = ask("\nHow long should one approval last for 'touch' categories, in seconds? [\(policy.defaultGraceSeconds)]:")
        if let n = Int(g), n >= 0 { policy.defaultGraceSeconds = n }
        let sm = ask("""

        AI check: a fast Claude model reads browser and desktop actions and anything about to
        prompt, writes a one-line summary, and can add a stop the rules missed (never remove one).
        Needs an Anthropic API key (tagup smart-key); adds about a second to those actions.
        Turn it on? [\(policy.smart.enabled ? "Y/n" : "y/N")]:
        """).lowercased()
        if sm == "y" || sm == "yes" { policy.smart.enabled = true }
        if sm == "n" || sm == "no" { policy.smart.enabled = false }
    }

    print("")
    printPolicy(policy, toUser ? .user : .system)
    if !yes && !nonInteractive {
        if ask("\nSave this? [y/N]:").lowercased() != "y" { print("Nothing changed."); exit(0) }
    }

    // Changing where Claude stops needs the person at the keyboard, too.
    switch TouchID.ask(reason: "change where Claude has to stop for you",
                       allowPassword: false, timeout: 60) {
    case .approved: break
    default: err("Touch ID not given; nothing changed."); exit(1)
    }

    guard let data = try? policy.encoded() else { err("could not encode policy"); exit(1) }
    if toUser {
        let url = URL(fileURLWithPath: Policy.userPath)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        do { try data.write(to: url) } catch { err("could not write \(url.path): \(error)"); exit(1) }
        print("Saved to \(url.path). Takes effect on Claude's next tool call.")
    } else {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("tagup-policy-\(getpid()).json")
        do { try data.write(to: tmp) } catch { err("could not write temp file"); exit(1) }
        defer { try? FileManager.default.removeItem(at: tmp) }
        print("Saving the system policy needs your admin password.")
        let dir = (Policy.systemPath as NSString).deletingLastPathComponent
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        p.arguments = ["/bin/sh", "-c",
                       "mkdir -p \"$1\" && /usr/bin/install -o root -g wheel -m 644 \"$2\" \"$3\"",
                       "sh", dir, tmp.path, Policy.systemPath]
        do { try p.run() } catch { err("could not run sudo"); exit(1) }
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { err("not saved."); exit(1) }
        Audit.tamper("policy changed via configure (preset=\(policy.preset ?? "custom"))")
        print("Saved to \(Policy.systemPath). Takes effect on Claude's next tool call.")
    }
}

// MARK: - main

var args = Array(CommandLine.arguments.dropFirst())
// Opened as an app (Finder, login item, `open`), with no arguments and no terminal: the menu bar.
let cmd = args.isEmpty ? (isatty(0) == 0 && isatty(1) == 0 ? "menubar" : "help") : args.removeFirst()

if cmd == "hook" || cmd == "classify" {
    guard let agent = Agent.from(arguments: args) else {
        block("unknown --agent (expected \(Agent.allCases.map(\.rawValue).joined(separator: " or "))); blocking to be safe")
    }
    Agent.current = agent
}

switch cmd {
case "hook": runHook(classifyOnly: false)
case "classify": runHook(classifyOnly: true)
case "smart-key": smartKey()
case "menubar": runMenuBar()
#if TAGUP_SNAPSHOTS
case "ui-snapshot": runSnapshot(args)
#endif
case "configure": configure(args)
case "policy": let (p, s) = Policy.load(); printPolicy(p, s)
case "status": status()
case "log": showLog(args)
case "check":
    let (ok, why) = TouchID.available()
    print(ok ? "Touch ID: available" : "Touch ID: NOT available (\(why ?? "?"))")
    exit(ok ? 0 : 1)
case "test":
    switch TouchID.ask(reason: testPromptReason, allowPassword: false, timeout: 30) {
    case .approved: print("approved"); exit(0)
    case .denied(let w): print("denied: \(w)"); exit(1)
    case .timedOut: print("denied: no answer within 30 seconds"); exit(1)
    case .unavailable(let w): print("unavailable: \(w)"); exit(1)
    }
case "warnings":
    // Used by install.sh once the hook is in place; --codex for the Codex hook's.
    if args.contains("--codex") {
        for w in CodexHookCheck.current().warnings { print(w) }
    } else {
        for w in HookCheck.current(claudeVersion: HookCheck.claudeVersion()).warnings { print(w) }
    }
case "preset-json":
    // Used by install.sh to write a starting policy.
    guard let name = args.first, let p = Preset(rawValue: name), let data = try? Policy.preset(p).encoded()
    else { err("preset-json relaxed|balanced|strict"); exit(1) }
    FileHandle.standardOutput.write(data)
case "version", "--version": print(version)
case "help", "-h", "--help": usage()
default:
    err("unknown command: \(cmd)")
    usage()
    exit(2)
}
