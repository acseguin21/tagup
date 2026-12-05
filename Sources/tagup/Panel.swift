// The panel that drops down from the menu bar icon: status, the last 24 hours
// at a glance, and the latest stops.

#if canImport(TagupCore)
import TagupCore
#endif
import AppKit
import Charts
import SwiftUI

struct PanelView: View {
    @ObservedObject var store: TagupStore
    let actions: AppActions
    @State private var testNote: String?
    @StateObject private var settings = SettingsModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if store.pending { pendingBanner }
            today
            recent
            footer
        }
        .padding(14)
        .frame(width: 348)
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ShieldMark(size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text("tagup").font(.system(size: 15, weight: .semibold))
                    if store.guarding {
                        HStack(spacing: 6) {
                            LiveDot()
                            Text("Guarding Claude Code").font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                    } else if store.hooked {
                        Button { actions.openDashboard(.settings, nil) } label: {
                            Label("Check the hook setup", systemImage: "exclamationmark.triangle.fill")
                                .font(.system(size: 12)).foregroundStyle(Theme.held)
                        }
                        .buttonStyle(.plain)
                        .help(store.hook.warnings.joined(separator: "\n\n"))
                    } else {
                        Label("Hook not installed. Run ./install.sh", systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 12)).foregroundStyle(Theme.held)
                    }
                }
                Spacer()
                Text("v\(tagupVersion)").font(.system(size: 10, design: .monospaced)).foregroundStyle(.tertiary)
            }
            HStack(spacing: 6) {
                ActionPill(text: (store.policy.preset ?? "custom").capitalized, symbol: "dial.medium",
                           tint: Theme.accent, help: "Change how strict tagup is", items: presetItems)
                ActionPill(text: store.policy.smart.enabled ? "AI check on" : "AI check off", symbol: "sparkles",
                           tint: store.policy.smart.enabled ? Theme.accent : .secondary,
                           help: "Turn the AI check on or off", items: aiItems)
                ActionPill(text: store.source == .system ? "System" : (store.source == .user ? "Your policy" : "Defaults"), symbol: store.source == .system ? "lock.fill" : "person.fill",
                           help: "Where your rules are saved", items: sourceItems)
            }
            if let note = settings.status.isEmpty ? nil : settings.status {
                Text(note).font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .onChange(of: settings.status) { s in
            guard s.hasPrefix("Saved") else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                if settings.status == s { settings.status = "" }
            }
        }
    }

    // MARK: Pill menus

    private var presetItems: [PillMenuItem] {
        let current = store.policy.preset
        return Preset.allCases.map { p in
            PillMenuItem(title: p.rawValue.capitalized, checked: current == p.rawValue, enabled: !settings.busy) {
                guard current != p.rawValue else { return }
                settings.reloadIfClean()
                settings.applyPreset(p.rawValue)
                settings.save()
            }
        } + [.separator, PillMenuItem(title: "Edit rules…") { actions.openDashboard(.rules, nil) }]
    }

    private var aiItems: [PillMenuItem] {
        let on = store.policy.smart.enabled
        var out: [PillMenuItem] = []
        if on || settings.hasKey {
            out.append(PillMenuItem(title: on ? "Turn AI check off" : "Turn AI check on", enabled: !settings.busy) {
                settings.reloadIfClean()
                settings.policy.smart.enabled = !on
                settings.save()
            })
        } else {
            out.append(PillMenuItem(title: "Add an API key to turn it on…") { actions.openDashboard(.settings, nil) })
        }
        out += [.separator, PillMenuItem(title: "AI check settings…") { actions.openDashboard(.settings, nil) }]
        return out
    }

    private var sourceItems: [PillMenuItem] {
        var out: [PillMenuItem] = []
        switch store.source {
        case .system: out.append(PillMenuItem(title: "Only an admin can change these rules", enabled: false) {})
        case .user: out.append(PillMenuItem(title: "Rules saved in your home folder", enabled: false) {})
        case .builtIn: out.append(PillMenuItem(title: "No policy file yet: using the defaults", enabled: false) {})
        }
        let path = store.source == .system ? Policy.systemPath : Policy.userPath
        if case .builtIn = store.source {} else {
            out.append(PillMenuItem(title: "Show policy file in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            })
        }
        out += [.separator, PillMenuItem(title: "Hard lock in macOS", children: Self.hardLockItems),
                .separator, PillMenuItem(title: "Settings…") { actions.openDashboard(.settings, nil) }]
        return out
    }

    /// Shortcuts to the macOS privacy panes. Turning Claude off there is a lock
    /// macOS enforces itself, so it holds even if tagup isn't running.
    static let hardLockItems: [PillMenuItem] = {
        func pane(_ title: String, _ anchor: String) -> PillMenuItem {
            PillMenuItem(title: title) {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
        return [
            PillMenuItem(title: "Turn Claude off here and macOS blocks it, even without tagup", enabled: false),
            .separator,
            pane("Accessibility (controls your Mac)…", "Privacy_Accessibility"),
            pane("Screen Recording (sees your screen)…", "Privacy_ScreenCapture"),
            pane("Automation (drives other apps)…", "Privacy_Automation"),
            pane("Full Disk Access (reads any file)…", "Privacy_AllFiles"),
            pane("Files & Folders…", "Privacy_FilesAndFolders"),
        ]
    }()

    private var pendingBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "touchid").font(.system(size: 18, weight: .semibold)).foregroundStyle(.white)
            VStack(alignment: .leading, spacing: 1) {
                Text("Claude is waiting for you").font(.system(size: 12, weight: .semibold))
                Text("Check the Touch ID prompt to approve or decline.").font(.system(size: 11)).opacity(0.85)
            }
            .foregroundStyle(.white)
            Spacer()
        }
        .padding(10)
        .background(Theme.gradient, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: Last 24 hours

    private var today: some View {
        let since = Date().addingTimeInterval(-86_400)
        let c = store.counts(since: since)
        let stops = (c[.approved] ?? 0) + (c[.held] ?? 0) + (c[.blocked] ?? 0)
        return Card(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Last 24 hours").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    Spacer()
                    Text("\(stops) stop\(stops == 1 ? "" : "s")").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    StatTile(value: c[.approved] ?? 0, label: "Approved", tint: Theme.approved, symbol: "checkmark")
                    StatTile(value: c[.held] ?? 0, label: "Held", tint: Theme.held, symbol: "hand.raised.fill")
                    StatTile(value: c[.blocked] ?? 0, label: "Blocked", tint: Theme.blocked, symbol: "xmark")
                }
                Sparkline(items: store.stops.filter { $0.date >= since }, since: since)
                    .frame(height: 30)
            }
        }
    }

    // MARK: Recent

    private var recent: some View {
        let latest = Array(store.stops.suffix(5).reversed())
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Recent stops").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                Button("See all") { actions.openDashboard(.activity, nil) }
                    .buttonStyle(.plain).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.accent)
            }
            if latest.isEmpty {
                Text("No stops yet. tagup steps in when Claude tries something on your list.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                VStack(spacing: 2) {
                    ForEach(latest) { item in PanelRow(item: item) { actions.openDashboard(.activity, item.id) } }
                }
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            HStack(spacing: 6) {
                Button { actions.openDashboard(.activity, nil) } label: {
                    Label("Open dashboard", systemImage: "rectangle.grid.1x2")
                }
                .buttonStyle(AccentButtonStyle())
                Spacer()
                IconButton(symbol: "hand.tap", help: "Show a test stop") {
                    testNote = "Showing a test stop…"
                    actions.testStop { r in
                        testNote = r == .approved ? "That's what a stop looks like." : "Test stop closed."
                    }
                }
                IconButton(symbol: "slider.horizontal.3", help: "Rules") { actions.openDashboard(.rules, nil) }
                IconButton(symbol: "gearshape", help: "Settings") { actions.openDashboard(.settings, nil) }
                IconButton(symbol: "power", help: "Quit the menu. Protection stays on.") { actions.quit() }
            }
            if let testNote {
                Text(testNote).font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
    }
}

