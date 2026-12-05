// The dashboard's Rules and Settings tabs. Both edit one draft policy and share
// a save bar: nothing changes until you save with Touch ID.

#if canImport(TagupCore)
import TagupCore
#endif
import AppKit
import SwiftUI

extension Preset {
    var symbol: String {
        switch self {
        case .relaxed: return "leaf"
        case .balanced: return "scalemass"
        case .strict: return "lock.shield"
        }
    }
}

// MARK: - Rules

struct RulesView: View {
    @ObservedObject var model: SettingsModel

    private let columns = [GridItem(.flexible(), spacing: 12, alignment: .top), GridItem(.flexible(), spacing: 12, alignment: .top)]

    var body: some View {
        VStack(spacing: 0) {
            MaybeScroll {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Rules").font(.system(size: 24, weight: .bold))
                        Text("Choose where Claude has to stop and get your Touch ID.")
                            .font(.system(size: 13)).foregroundStyle(.secondary)
                    }

                    section("Starting point") {
                        HStack(spacing: 12) {
                            ForEach(Preset.allCases, id: \.self) { p in
                                PresetCard(preset: p, selected: model.policy.preset == p.rawValue) {
                                    model.applyPreset(p.rawValue)
                                }
                            }
                        }
                        if model.policy.preset == nil {
                            Label("Custom mix. Pick a starting point to reset the stops below.", systemImage: "slider.horizontal.3")
                                .font(.system(size: 11.5)).foregroundStyle(.secondary)
                        }
                    }

                    section("Big moves") {
                        grid(ActionCategory.bigMoves)
                    }

                    section("Quiet changes") {
                        Text("Easy to miss in a long session, and hard to notice afterwards.")
                            .font(.system(size: 11.5)).foregroundStyle(.secondary)
                        grid(ActionCategory.quiet)
                        if !model.policy.smart.enabled {
                            Label("“Not what you asked” needs the AI check (Settings).", systemImage: "sparkles")
                                .font(.system(size: 11.5)).foregroundStyle(.secondary)
                        }
                        if !model.policy.customRules.isEmpty {
                            let n = model.policy.customRules.count
                            Label("\(n) custom rule\(n == 1 ? "" : "s") also apply (edit them in policy.json).",
                                  systemImage: ActionCategory.custom.symbol)
                                .font(.system(size: 11.5)).foregroundStyle(.secondary)
                        }
                    }

                    section("Grace window") {
                        Card {
                            HStack(spacing: 14) {
                                Image(systemName: "timer").font(.system(size: 18)).foregroundStyle(Theme.accent)
                                    .frame(width: 36, height: 36).background(Theme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(model.policy.defaultGraceSeconds == 0
                                         ? "“Touch” asks every time"
                                         : "One touch covers \(PromptText.duration(model.policy.defaultGraceSeconds))")
                                        .font(.system(size: 13, weight: .semibold))
                                    Text("For categories set to Touch: after you approve, more actions of the same kind in that Claude session go through without asking.")
                                        .font(.system(size: 11.5)).foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer()
                                Stepper("", value: Binding(get: { model.policy.defaultGraceSeconds },
                                                           set: { model.setGrace($0) }),
                                        in: 0...3600, step: 60)
                                    .labelsHidden()
                            }
                        }
                    }
                }
                .padding(.horizontal, 24).padding(.top, 8).padding(.bottom, 24)
            }
            SaveBar(model: model)
        }
    }

    private func grid(_ cats: [ActionCategory]) -> some View {
        LazyVGrid(columns: columns, spacing: 12) {
            ForEach(cats, id: \.self) { c in
                CategoryCard(category: c, mode: model.policy.rule(for: c).mode,
                             changed: model.policy.rule(for: c).mode != model.original.rule(for: c).mode) {
                    model.setMode(c, $0)
                }
            }
        }
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased()).font(.system(size: 10.5, weight: .semibold)).tracking(0.6).foregroundStyle(.secondary)
            content()
        }
    }
}

