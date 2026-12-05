import Foundation
import os

/// Records every tagup decision in two places:
/// - the macOS unified log (subsystem `Identity.id`), which code running
///   as the user can't edit or erase: the trustworthy record;
/// - a JSON-lines file under ~/Library/Logs for easy reading with
///   `tagup log`. That file is convenient, not tamper-proof.
public enum Audit {
    public static let subsystem = Identity.id
    static let logger = Logger(subsystem: subsystem, category: "decision")
    static let tamperLogger = Logger(subsystem: subsystem, category: "tamper")

    public static var file: URL {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/tagup/decisions.jsonl")
    }

    public struct Entry: Codable {
        public var time: String
        public var outcome: String      // approved | denied | timed-out | unavailable | grace | blocked-by-policy | error
        public var mode: String
        public var category: String?
        public var tool: String
        public var summary: String
        public var session: String?
        public var detail: String?
        public var source: String       // claude-code-hook | agent
        /// The AI judge's few words ("place an order on amazon"), when it ran.
        public var judged: String?

        /// When it happened, parsed from `time`.
        public var date: Date? { Audit.timeFormat.date(from: time) }
    }

    static let timeFormat: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    public static func record(outcome: String, mode: Mode, category: ActionCategory?, tool: String,
                              summary: String, session: String?, detail: String? = nil,
                              judged: String? = nil, source: String = "claude-code-hook") {
        let cat = category?.rawValue ?? "-"
        logger.log("""
            \(outcome, privacy: .public) mode=\(mode.rawValue, privacy: .public) \
            category=\(cat, privacy: .public) tool=\(tool, privacy: .public) \
            source=\(source, privacy: .public) summary=\(summary, privacy: .public) \
            detail=\(detail ?? "", privacy: .public)
            """)

        let entry = Entry(time: timeFormat.string(from: Date()), outcome: outcome, mode: mode.rawValue,
                          category: category?.rawValue, tool: tool, summary: summary,
                          session: session, detail: detail, source: source, judged: judged)
        guard var line = try? JSONEncoder().encode(entry) else { return }
        line.append(0x0A)
        let fm = FileManager.default
        try? fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let h = try? FileHandle(forWritingTo: file) {
            h.seekToEndOfFile(); h.write(line); try? h.close()
        } else {
            fm.createFile(atPath: file.path, contents: line, attributes: [.posixPermissions: 0o600])
        }
    }

    public static func tamper(_ message: String) {
        tamperLogger.fault("\(message, privacy: .public)")
    }

    public static func recent(_ n: Int) -> [Entry] {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        let dec = JSONDecoder()
        return text.split(separator: "\n").suffix(n).compactMap {
            try? dec.decode(Entry.self, from: Data($0.utf8))
        }
    }
}
