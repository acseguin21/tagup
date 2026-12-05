// The dashboard window: a sidebar with Activity, Rules and Settings.
// Activity replaces the old "Open decision log" (which opened raw JSON lines).

#if canImport(TagupCore)
import TagupCore
#endif
import AppKit
import Charts
import SwiftUI
import UniformTypeIdentifiers

enum DashTab: String, CaseIterable, Identifiable {
    case activity = "Activity", rules = "Rules", settings = "Settings"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .activity: return "waveform.path.ecg"
        case .rules: return "shield.lefthalf.filled"
        case .settings: return "gearshape"
        }
    }
}

final class DashRouter: ObservableObject {
    @Published var tab: DashTab = .activity
    @Published var selected: Int?
    @Published var mode: ActivityMode = .timeline
}

struct DashboardView: View {
    @ObservedObject var store: TagupStore
    @ObservedObject var router: DashRouter
    @ObservedObject var settings: SettingsModel
    let actions: AppActions

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            Group {
                switch router.tab {
                case .activity: ActivityView(store: store, router: router)
                case .rules: RulesView(model: settings)
                case .settings: SettingsTabView(model: settings, store: store, actions: actions)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor).ignoresSafeArea())
        }
        .frame(minWidth: 900, minHeight: 600)
        .tint(Theme.accent)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                ShieldMark(size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text("tagup").font(.system(size: 14, weight: .semibold))
                    Text("Touch ID for Claude").font(.system(size: 10.5)).foregroundStyle(.secondary)
                }
            }
            .padding(.top, 10).padding(.bottom, 18).padding(.horizontal, 6)

            ForEach(DashTab.allCases) { t in
                SidebarItem(tab: t, selected: router.tab == t, badge: badge(t)) { router.tab = t }
            }
            Spacer()
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    if store.guarding { LiveDot() } else { Circle().fill(Theme.held).frame(width: 7, height: 7) }
                    Text(store.guarding ? "Guarding" : (store.hooked ? "Check the hook setup" : "Hook not installed"))
                        .font(.system(size: 11, weight: .medium))
                }
                Text("\((store.policy.preset ?? "custom").capitalized) · \(store.sourceLabel)")
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .padding(12)
        .frame(width: 210)
        .background(VisualEffect(material: .sidebar).ignoresSafeArea())
    }

    private func badge(_ t: DashTab) -> String? {
        switch t {
        case .activity:
            let n = store.stops.filter { Calendar.current.isDateInToday($0.date) }.count
            return n > 0 ? "\(n)" : nil
        case .rules, .settings:
            return settings.dirty ? "•" : nil
        }
    }
}

