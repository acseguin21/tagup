// Shared look for the menu bar panel, dashboard and welcome: Apple-native
// materials and SF Symbols with one accent, electric indigo.

#if canImport(TagupCore)
import TagupCore
#endif
import AppKit
import SwiftUI

enum Theme {
    static let accent = Color(red: 0.42, green: 0.36, blue: 1.0)          // #6B5CFF
    static let accentDeep = Color(red: 0.29, green: 0.22, blue: 0.86)     // #4A38DB
    static let nsAccent = NSColor(red: 0.42, green: 0.36, blue: 1.0, alpha: 1)
    static let gradient = LinearGradient(colors: [Color(red: 0.55, green: 0.45, blue: 1.0), accentDeep],
                                         startPoint: .topLeading, endPoint: .bottomTrailing)
    static let approved = Color(red: 0.20, green: 0.74, blue: 0.45)
    static let held = Color(red: 1.0, green: 0.62, blue: 0.10)
    static let blocked = Color(red: 0.96, green: 0.27, blue: 0.33)
    static let passed = Color.secondary
}

// MARK: - Outcomes

/// What tagup did with one action, as the decision log spells it.
enum Outcome: String, CaseIterable {
    case approved, denied, timedOut = "timed-out", unavailable, blocked = "blocked-by-policy"
    case grace, allowed = "allowed-by-policy", error

    init(_ raw: String) { self = Outcome(rawValue: raw) ?? .error }

    enum Group: String, CaseIterable, Identifiable {
        case approved = "Approved", held = "Held", blocked = "Blocked", passed = "Passed"
        var id: String { rawValue }
        var color: Color {
            switch self {
            case .approved: return Theme.approved
            case .held: return Theme.held
            case .blocked: return Theme.blocked
            case .passed: return Color.gray
            }
        }
        var symbol: String {
            switch self {
            case .approved: return "checkmark.shield.fill"
            case .held: return "hand.raised.fill"
            case .blocked: return "xmark.shield.fill"
            case .passed: return "arrow.right.circle"
            }
        }
        /// Approved, held and blocked are the times tagup actually stepped in.
        var isStop: Bool { self != .passed }
    }

    var group: Group {
        switch self {
        case .approved: return .approved
        case .denied, .timedOut, .unavailable, .error: return .held
        case .blocked: return .blocked
        case .grace, .allowed: return .passed
        }
    }

    var label: String {
        switch self {
        case .approved: return "Approved"
        case .denied: return "Declined"
        case .timedOut: return "Timed out"
        case .unavailable: return "Touch ID unavailable"
        case .blocked: return "Blocked by policy"
        case .grace: return "Covered by a recent touch"
        case .allowed: return "Allowed by policy"
        case .error: return "Error"
        }
    }

    var symbol: String {
        switch self {
        case .timedOut: return "clock.badge.xmark"
        case .unavailable: return "exclamationmark.triangle.fill"
        case .grace: return "clock.arrow.circlepath"
        default: return group.symbol
        }
    }
}

// MARK: - Categories

extension ActionCategory {
    var title: String {
        switch self {
        case .computerUse: return "Desktop control"
        case .browser: return "Browser"
        case .gitPush: return "Git push"
        case .githubWrite: return "GitHub changes"
        case .destructiveShell: return "Destructive commands"
        case .deploy: return "Deploys"
        case .install: return "Installs"
        case .sendMessage: return "Sending messages"
        case .money: return "Money"
        case .secrets: return "Secrets & credentials"
        case .outsideProject: return "Files outside the project"
        case .system: return "System & startup"
        case .claudeSetup: return "Claude's own setup"
        case .database: return "Databases"
        case .accountData: return "Your accounts' data"
        case .sharing: return "Sharing & permissions"
        case .dataLeaving: return "Data leaving your Mac"
        case .offTask: return "Not what you asked"
        case .custom: return "Your rules"
        }
    }

    var symbol: String {
        switch self {
        case .computerUse: return "desktopcomputer"
        case .browser: return "safari"
        case .gitPush: return "arrow.up.circle"
        case .githubWrite: return "arrow.triangle.pull"
        case .destructiveShell: return "trash"
        case .deploy: return "icloud.and.arrow.up"
        case .install: return "shippingbox"
        case .sendMessage: return "paperplane"
        case .money: return "creditcard"
        case .secrets: return "key.fill"
        case .outsideProject: return "folder.badge.questionmark"
        case .system: return "gearshape.2"
        case .claudeSetup: return "wrench.and.screwdriver"
        case .database: return "cylinder.split.1x2"
        case .accountData: return "person.crop.rectangle.stack"
        case .sharing: return "link"
        case .dataLeaving: return "arrow.up.forward.app"
        case .offTask: return "scope"
        case .custom: return "slider.horizontal.3"
        }
    }

