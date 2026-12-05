// The tagup menu bar app: `tagup menubar`, or opening tagup.app with no arguments.
//
// It shows what tagup is doing and lets you change the policy. It can't weaken
// tagup behind your back: every save needs Touch ID, a system policy also needs
// an admin password, and there's deliberately no "pause" switch. Quitting the
// menu changes nothing; the Claude Code hook keeps working without it.
//
// Clicking the icon opens a panel (Panel.swift); "Open dashboard" opens a window
// with Activity, Rules and Settings (Dashboard.swift, Rules.swift). The first
// launch shows a short welcome (Welcome.swift).

#if canImport(TagupCore)
import TagupCore
#endif
import AppKit
import SwiftUI

/// `version` alone would mean NSObject.version() inside the menu controller.
let tagupVersion = version

// MARK: - Entry point

func runMenuBar() -> Never {
    // One menu at a time (a lock file, since hook runs use the same bundle id).
    let lockPath = Grace.dir.appendingPathComponent("menubar.lock").path
    try? FileManager.default.createDirectory(at: Grace.dir, withIntermediateDirectories: true,
                                             attributes: [.posixPermissions: 0o700])
    let fd = open(lockPath, O_CREAT | O_RDWR, 0o600)
    if fd < 0 || flock(fd, LOCK_EX | LOCK_NB) != 0 { exit(0) }

    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let controller = MenuBarController()
    if !UserDefaults.standard.bool(forKey: MenuBarController.welcomeKey) {
        DispatchQueue.main.async { controller.showWelcome() }
    }
    withExtendedLifetime(controller) { app.run() }
    exit(0)
}

/// What the panel, dashboard and welcome can ask the app to do.
struct AppActions {
    var openDashboard: (DashTab, Int?) -> Void = { _, _ in }
    var testStop: (@escaping (AuthResult) -> Void) -> Void = { _ in }
    var showWelcome: () -> Void = {}
    var closeWelcome: () -> Void = {}
    var quit: () -> Void = {}
}

// MARK: - Menu bar controller

final class MenuBarController: NSObject {
    static let welcomeKey = "welcomeShown"

    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let popover = NSPopover()
    private let store = TagupStore.shared
    private let router = DashRouter()
    private lazy var settings = SettingsModel()
    private var dashboard: NSWindow?
    private var welcome: NSWindow?
    private var pulse: Timer?

    override init() {
        super.init()
        popover.behavior = .transient
        popover.animates = true
        // Size the popover from the SwiftUI layout, so it grows and shrinks with the
        // panel instead of clipping it (the pending banner and test note change its height).
        let panel = NSHostingController(rootView: PanelView(store: store, actions: actions))
        panel.sizingOptions = .preferredContentSize
        popover.contentViewController = panel
        if let b = item.button {
            b.target = self
            b.action = #selector(togglePanel)
            b.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        store.onStateChange = { [weak self] in self?.updateIcon() }
        store.start()
        updateIcon()
    }

    var actions: AppActions {
        AppActions(
            openDashboard: { [weak self] tab, id in self?.openDashboard(tab, select: id) },
            testStop: { done in
                DispatchQueue.global().async {
                    let r = TouchID.ask(reason: testPromptReason, allowPassword: false, timeout: 30)
                    DispatchQueue.main.async { done(r) }
                }
            },
            showWelcome: { [weak self] in self?.showWelcome() },
            closeWelcome: { [weak self] in self?.welcome?.close() },
            quit: { NSApp.terminate(nil) })
    }

    // MARK: Icon

    private enum IconState { case guarding, pending, alert, unprotected }

    private var iconState: IconState {
        if store.pending { return .pending }
        if let a = store.lastAlert, Date().timeIntervalSince(a) < 4 { return .alert }
        if !store.guarding { return .unprotected }
        return .guarding
    }

    /// Calm fingerprint while guarding, indigo pulse while a Touch ID prompt waits,
    /// a red flash when something was held or blocked, an orange warning when the
    /// hook isn't installed or its setup needs attention.
    private func updateIcon() {
        guard let b = item.button else { return }
        let state = iconState
        let name: String, color: NSColor?, tip: String
        switch state {
        case .guarding: (name, color, tip) = ("touchid", nil, "tagup · guarding Claude Code")
        case .pending: (name, color, tip) = ("touchid", Theme.nsAccent, "tagup · waiting for your Touch ID")
        case .alert: (name, color, tip) = ("xmark.shield.fill", .systemRed, "tagup · just stopped an action")
        case .unprotected:
            (name, color, tip) = ("exclamationmark.shield.fill", .systemOrange,
                                  store.hooked ? "tagup · check the hook setup" : "tagup · hook not installed")
        }
        var image = NSImage(systemSymbolName: name, accessibilityDescription: tip)
        if let color {
            image = image?.withSymbolConfiguration(.init(paletteColors: [color]))
            image?.isTemplate = false
        } else {
            image?.isTemplate = true
        }
        b.image = image
        b.toolTip = tip
        setPulsing(state == .pending)
    }

    private func setPulsing(_ on: Bool) {
        guard on != (pulse != nil), let b = item.button else { return }
        pulse?.invalidate()
        pulse = nil
        guard on else { b.alphaValue = 1; return }
        var dim = true
        pulse = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { _ in
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.75
                b.animator().alphaValue = dim ? 0.35 : 1
            }
            dim.toggle()
        }
    }