struct PresetCard: View {
    let preset: Preset
    let selected: Bool
    let pick: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: pick) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: preset.symbol).font(.system(size: 16, weight: .medium))
                        .foregroundStyle(selected ? .white : Theme.accent)
                        .frame(width: 32, height: 32)
                        .background(selected ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Theme.accent.opacity(0.12)),
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    Spacer()
                    if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent) }
                }
                Text(preset.rawValue.capitalized).font(.system(size: 13, weight: .semibold))
                Text(preset.plain).font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 128, alignment: .topLeading)
            .background(.background.opacity(hover || selected ? 0.9 : 0.55), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(selected ? Theme.accent : Color.primary.opacity(0.08), lineWidth: selected ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

struct CategoryCard: View {
    let category: ActionCategory
    let mode: Mode
    let changed: Bool
    let set: (Mode) -> Void

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: category.symbol).font(.system(size: 15, weight: .medium))
                        .foregroundStyle(mode.tint == .gray ? Color.secondary : mode.tint)
                        .frame(width: 32, height: 32)
                        .background((mode.tint == .gray ? Color.secondary : mode.tint).opacity(0.12),
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(category.title).font(.system(size: 13, weight: .semibold))
                            if changed { Pill(text: "unsaved", tint: Theme.held) }
                        }
                        Text(category.plain).font(.system(size: 11)).foregroundStyle(.secondary)
                            .lineLimit(2, reservesSpace: true).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                ModeControl(mode: mode, set: set)
                Text(mode.plain.capitalizedFirst).font(.system(size: 10.5)).foregroundStyle(.tertiary)
            }
        }
    }
}