/// One stop in the panel: icon, what Claude tried, category and when.
struct PanelRow: View {
    let item: LogItem
    let open: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                OutcomeBadge(outcome: item.outcome, size: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title).font(item.isCommand ? .system(size: 11, weight: .medium, design: .monospaced) : .system(size: 12, weight: .medium))
                        .lineLimit(1)
                    Text("\(item.outcome.label) · \(item.category?.title ?? "Other")")
                        .font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 6)
                Text(Fmt.when(item.date)).font(.system(size: 10.5)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 6).padding(.vertical, 5)
            .background(hover ? Color.primary.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

struct IconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 28, height: 28)
                .background(hover ? Color.primary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help(help)
        .onHover { hover = $0 }
    }
}

/// Stops per hour over the last day, as small indigo bars.
struct Sparkline: View {
    let items: [LogItem]
    let since: Date

    var body: some View {
        let hours = (0..<24).map { since.addingTimeInterval(Double($0) * 3600) }
        let counts = hours.map { h in items.filter { $0.date >= h && $0.date < h.addingTimeInterval(3600) }.count }
        let top = Double(max(1, counts.max() ?? 1))
        Chart {
            ForEach(Array(hours.enumerated()), id: \.offset) { i, h in
                // Empty hours get a faint stub so the day still reads as a row.
                BarMark(x: .value("Hour", h, unit: .hour), y: .value("Stops", counts[i] == 0 ? top * 0.08 : Double(counts[i])))
                    .foregroundStyle(counts[i] == 0 ? AnyShapeStyle(Color.primary.opacity(0.08)) : AnyShapeStyle(Theme.gradient))
                    .cornerRadius(2)
            }
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartYScale(domain: 0...top)
    }
}

// MARK: - Pills that open a menu

struct PillMenuItem {
    var title: String
    var checked = false
    var enabled = true
    var isSeparator = false
    var children: [PillMenuItem] = []
    var action: () -> Void = {}

