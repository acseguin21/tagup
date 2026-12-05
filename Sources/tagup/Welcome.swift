// First launch: what tagup does, how strict to be, and a test stop.

#if canImport(TagupCore)
import TagupCore
#endif
import SwiftUI

struct WelcomeView: View {
    @ObservedObject var settings: SettingsModel
    let actions: AppActions
    @State var page = 0
    @State private var pick: Preset?
    @State private var note: String?
    @State private var tested = false

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                switch page {
                case 0: intro
                case 1: strictness
                default: tryIt
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 44).padding(.top, 16)
            .transition(.opacity)

            HStack {
                HStack(spacing: 6) {
                    ForEach(0..<3) { i in
                        Capsule().fill(i == page ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Color.primary.opacity(0.15)))
                            .frame(width: i == page ? 18 : 6, height: 6)
                    }
                }
                Spacer()
                if page > 0 { Button("Back") { go(page - 1) }.disabled(settings.busy) }
                primary
            }
            .padding(.horizontal, 28).padding(.vertical, 18)
        }
        .frame(width: 640, height: 540)
        .background(
            ZStack {
                VisualEffect(material: .underWindowBackground)
                RadialGradient(colors: [Theme.accent.opacity(0.22), .clear], center: .top, startRadius: 0, endRadius: 420)
            }
            .ignoresSafeArea()
        )
        .tint(Theme.accent)
        .onAppear { pick = settings.policy.preset.flatMap(Preset.init(rawValue:)) }
    }

    @ViewBuilder private var primary: some View {
        switch page {
        case 0:
            Button("Get started") { go(1) }.buttonStyle(AccentButtonStyle())
        case 1:
            let current = settings.original.preset.flatMap(Preset.init(rawValue:))
            if let pick, pick != current {
                Button { save(pick) } label: { Label("Save with Touch ID", systemImage: "touchid") }
                    .buttonStyle(AccentButtonStyle()).disabled(settings.busy)
            } else {
                Button("Keep \(current?.rawValue ?? "current")") { go(2) }.buttonStyle(AccentButtonStyle())
            }
        default:
            Button("Done") { actions.closeWelcome() }.buttonStyle(AccentButtonStyle())
        }
    }

    private func go(_ p: Int) {
        note = nil
        withAnimation(.easeInOut(duration: 0.2)) { page = p }
    }

    private func save(_ p: Preset) {
        settings.applyPreset(p.rawValue)
        settings.save { ok in
            if ok { go(2) } else { note = settings.status; settings.revert() }
        }
    }

    // MARK: Pages

    private var intro: some View {
        VStack(spacing: 18) {
            ShieldMark(size: 84)
            VStack(spacing: 6) {
                Text("Claude asks. Your finger decides.").font(.system(size: 26, weight: .bold))
                Text("Claude Code works on its own. tagup makes it stop and get your Touch ID before the moves that matter.")
                    .font(.system(size: 13.5)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 14) {
                feature("hand.raised.fill", "Stops before risky moves",
                        "Pushes, deletes, deploys, payments, messages, and taking over your browser or desktop.")
                feature("touchid", "Only your finger says yes",
                        "The real macOS Touch ID sheet. Claude can't click it, fake it or talk its way past it.")
                feature("waveform.path.ecg", "Everything on the record",
                        "Every stop is logged, and you can search it from the menu bar.")
            }
            .padding(.top, 6)
        }
    }

    private var strictness: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("How strict should tagup be?").font(.system(size: 22, weight: .bold))
                Text("You can fine-tune each kind of action later under Rules.")
                    .font(.system(size: 13)).foregroundStyle(.secondary)
            }
            HStack(spacing: 12) {
                ForEach(Preset.allCases, id: \.self) { p in
                    PresetCard(preset: p, selected: pick == p) { pick = p }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            if let note {
                Label(note, systemImage: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(Theme.held)
            } else if settings.busy {
                Label("Waiting for Touch ID…", systemImage: "touchid").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    private var tryIt: some View {
        VStack(spacing: 18) {
            Image(systemName: "touchid").font(.system(size: 58, weight: .light)).foregroundStyle(Theme.gradient)
            VStack(spacing: 6) {
                Text("Here's what a stop looks like").font(.system(size: 22, weight: .bold))
                Text("When Claude tries something on your list, macOS asks for your fingerprint and says what Claude wants to do.")
                    .font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                note = nil
                actions.testStop { r in
                    tested = true
                    note = r == .approved ? "That's it. Nothing ran, it was only a test." : "Closed. Declining a real stop blocks the action."
                }
            } label: { Label("Show a test stop", systemImage: "hand.tap") }
                .controlSize(.large)
            if let note { Text(note).font(.system(size: 12)).foregroundStyle(tested ? Theme.approved : .secondary) }
            Spacer()
            HStack(spacing: 8) {
                Image(systemName: "menubar.arrow.up.rectangle").foregroundStyle(Theme.accent)
                Text("tagup lives in your menu bar. Click the fingerprint to see what it's been doing.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
    }

    private func feature(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.accent)
                .frame(width: 34, height: 34).background(Theme.accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(text).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }
}
