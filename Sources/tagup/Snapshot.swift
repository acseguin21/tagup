// `tagup ui-snapshot <dir>`: renders the panel, dashboard tabs and welcome
// pages to PNGs, in light and dark, for checking the design without clicking
// through the app. Read-only: it shows the real log and policy (or made-up
// ones with --demo, for the README), and saves nothing.
//
// Only in builds made with SNAPSHOTS=1 (scripts/screenshots.sh); release
// builds leave it and the demo data out.

#if canImport(TagupCore)
import TagupCore
#endif
import AppKit
import SwiftUI

/// True while rendering snapshots (see MaybeScroll). Always false in release builds.
var uiSnapshotMode = false

#if TAGUP_SNAPSHOTS
func runSnapshot(_ args: [String]) -> Never {
    uiSnapshotMode = true
    let demo = args.contains("--demo")
    guard let dir = args.first(where: { !$0.hasPrefix("--") }) else {
        FileHandle.standardError.write(Data("usage: tagup ui-snapshot [--demo] <dir>\n".utf8))
        exit(64)
    }
    let out = URL(fileURLWithPath: dir, isDirectory: true)
    try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let store = TagupStore.shared
    RunLoop.main.run(until: Date().addingTimeInterval(1))   // let the log load
    if demo { store.loadDemo(Demo.items(), policy: Demo.policy) }

    let settings = SettingsModel()
    if demo { settings.policy = Demo.policy; settings.original = Demo.policy }
    let actions = AppActions()

    func shot<V: View>(_ name: String, _ view: V, size: NSSize?) {
        for dark in [false, true] {
            let fitted = size ?? NSHostingView(rootView: view).fittingSize
            let w = MenuBarController.window(view, size: fitted, resizable: false)
            w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            w.setFrameOrigin(NSPoint(x: 40, y: 40))
            w.alphaValue = 0.01
            w.orderFrontRegardless()
            RunLoop.main.run(until: Date().addingTimeInterval(0.8))
            w.contentView?.layoutSubtreeIfNeeded()
            w.display()
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            guard let v = w.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { continue }
            v.cacheDisplay(in: v.bounds, to: rep)
            let file = out.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png")
            try? rep.representation(using: .png, properties: [:])?.write(to: file)
            print(file.path)
            w.close()
        }
    }

    shot("panel", PanelView(store: store, actions: actions).background(VisualEffect(material: .popover)), size: nil)

    let dashSize = NSSize(width: 1080, height: 720)
    for tab in DashTab.allCases {
        let r = DashRouter()
        r.tab = tab
        shot("dashboard-\(tab.rawValue.lowercased())", DashboardView(store: store, router: r, settings: settings, actions: actions), size: dashSize)
    }
    let tall = DashRouter()
    tall.tab = .rules
    shot("dashboard-rules-full", DashboardView(store: store, router: tall, settings: settings, actions: actions),
         size: NSSize(width: 1080, height: 1420))
    let detail = DashRouter()
    detail.selected = store.stops.last?.id
    shot("dashboard-activity-detail", DashboardView(store: store, router: detail, settings: settings, actions: actions), size: dashSize)
    let sessions = DashRouter()
    sessions.mode = .sessions
    shot("dashboard-activity-sessions", DashboardView(store: store, router: sessions, settings: settings, actions: actions), size: dashSize)

    shot("dialog-delete", DialogMock.delete, size: nil)
    shot("dialog-offtask", DialogMock.offTask, size: nil)

    for p in 0..<3 {
        shot("welcome-\(p + 1)", WelcomeView(settings: settings, actions: actions, page: p), size: NSSize(width: 640, height: 540))
    }
    exit(0)
}
#endif