    static let separator = PillMenuItem(title: "", isSeparator: true)
}

/// A status pill that opens a small menu when clicked.
struct ActionPill: View {
    let text: String
    var symbol: String? = nil
    var tint: Color = .secondary
    var help: String = ""
    let items: [PillMenuItem]
    @State private var hover = false

    var body: some View {
        Button { PillMenu.show(items) } label: {
            HStack(spacing: 4) {
                if let symbol { Image(systemName: symbol).font(.system(size: 9, weight: .bold)) }
                Text(text).font(.system(size: 11, weight: .medium)).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold)).opacity(hover ? 0.9 : 0.5)
            }
            .padding(.horizontal, 8).padding(.vertical, 3)
            .foregroundStyle(tint)
            .background(tint.opacity(hover ? 0.22 : 0.13), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
    }
}

/// Pops an NSMenu at the mouse, so the pill keeps its own look.
final class PillMenu: NSObject {
    private static var current: PillMenu?
    private var actions: [() -> Void] = []

    static func show(_ items: [PillMenuItem]) {
        let target = PillMenu()
        current = target
        target.build(items).popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    private func build(_ items: [PillMenuItem]) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for it in items {
            if it.isSeparator { menu.addItem(.separator()); continue }
            let m = NSMenuItem(title: it.title, action: nil, keyEquivalent: "")
            if it.children.isEmpty {
                m.action = #selector(run(_:))
                m.target = self
                m.tag = actions.count
                actions.append(it.action)
            } else {
                m.submenu = build(it.children)
            }
            m.state = it.checked ? .on : .off
            m.isEnabled = it.enabled
            menu.addItem(m)
        }
        return menu
    }

    @objc private func run(_ sender: NSMenuItem) {
        actions[sender.tag]()
        PillMenu.current = nil
    }
}
