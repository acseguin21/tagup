import CryptoKit
import Foundation

/// Remembers a recent approval per (Claude session, category), so one Touch ID
/// covers a burst of computer-use calls without unlocking other categories.
///
/// Stored in a 0700 folder under the user's Caches. Code running as the user can
/// forge these files; that's documented, and `touch-always` or a grace
/// of 0 avoids them entirely.
public enum Grace {
    public static var dir: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("tagup", isDirectory: true)
    }

    static func file(session: String, key: String) -> URL {
        dir.appendingPathComponent(sha256Hex(Data("\(session)\u{0}\(key)".utf8)))
    }

    /// Lowercase hex SHA-256, the same form `shasum -a 256` prints.
    public static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public static func isFresh(session: String?, key: String, seconds: Int) -> Bool {
        guard seconds > 0, let s = session, !s.isEmpty else { return false }
        let url = file(session: s, key: key)
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              (attrs[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
              let perms = attrs[.posixPermissions] as? NSNumber, perms.intValue & 0o077 == 0,
              let text = try? String(contentsOf: url, encoding: .utf8),
              let stamp = TimeInterval(text.trimmingCharacters(in: .whitespacesAndNewlines))
        else { return false }
        let age = Date().timeIntervalSince1970 - stamp
        return age >= 0 && age < TimeInterval(seconds)
    }

    public static func remember(session: String?, key: String, seconds: Int) {
        guard seconds > 0, let s = session, !s.isEmpty else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true,
                                attributes: [.posixPermissions: 0o700])
        fm.createFile(atPath: file(session: s, key: key).path,
                      contents: Data(String(Date().timeIntervalSince1970).utf8),
                      attributes: [.posixPermissions: 0o600])
    }
}

/// The last URL Claude opened in the browser, per session, so a later click on
/// that page can be judged by it. Same folder and permissions as the grace cache.
public enum PageMemory {
    public static func last(session: String?) -> String? {
        guard let s = session, !s.isEmpty else { return nil }
        let url = Grace.file(session: s, key: "page")
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              (attrs[.ownerAccountID] as? NSNumber)?.uint32Value == getuid()
        else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    public static func remember(session: String?, url: String) {
        guard let s = session, !s.isEmpty else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: Grace.dir, withIntermediateDirectories: true,
                                attributes: [.posixPermissions: 0o700])
        fm.createFile(atPath: Grace.file(session: s, key: "page").path,
                      contents: Data(url.prefix(2048).utf8), attributes: [.posixPermissions: 0o600])
    }
}