    // MARK: Windows

    @objc private func togglePanel() {
        guard let b = item.button else { return }
        if popover.isShown { popover.performClose(nil); return }
        store.refreshAll()
        NSApp.activate(ignoringOtherApps: true)
        if let v = popover.contentViewController?.view {
            v.layoutSubtreeIfNeeded()
            popover.contentSize = v.fittingSize
        }
        popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func openDashboard(_ tab: DashTab, select: Int? = nil) {
        popover.performClose(nil)
        router.tab = tab
        if let select { router.selected = select; router.mode = .timeline }
        settings.reloadIfClean()
        if dashboard == nil {
            let w = Self.window(DashboardView(store: store, router: router, settings: settings, actions: actions),
                                size: NSSize(width: 1080, height: 720), resizable: true)
            w.title = "tagup"
            w.minSize = NSSize(width: 900, height: 600)
            w.setFrameAutosaveName("tagup.dashboard")
            dashboard = w
        }
        NSApp.activate(ignoringOtherApps: true)
        dashboard?.makeKeyAndOrderFront(nil)
    }

    func showWelcome() {
        popover.performClose(nil)
        UserDefaults.standard.set(true, forKey: Self.welcomeKey)
        settings.reloadIfClean()
        if welcome == nil {
            welcome = Self.window(WelcomeView(settings: settings, actions: actions),
                                  size: NSSize(width: 640, height: 540), resizable: false)
            welcome?.title = "Welcome to tagup"
        }
        NSApp.activate(ignoringOtherApps: true)
        welcome?.makeKeyAndOrderFront(nil)
    }

    /// A window with a transparent title bar so the content runs edge to edge.
    static func window<V: View>(_ view: V, size: NSSize, resizable: Bool) -> NSWindow {
        var style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
        if resizable { style.insert(.resizable) }
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.contentViewController = NSHostingController(rootView: view)
        w.setContentSize(size)
        w.center()
        return w
    }
}

// MARK: - Settings model

final class SettingsModel: ObservableObject {
    @Published var policy: Policy
    @Published var original: Policy
    @Published var status = ""
    @Published var busy = false
    @Published var hasKey = Judge.apiKey() != nil
    let toUser: Bool

    init() {
        let (p, source) = Policy.load()
        policy = p
        original = p
        // Save where the policy in effect lives; with no file yet, the system path
        // when tagup is installed system-wide.
        toUser = source == .user || !FileManager.default.fileExists(atPath: installedBinary)
    }

    var dirty: Bool { policy != original }

    /// How many category stops differ from what's saved, for the save bar.
    var changedStops: Int {
        ActionCategory.editable.filter { policy.rule(for: $0).mode != original.rule(for: $0).mode }.count
    }

    var saveTarget: String {
        toUser ? "Saves to your user policy" : "Saves to the system policy (admin password)"
    }

    /// Picks up changes made elsewhere (the CLI, another window) unless there are unsaved edits.
    func reloadIfClean() {
        guard !dirty, !busy else { return }
        let (p, _) = Policy.load()
        policy = p
        original = p
    }

    func applyPreset(_ name: String) {
        guard let p = Preset(rawValue: name) else { return }
        policy = policy.switching(to: p)
    }