    static var editable: [ActionCategory] { allCases.filter { $0 != .custom } }
    /// Pushes, deploys, deletes: the obvious moves.
    static var bigMoves: [ActionCategory] { editable.filter { !quiet.contains($0) } }
}

extension Mode {
    var short: String {
        switch self {
        case .allow: return "Allow"
        case .touch: return "Touch"
        case .touchAlways: return "Always"
        case .deny: return "Deny"
        }
    }
    var tint: Color {
        switch self {
        case .allow: return Color.gray
        case .touch: return Theme.accent
        case .touchAlways: return Theme.accentDeep
        case .deny: return Theme.blocked
        }
    }
}

// MARK: - Building blocks

/// The tagup mark: a fingerprint on an indigo shield tile.
struct ShieldMark: View {
    var size: CGFloat = 36
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).fill(Theme.gradient)
            Image(systemName: "shield.fill")
                .font(.system(size: size * 0.62, weight: .regular))
                .foregroundStyle(.white.opacity(0.18))
            Image(systemName: "touchid")
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .shadow(color: Theme.accent.opacity(0.35), radius: size * 0.18, y: size * 0.06)
    }
}

/// A rounded panel on a translucent material, the base of every card.
struct Card<Content: View>: View {
    var padding: CGFloat = 14
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background.opacity(0.55), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.08)))
    }
}

/// A small capsule label ("balanced", "AI check on").
struct Pill: View {
    let text: String
    var symbol: String? = nil
    var tint: Color = .secondary
    var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol).font(.system(size: 9, weight: .bold)) }
            Text(text).font(.system(size: 11, weight: .medium))
        }
        .padding(.horizontal, 8).padding(.vertical, 3)
        .foregroundStyle(tint)
        .background(tint.opacity(0.13), in: Capsule())
    }
}

/// An outcome icon in a tinted circle.
struct OutcomeBadge: View {
    let outcome: Outcome
    var size: CGFloat = 26
    var body: some View {
        Image(systemName: outcome.symbol)
            .font(.system(size: size * 0.48, weight: .semibold))
            .foregroundStyle(outcome.group.color)
            .frame(width: size, height: size)
            .background(outcome.group.color.opacity(0.15), in: Circle())
    }
}

/// A big number with a label, for counts.
struct StatTile: View {
    let value: Int
    let label: String
    let tint: Color
    var symbol: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                if let symbol { Image(systemName: symbol).font(.system(size: 10, weight: .semibold)) }
                Text(label).font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(tint)
            Text("\(value)")
                .font(.system(size: 22, weight: .semibold, design: .rounded))
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A softly pulsing dot for live status.
struct LiveDot: View {
    var color: Color = Theme.approved
    @State private var on = false
    var body: some View {
        Circle().fill(color).frame(width: 7, height: 7)
            .background(Circle().fill(color.opacity(0.35)).scaleEffect(on ? 2.4 : 1).opacity(on ? 0 : 1))
            .onAppear { withAnimation(.easeOut(duration: 1.6).repeatForever(autoreverses: false)) { on = true } }
    }
}

/// Wraps NSVisualEffectView for the sidebar and window backgrounds.
struct VisualEffect: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .sidebar
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = .behindWindow
        v.state = .followsWindowActiveState
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) { v.material = material }
}

/// A prominent indigo button.
struct AccentButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 14).padding(.vertical, 7)
            .foregroundStyle(.white)
            .background(Theme.gradient.opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.4),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

enum Fmt {
    static let clock: DateFormatter = { let f = DateFormatter(); f.timeStyle = .short; return f }()
    static let full: DateFormatter = { let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .medium; return f }()
    static let dayTitle: DateFormatter = { let f = DateFormatter(); f.dateFormat = "EEEE, MMM d"; return f }()
    static let relative: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter(); f.unitsStyle = .abbreviated; return f
    }()

    static func when(_ d: Date) -> String {
        Date().timeIntervalSince(d) < 60 ? "just now" : relative.localizedString(for: d, relativeTo: Date())
    }
    static func day(_ d: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return "Today" }
        if cal.isDateInYesterday(d) { return "Yesterday" }
        return dayTitle.string(from: d)
    }
}