struct SidebarItem: View {
    let tab: DashTab
    let selected: Bool
    let badge: String?
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: tab.symbol).font(.system(size: 13, weight: .medium)).frame(width: 18)
                    .foregroundStyle(selected ? Theme.accent : .secondary)
                Text(tab.rawValue).font(.system(size: 13, weight: selected ? .semibold : .regular))
                Spacer()
                if let badge {
                    Text(badge).font(.system(size: 10.5, weight: .semibold)).monospacedDigit()
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .foregroundStyle(selected ? Theme.accent : .secondary)
                        .background((selected ? Theme.accent : Color.secondary).opacity(0.15), in: Capsule())
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 7)
            .background(selected ? Theme.accent.opacity(0.14) : (hover ? Color.primary.opacity(0.05) : .clear),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

// MARK: - Activity

enum ActivityMode: String, CaseIterable, Identifiable {
    case timeline = "Timeline", sessions = "Sessions"
    var id: String { rawValue }
}

enum TimeRange: String, CaseIterable, Identifiable {
    case day = "24h", week = "7d", month = "30d", all = "All"
    var id: String { rawValue }
    var start: Date? {
        switch self {
        case .day: return Date().addingTimeInterval(-86_400)
        case .week: return Date().addingTimeInterval(-7 * 86_400)
        case .month: return Date().addingTimeInterval(-30 * 86_400)
        case .all: return nil
        }
    }
}

enum OutcomeFilter: String, CaseIterable, Identifiable {
    case stops = "All stops", approved = "Approved", held = "Held", blocked = "Blocked", passed = "Passed through", everything = "Everything"
    var id: String { rawValue }
    func keeps(_ g: Outcome.Group) -> Bool {
        switch self {
        case .stops: return g.isStop
        case .approved: return g == .approved
        case .held: return g == .held
        case .blocked: return g == .blocked
        case .passed: return g == .passed
        case .everything: return true
        }
    }
}

struct ActivityView: View {
    @ObservedObject var store: TagupStore
    @ObservedObject var router: DashRouter
    @State private var query = ""
    @State private var range: TimeRange = .week
    @State private var outcome: OutcomeFilter = .stops
    @State private var category: ActionCategory?
    @State private var session: String?
    @State private var copied = false

    private var inRange: [LogItem] {
        guard let s = range.start else { return store.items }
        return store.items.filter { $0.date >= s }
    }

    private var filtered: [LogItem] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return inRange.filter { i in
            outcome.keeps(i.outcome.group)
                && (category == nil || i.category == category)
                && (session == nil || i.session == session)
                && (q.isEmpty || [i.title, i.entry.summary, i.entry.tool, i.entry.detail ?? "", i.category?.title ?? "", i.session ?? ""]
                    .contains { $0.lowercased().contains(q) })
        }
        .reversed()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(.horizontal, 24).padding(.top, 8).padding(.bottom, 14)
            overview.padding(.horizontal, 24).padding(.bottom, 14)
            controls.padding(.horizontal, 24).padding(.bottom, 10)
            Divider()
            HStack(spacing: 0) {
                content
                if let id = router.selected, let item = store.items.first(where: { $0.id == id }) {
                    Divider()
                    Inspector(item: item, close: { router.selected = nil }, onlySession: { session = $0; router.selected = nil })
                        .frame(width: 320)
                }
            }
        }
    }

    // MARK: Header and overview

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Activity").font(.system(size: 24, weight: .bold))
                Text("Every time tagup stepped in, and why.").font(.system(size: 13)).foregroundStyle(.secondary)
            }
            Spacer()
            Picker("", selection: $range) {
                ForEach(TimeRange.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 200)
            Menu {
                Button("Copy as JSON") { copyJSON(filtered) }
                Divider()
                Button("Export CSV…") { export(filtered, csv: true) }
                Button("Export JSON…") { export(filtered, csv: false) }
            } label: {
                Label(copied ? "Copied" : "Export", systemImage: copied ? "checkmark" : "square.and.arrow.up")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .padding(.leading, 8)
        }
    }

    private var overview: some View {
        let items = inRange
        var c: [Outcome.Group: Int] = [:]
        for i in items { c[i.outcome.group, default: 0] += 1 }
        let stops = (c[.approved] ?? 0) + (c[.held] ?? 0) + (c[.blocked] ?? 0)
        return HStack(alignment: .top, spacing: 12) {
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Stops").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    Text("\(stops)").font(.system(size: 34, weight: .semibold, design: .rounded)).monospacedDigit()
                    HStack(spacing: 10) {
                        StatTile(value: c[.approved] ?? 0, label: "Approved", tint: Theme.approved)
                        StatTile(value: c[.held] ?? 0, label: "Held", tint: Theme.held)
                        StatTile(value: c[.blocked] ?? 0, label: "Blocked", tint: Theme.blocked)
                    }
                    Text("\(c[.passed] ?? 0) passed through by policy or a recent touch")
                        .font(.system(size: 10.5)).foregroundStyle(.tertiary)
                }
            }
            .frame(width: 250)
            Card {
                VStack(alignment: .leading, spacing: 8) {
                    Text(range == .day ? "Stops by hour" : "Stops by day").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    StopsChart(items: items.filter { $0.outcome.group.isStop }, range: range)
                        .frame(height: 120)
                }
            }
            Card {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Top categories").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    CategoryBars(items: items.filter { $0.outcome.group.isStop }) { category = $0 }
                }
            }
            .frame(width: 250)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Controls

    private var controls: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search commands, sites, sessions", text: $query).textFieldStyle(.plain)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .frame(minWidth: 220, maxWidth: 360)

            Picker("", selection: $outcome) {
                ForEach(OutcomeFilter.allCases) { Text($0.rawValue).tag($0) }
            }
            .labelsHidden().fixedSize()

            Picker("", selection: $category) {
                Text("All categories").tag(ActionCategory?.none)
                Divider()
                ForEach(ActionCategory.allCases, id: \.self) { Label($0.title, systemImage: $0.symbol).tag(ActionCategory?.some($0)) }
            }
            .labelsHidden().fixedSize()

            if let session {
                Button { self.session = nil } label: {
                    Label("Session \(session.prefix(8))", systemImage: "xmark.circle.fill")
                }
                .buttonStyle(.plain).font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 8).padding(.vertical, 4)
                .foregroundStyle(Theme.accent).background(Theme.accent.opacity(0.13), in: Capsule())
            }
            Spacer()
            Picker("", selection: $router.mode) {
                ForEach(ActivityMode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 180)
        }
    }

    // MARK: Lists

    @ViewBuilder private var content: some View {
        let items = filtered
        if items.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "checkmark.shield").font(.system(size: 34)).foregroundStyle(Theme.accent.opacity(0.6))
                Text(store.items.isEmpty ? "Nothing yet" : "No matches").font(.system(size: 15, weight: .semibold))
                Text(store.items.isEmpty ? "When Claude tries something on your list, it shows up here."
                                         : "Try a wider time range or clear the filters.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if router.mode == .timeline {
            Timeline(items: items, selected: $router.selected)
        } else {
            Sessions(items: items, selected: $router.selected) { session = $0 }
        }
    }

    // MARK: Export

    private func copyJSON(_ items: [LogItem]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Export.json(items), forType: .string)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
    }

    private func export(_ items: [LogItem], csv: Bool) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "tagup-activity.\(csv ? "csv" : "json")"
        panel.allowedContentTypes = [csv ? .commaSeparatedText : .json]
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? (csv ? Export.csv(items) : Export.json(items)).write(to: url, atomically: true, encoding: .utf8)
    }
}