/// Allow · Touch · Always · Deny, as one capsule with a sliding highlight.
struct ModeControl: View {
    let mode: Mode
    let set: (Mode) -> Void
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Mode.allCases, id: \.self) { m in
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) { set(m) }
                } label: {
                    Text(m.short)
                        .font(.system(size: 11.5, weight: m == mode ? .semibold : .medium))
                        .foregroundStyle(m == mode ? Color.white : Color.secondary)
                        .frame(maxWidth: .infinity).padding(.vertical, 5)
                        .background {
                            if m == mode {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(m == .allow ? AnyShapeStyle(Color.gray) : (m == .deny ? AnyShapeStyle(Theme.blocked) : AnyShapeStyle(Theme.gradient)))
                                    .matchedGeometryEffect(id: "sel", in: ns)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

// MARK: - Save bar

struct SaveBar: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: model.dirty ? "pencil.circle.fill" : "lock.fill")
                .foregroundStyle(model.dirty ? Theme.held : Color.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(headline).font(.system(size: 12, weight: .semibold))
                Text(model.status.isEmpty ? model.saveTarget : model.status)
                    .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button("Revert") { model.revert() }.disabled(!model.dirty || model.busy)
            Button { model.save() } label: { Label("Save with Touch ID", systemImage: "touchid") }
                .buttonStyle(AccentButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(!model.dirty || model.busy)
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private var headline: String {
        if model.busy { return "Waiting for Touch ID…" }
        guard model.dirty else { return "Policy is saved" }
        let n = model.changedStops
        return n > 0 ? "\(n) stop\(n == 1 ? "" : "s") changed" : "Unsaved changes"
    }
}

// MARK: - Settings

struct SettingsTabView: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var store: TagupStore
    let actions: AppActions

    var body: some View {
        VStack(spacing: 0) {
            MaybeScroll {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Settings").font(.system(size: 24, weight: .bold))
                        Text("How tagup asks, and what it can use to decide.").font(.system(size: 13)).foregroundStyle(.secondary)
                    }

                    SettingsCard(symbol: "sparkles", title: "AI check",
                                 subtitle: "A fast Claude model reads browser and desktop actions, writes the dialog's one-liner, and can add a stop the rules missed. It can never remove one.") {
                        Toggle("Turn on the AI check", isOn: $model.policy.smart.enabled).toggleStyle(.switch)
                        HStack {
                            Label(model.hasKey ? "API key saved" : "No API key yet",
                                  systemImage: model.hasKey ? "key.fill" : "key")
                                .foregroundStyle(model.hasKey ? Color.secondary : Theme.held)
                            Spacer()
                            Button(model.hasKey ? "Replace key…" : "Add API key…") { model.setKey() }
                        }
                        Stepper("Give up after \(model.policy.smart.timeoutSeconds) s and use the rules",
                                value: $model.policy.smart.timeoutSeconds, in: 1...10)
                            .disabled(!model.policy.smart.enabled)
                    }

                    SettingsCard(symbol: "touchid", title: "Prompts",
                                 subtitle: "What happens when Claude is waiting on you.") {
                        Stepper("Decline if not answered in \(model.policy.promptTimeoutSeconds) s",
                                value: $model.policy.promptTimeoutSeconds, in: 5...90, step: 5)
                        Toggle("Accept my login password when Touch ID can't be used", isOn: $model.policy.allowPasswordFallback)
                            .toggleStyle(.switch)
                        if model.policy.allowPasswordFallback {
                            Label("Weaker: anyone who knows the password, including over screen sharing, can approve.",
                                  systemImage: "exclamationmark.triangle.fill")
                                .font(.system(size: 11)).foregroundStyle(Theme.held)
                        }
                    }

                    SettingsCard(symbol: "desktopcomputer", title: "This Mac", subtitle: nil) {
                        row("Claude Code hook", hookText, ok: store.guarding)
                        row("Last hook run", HookCheck.lastRun().map { $0.formatted(.relative(presentation: .named)) }
                            ?? "Not yet", ok: true)
                        ForEach(store.hook.warnings, id: \.self) { w in
                            Label(w, systemImage: "exclamationmark.triangle.fill")
                                .font(.system(size: 11.5)).foregroundStyle(Theme.held)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        row("Policy in effect", store.sourceLabel, ok: true)
                        row("Policy file", store.source == .user ? Policy.userPath : Policy.systemPath, ok: true, mono: true)
                        row("Version", tagupVersion, ok: true)
                        HStack {
                            Button("Show decision log in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Audit.file]) }
                            Button("Show welcome again") { actions.showWelcome() }
                        }
                        Text("Every decision is also in the macOS unified log (subsystem \(Audit.subsystem)), which Claude can't edit.")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 24).padding(.top, 8).padding(.bottom, 24)
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            SaveBar(model: model)
        }
    }

    private var hookText: String {
        switch store.hook.install {
        case .managed: return "Installed in managed settings"
        case .userSettings: return "In your user settings only"
        case .missing: return "Not installed. Run ./install.sh"
        }
    }

    private func row(_ name: String, _ value: String, ok: Bool, mono: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(name).foregroundStyle(.secondary).frame(width: 140, alignment: .leading)
            Text(value).font(mono ? .system(size: 11.5, design: .monospaced) : .system(size: 12.5))
                .foregroundStyle(ok ? Color.primary : Theme.held).textSelection(.enabled)
            Spacer()
        }
        .font(.system(size: 12.5))
    }
}

struct SettingsCard<Content: View>: View {
    let symbol: String
    let title: String
    let subtitle: String?
    @ViewBuilder var content: Content

    var body: some View {
        Card(padding: 16) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: symbol).font(.system(size: 16, weight: .medium)).foregroundStyle(Theme.accent)
                    .frame(width: 34, height: 34).background(Theme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.system(size: 14, weight: .semibold))
                        if let subtitle {
                            Text(subtitle).font(.system(size: 11.5)).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    content
                }
            }
        }
    }
}

/// A vertical ScrollView, except under `tagup ui-snapshot`, whose offscreen
/// capture can't see scroll view contents.
struct MaybeScroll<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        if uiSnapshotMode {
            Color.clear.overlay(alignment: .top) { content.fixedSize(horizontal: false, vertical: true) }.clipped()
        } else {
            ScrollView { content }
        }
    }
}