    func setMode(_ c: ActionCategory, _ m: Mode) {
        policy.categories[c.rawValue] = CategoryRule(m, graceSeconds: policy.categories[c.rawValue]?.graceSeconds)
        policy.preset = matchingPreset()
    }

    func setGrace(_ seconds: Int) {
        policy.defaultGraceSeconds = seconds
        policy.preset = matchingPreset()
    }

    /// Keeps the preset name only while the stops and grace window still match it.
    private func matchingPreset() -> String? {
        Preset.allCases.first { p in
            let ref = Policy.preset(p)
            return ref.defaultGraceSeconds == policy.defaultGraceSeconds
                && ActionCategory.allCases.filter { $0 != .custom }
                    .allSatisfy { ref.rule(for: $0).mode == policy.rule(for: $0).mode }
        }?.rawValue
    }

    func revert() { policy = original; status = "" }

    func save(then done: ((Bool) -> Void)? = nil) {
        let draft = policy
        busy = true
        status = "Waiting for Touch ID…"
        DispatchQueue.global().async {
            let result = Self.write(draft, toUser: self.toUser)
            DispatchQueue.main.async {
                self.busy = false
                switch result {
                case .success:
                    let (fresh, _) = Policy.load()
                    self.policy = fresh
                    self.original = fresh
                    self.status = "Saved. Takes effect on Claude's next action."
                    TagupStore.shared.reloadPolicy()
                    done?(true)
                case .failure(let e):
                    self.status = e.localizedDescription
                    done?(false)
                }
            }
        }
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ s: String) { errorDescription = s }
    }

    private static func write(_ policy: Policy, toUser: Bool) -> Result<Void, Error> {
        guard case .approved = TouchID.ask(reason: "change where Claude has to stop for you",
                                           allowPassword: false, timeout: 60) else {
            return .failure(Failure("Not saved: Touch ID wasn't given."))
        }
        guard let data = try? policy.encoded(), (try? Policy.decode(data: data)) != nil else {
            return .failure(Failure("Not saved: the policy didn't validate."))
        }
        if toUser {
            let url = URL(fileURLWithPath: Policy.userPath)
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: url)
                _ = chmod(url.path, 0o600)
            } catch { return .failure(Failure("Not saved: \(error.localizedDescription)")) }
            Audit.tamper("policy changed from the menu bar (user policy)")
            return .success(())
        }
        // System policy: root-owned, so macOS asks for an admin password.
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("tagup-policy-\(UUID().uuidString).json")
        do { try data.write(to: tmp) } catch { return .failure(Failure("Not saved: couldn't write a temp file.")) }
        defer { try? FileManager.default.removeItem(at: tmp) }
        let dir = (Policy.systemPath as NSString).deletingLastPathComponent
        func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        // The temp file is writable by anything running as the user, so root copies it
        // somewhere only root can write and installs it only if it's still exactly the
        // draft that was approved.
        let hash = Grace.sha256Hex(data)
        let shell = "t=$(/usr/bin/mktemp) && /bin/cp \(q(tmp.path)) \"$t\" && "
            + "[ \"$(/usr/bin/shasum -a 256 \"$t\" | /usr/bin/cut -d' ' -f1)\" = \(hash) ] && "
            + "/bin/mkdir -p \(q(dir)) && /usr/bin/install -o root -g wheel -m 644 \"$t\" \(q(Policy.systemPath)); "
            + "s=$?; /bin/rm -f \"$t\"; exit $s"
        let script = "do shell script \"\(shell.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\" "
            + "with prompt \"tagup needs an admin password to save where Claude stops.\" with administrator privileges"
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", script]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return .failure(Failure("Not saved: couldn't ask for the admin password.")) }
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            return .failure(Failure("Not saved: the admin password wasn't given, or the file changed before it was installed."))
        }
        Audit.tamper("policy changed from the menu bar (preset=\(policy.preset ?? "custom"))")
        return .success(())
    }

    func setKey() {
        let alert = NSAlert()
        alert.messageText = "Anthropic API key for the AI check"
        alert.informativeText = "Saved in your login keychain."
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.placeholderString = "sk-ant-…"
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do { try Judge.saveKey(field.stringValue); hasKey = true; status = "API key saved." }
        catch { status = "Couldn't save the key: \(error.localizedDescription)" }
    }
}