enum Export {
    static func json(_ items: [LogItem]) -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? enc.encode(items.map(\.entry))).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
    }

    static func csv(_ items: [LogItem]) -> String {
        func cell(_ s: String?) -> String { "\"" + (s ?? "").replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        let head = "time,outcome,mode,category,tool,summary,ai_summary,session,detail"
        return ([head] + items.map { i in
            let e = i.entry
            return [e.time, e.outcome, e.mode, e.category, e.tool, e.summary, e.judged, e.session, e.detail].map(cell).joined(separator: ",")
        }).joined(separator: "\n") + "\n"
    }
}

// MARK: - Charts

struct StopsChart: View {
    let items: [LogItem]
    let range: TimeRange

    private struct Bucket: Identifiable {
        let date: Date
        let group: Outcome.Group
        let count: Int
        var id: String { "\(date.timeIntervalSince1970)-\(group.rawValue)" }
    }

    var body: some View {
        let unit: Calendar.Component = range == .day ? .hour : .day
        let cal = Calendar.current
        var counts: [Date: [Outcome.Group: Int]] = [:]
        for i in items {
            let d = cal.dateInterval(of: unit, for: i.date)?.start ?? i.date
            counts[d, default: [:]][i.outcome.group, default: 0] += 1
        }
        let buckets = counts.flatMap { d, g in g.map { Bucket(date: d, group: $0.key, count: $0.value) } }
        let groups = [Outcome.Group.approved, .held, .blocked]
        return Chart(buckets) { b in
            BarMark(x: .value("When", b.date, unit: unit), y: .value("Stops", b.count))
                .foregroundStyle(by: .value("Outcome", b.group.rawValue))
                .cornerRadius(2)
        }
        .chartForegroundStyleScale(domain: groups.map(\.rawValue), range: groups.map(\.color))
        .chartLegend(position: .top, alignment: .trailing, spacing: 4)
        .chartXScale(domain: (range.start ?? items.first?.date ?? Date())...Date())
        .chartYAxis { AxisMarks(position: .leading) { _ in AxisGridLine(); AxisValueLabel() } }
    }
}

