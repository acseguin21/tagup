// Live state for the menu bar UI: the decision log, the policy in effect,
// whether the hook is installed, and whether a Touch ID prompt is waiting.
//
// The log is polled (a stat every 1.5 s, a re-read only when it changed), and
// the hook posts a distributed notification just before it prompts, so the
// icon can pulse right away. Both only change what's shown, never a decision.

#if canImport(TagupCore)
import TagupCore
#endif
import AppKit
import Combine
import Foundation

/// One line of the decision log, ready to show.
struct LogItem: Identifiable, Hashable {
    let id: Int
    let entry: Audit.Entry
    let date: Date
    let outcome: Outcome
    let category: ActionCategory?

    init?(id: Int, entry: Audit.Entry) {
        guard let d = entry.date else { return nil }
        self.id = id
        self.entry = entry
        date = d
        outcome = Outcome(entry.outcome)
        category = entry.category.flatMap(ActionCategory.init(rawValue:))
    }

    /// A shell command with no AI summary: shown as code, without the "run: " prefix.
    var isCommand: Bool { entry.judged == nil && entry.summary.hasPrefix("run: ") }

    /// The AI judge's few words when it ran, else tagup's own summary.
    var title: String {
        if let j = entry.judged { return j }
        return isCommand ? String(entry.summary.dropFirst(5)) : entry.summary
    }
    var session: String? { entry.session.flatMap { $0.isEmpty ? nil : $0 } }
    var shortSession: String { session.map { String($0.prefix(8)) } ?? "no session" }
    var tool: String {
        guard let p = Classifier.mcpParts(entry.tool) else { return entry.tool }
        return "\(p.server) · \(p.action.replacingOccurrences(of: "_", with: " "))"
    }

    static func == (a: LogItem, b: LogItem) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

extension Notification.Name {
    /// Posted by `tagup hook` just before it shows a Touch ID prompt.
    static let tagupPrompting = Notification.Name(Identity.id + ".prompting")
}

final class TagupStore: ObservableObject {
    static let shared = TagupStore()

    @Published private(set) var items: [LogItem] = []
    @Published private(set) var policy: Policy
    @Published private(set) var source: Policy.Source
    /// Whether Claude Code will run the hook, and anything that needs attention.
    @Published private(set) var hook: HookCheck
    @Published private(set) var pending = false
    /// When the latest held or blocked action was logged (drives the red flash).
    @Published private(set) var lastAlert: Date?

    /// The menu bar icon listens here instead of to every @Published change.
    var onStateChange: (() -> Void)?

    private var stamp: (Date, Int)?
    private var timer: Timer?
    private var pendingTimeout: DispatchWorkItem?
    private let queue = DispatchQueue(label: Identity.id + ".store")
    /// `claude --version`, looked up once in the background because it takes a moment.
    private var claudeVersion: String?

    var hooked: Bool { hook.isInstalled }
    /// Installed, with nothing that needs attention.
    var guarding: Bool { hook.isInstalled && hook.warnings.isEmpty }

    private init() {
        (policy, source) = Policy.load()
        hook = HookCheck.current()
        reloadLog(announce: false)
        queue.async {
            let v = HookCheck.claudeVersion()
            DispatchQueue.main.async {
                self.claudeVersion = v
                if self.stamp?.0 == .distantFuture { return }   // demo data
                self.hook = HookCheck.current(claudeVersion: v)
                self.onStateChange?()
            }
        }
    }

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in self?.reloadLog(announce: true) }
        DistributedNotificationCenter.default().addObserver(
            forName: .tagupPrompting, object: nil, queue: .main) { [weak self] _ in self?.setPending() }
    }

    /// Re-reads the policy and hook state (cheap; done when the panel opens).
    func reloadPolicy() {
        (policy, source) = Policy.load()
        hook = HookCheck.current(claudeVersion: claudeVersion)
        onStateChange?()
    }

    #if TAGUP_SNAPSHOTS
    /// Replaces the log and policy with made-up data, for README screenshots.
    func loadDemo(_ demo: [LogItem], policy p: Policy) {
        timer?.invalidate()
        stamp = (.distantFuture, -1)
        items = demo
        policy = p
        source = .system
        hook = HookCheck(install: .managed, failsClosed: true, warnings: [])
    }
    #endif

    func refreshAll() {
        reloadPolicy()
        reloadLog(announce: false)
    }

    private func setPending() {
        pending = true
        onStateChange?()
        pendingTimeout?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.pending = false; self?.onStateChange?() }
        pendingTimeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(policy.promptTimeoutSeconds + 5), execute: work)
    }

    private func reloadLog(announce: Bool) {
        if stamp?.0 == .distantFuture { return }   // demo data
        let attrs = try? FileManager.default.attributesOfItem(atPath: Audit.file.path)
        let mod = attrs?[.modificationDate] as? Date ?? .distantPast
        let size = (attrs?[.size] as? NSNumber)?.intValue ?? 0
        if let s = stamp, s.0 == mod, s.1 == size { return }
        stamp = (mod, size)
        let known = items.last?.id ?? -1
        queue.async {
            let fresh = Self.readLog()
            DispatchQueue.main.async { self.apply(fresh, known: known, announce: announce) }
        }
    }

    private func apply(_ fresh: [LogItem], known: Int, announce: Bool) {
        let new = fresh.filter { $0.id > known }
        items = fresh
        guard announce, !new.isEmpty else { return }
        if new.contains(where: { $0.outcome.group.isStop }) {
            pending = false
            pendingTimeout?.cancel()
        }
        if new.contains(where: { $0.outcome.group == .held || $0.outcome.group == .blocked }) {
            lastAlert = Date()
            DispatchQueue.main.asyncAfter(deadline: .now() + 4.1) { [weak self] in self?.onStateChange?() }
        }
        onStateChange?()
    }

    /// The last 5000 decisions; ids are line numbers so they stay stable as the log grows.
    private static func readLog() -> [LogItem] {
        guard let text = try? String(contentsOf: Audit.file, encoding: .utf8) else { return [] }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        let start = max(0, lines.count - 5000)
        let dec = JSONDecoder()
        var out: [LogItem] = []
        out.reserveCapacity(lines.count - start)
        for i in start..<lines.count where !lines[i].isEmpty {
            if let e = try? dec.decode(Audit.Entry.self, from: Data(lines[i].utf8)), let item = LogItem(id: i, entry: e) {
                out.append(item)
            }
        }
        return out
    }

    // MARK: Derived

    var stops: [LogItem] { items.filter { $0.outcome.group.isStop } }

    func counts(since: Date) -> [Outcome.Group: Int] {
        var c: [Outcome.Group: Int] = [:]
        for i in items where i.date >= since { c[i.outcome.group, default: 0] += 1 }
        return c
    }

    var sourceLabel: String {
        switch source {
        case .system: return "System policy"
        case .user: return "User policy"
        case .builtIn: return "Built-in default"
        }
    }
}