struct CategoryBars: View {
    let items: [LogItem]
    let pick: (ActionCategory) -> Void

    var body: some View {
        var c: [ActionCategory: Int] = [:]
        for i in items { if let k = i.category { c[k, default: 0] += 1 } }
        let top = c.sorted { $0.value > $1.value }.prefix(5)
        let most = top.first?.value ?? 1
        return VStack(alignment: .leading, spacing: 7) {
            if top.isEmpty {
                Text("No stops in this range.").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            ForEach(Array(top), id: \.key) { k, n in
                Button { pick(k) } label: {
                    HStack(spacing: 7) {
                        Image(systemName: k.symbol).font(.system(size: 11)).frame(width: 16).foregroundStyle(Theme.accent)
                        Text(k.title).font(.system(size: 11.5)).lineLimit(1).frame(width: 110, alignment: .leading)
                        GeometryReader { g in
                            Capsule().fill(Theme.gradient)
                                .frame(width: max(4, g.size.width * CGFloat(n) / CGFloat(most)), height: 6)
                                .frame(maxHeight: .infinity, alignment: .center)
                        }
                        Text("\(n)").font(.system(size: 11, weight: .medium)).monospacedDigit().frame(width: 26, alignment: .trailing)
                    }
                    .frame(height: 16)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Show only \(k.title.lowercased())")
            }
        }
    }
}

// MARK: - Timeline and sessions

struct Timeline: View {
    let items: [LogItem]
    @Binding var selected: Int?

    var body: some View {
        let days = Dictionary(grouping: items) { Calendar.current.startOfDay(for: $0.date) }
            .sorted { $0.key > $1.key }
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    ForEach(days, id: \.key) { day, rows in
                        Section {
                            ForEach(rows) { item in
                                LogRow(item: item, selected: selected == item.id) { selected = item.id }.id(item.id)
                            }
                        } header: {
                            HStack {
                                Text(Fmt.day(day)).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                                Spacer()
                                Text("\(rows.count)").font(.system(size: 10.5)).foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 24).padding(.vertical, 6)
                            .background(.bar)
                        }
                    }
                }
                .padding(.bottom, 16)
            }
            .onAppear { if let s = selected { proxy.scrollTo(s, anchor: .center) } }
            .onChange(of: selected) { s in if let s { withAnimation { proxy.scrollTo(s, anchor: .center) } } }
        }
    }
}

struct LogRow: View {
    let item: LogItem
    let selected: Bool
    let select: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: select) {
            HStack(spacing: 12) {
                OutcomeBadge(outcome: item.outcome, size: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).font(item.isCommand ? .system(size: 12, weight: .medium, design: .monospaced) : .system(size: 13, weight: .medium))
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        if let c = item.category {
                            Label(c.title, systemImage: c.symbol).labelStyle(.titleAndIcon)
                        }
                        Text("·")
                        Text(item.tool).lineLimit(1)
                    }
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(Fmt.clock.string(from: item.date)).font(.system(size: 11.5)).monospacedDigit()
                    Text(item.outcome.label).font(.system(size: 10.5)).foregroundStyle(item.outcome.group.color)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(selected ? Theme.accent.opacity(0.14) : (hover ? Color.primary.opacity(0.04) : .clear),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .padding(.horizontal, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// What each Claude session tried, newest session first.
struct Sessions: View {
    let items: [LogItem]
    @Binding var selected: Int?
    let only: (String) -> Void
    @State private var expanded: Set<String> = []

    var body: some View {
        let groups = Dictionary(grouping: items) { $0.session ?? "" }
            .map { (key: $0.key, rows: $0.value.sorted { $0.date > $1.date }) }
            .sorted { ($0.rows.first?.date ?? .distantPast) > ($1.rows.first?.date ?? .distantPast) }
        ScrollView {
            LazyVStack(spacing: 12) {
                ForEach(groups, id: \.key) { g in
                    Card(padding: 0) {
                        VStack(alignment: .leading, spacing: 0) {
                            sessionHeader(g.key, g.rows)
                            Divider()
                            let open = expanded.contains(g.key)
                            ForEach(open ? g.rows : Array(g.rows.prefix(4))) { item in
                                LogRow(item: item, selected: selected == item.id) { selected = item.id }
                            }
                            .padding(.vertical, 2)
                            if g.rows.count > 4 {
                                Button(open ? "Show fewer" : "Show all \(g.rows.count)") {
                                    if open { expanded.remove(g.key) } else { expanded.insert(g.key) }
                                }
                                .buttonStyle(.plain).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.accent)
                                .padding(.horizontal, 24).padding(.vertical, 8)
                            }
                        }
                    }
                }
            }
            .padding(20)
        }
    }

    private func sessionHeader(_ key: String, _ rows: [LogItem]) -> some View {
        var c: [Outcome.Group: Int] = [:]
        for r in rows { c[r.outcome.group, default: 0] += 1 }
        let first = rows.last?.date ?? Date(), last = rows.first?.date ?? Date()
        return HStack(spacing: 10) {
            Image(systemName: "bubble.left.and.text.bubble.right").font(.system(size: 15)).foregroundStyle(Theme.accent)
                .frame(width: 32, height: 32).background(Theme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
                Text(key.isEmpty ? "No session id" : "Session \(key.prefix(8))").font(.system(size: 13, weight: .semibold))
                Text("\(Fmt.day(first)), \(Fmt.clock.string(from: first)) – \(Fmt.clock.string(from: last)) · \(rows.count) action\(rows.count == 1 ? "" : "s")")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
            ForEach([Outcome.Group.approved, .held, .blocked, .passed]) { g in
                if let n = c[g], n > 0 { Pill(text: "\(n) \(g.rawValue.lowercased())", tint: g.color) }
            }
            if !key.isEmpty {
                IconButton(symbol: "line.3.horizontal.decrease.circle", help: "Show only this session") { only(key) }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }
}

// MARK: - Inspector

struct Inspector: View {
    let item: LogItem
    let close: () -> Void
    let onlySession: (String) -> Void
    @State private var copied = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top) {
                    OutcomeBadge(outcome: item.outcome, size: 40)
                    Spacer()
                    IconButton(symbol: "xmark", help: "Close") { close() }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.outcome.label.uppercased()).font(.system(size: 10.5, weight: .bold)).tracking(0.6)
                        .foregroundStyle(item.outcome.group.color)
                    Text(item.title).font(.system(size: 16, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                }
                field("When", Fmt.full.string(from: item.date))
                field("Category", item.category?.title ?? "None")
                field("Rule", Mode(rawValue: item.entry.mode)?.plain.capitalizedFirst ?? item.entry.mode)
                field("Tool", item.tool)
                if let s = item.session {
                    VStack(alignment: .leading, spacing: 3) {
                        label("Session")
                        HStack {
                            Text(s).font(.system(size: 11.5, design: .monospaced)).textSelection(.enabled).lineLimit(1)
                            Spacer()
                            Button("Filter") { onlySession(s) }.buttonStyle(.plain)
                                .font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.accent)
                        }
                    }
                }
                block("What Claude tried", item.entry.summary)
                if let j = item.entry.judged { block("AI check", j) }
                if let d = item.entry.detail { block("Details", d) }
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(Export.json([item]), forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                } label: {
                    Label(copied ? "Copied" : "Copy as JSON", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
            }
            .padding(18)
        }
        .background(Color.primary.opacity(0.02))
    }

    private func label(_ s: String) -> some View {
        Text(s).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary)
    }

    private func field(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            label(name)
            Text(value).font(.system(size: 12.5)).textSelection(.enabled)
        }
    }

    private func block(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            label(name)
            Text(value).font(.system(size: 11.5, design: .monospaced)).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
