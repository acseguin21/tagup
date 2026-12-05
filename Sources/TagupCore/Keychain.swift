import Foundation

/// Secrets in the login keychain, such as the AI check's API key.
///
/// Uses /usr/bin/security rather than the Security framework on purpose. An item
/// stays readable, without a prompt, by the program that created it. That's
/// /usr/bin/security, whose Apple signature doesn't change. A source build of
/// tagup is ad-hoc signed, so it would look like a new program after every
/// update and macOS would ask for keychain access again.
enum Keychain {
    static let tool = "/usr/bin/security"

    static func read(account: String) -> String? {
        guard let r = ChildProcess.run(tool, ["find-generic-password", "-s", Identity.id, "-a", account, "-w"],
                                       timeout: 3),
              r.status == 0 else { return nil }
        let value = r.output.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    /// Adds or replaces the item, then reads it back to confirm. The secret goes
    /// in on stdin (`security -i`), so it never shows up in a process listing,
    /// and only ASCII letters, digits, "-" and "_" are accepted, so it can't
    /// change the command around it.
    static func save(_ secret: String, account: String) -> Bool {
        guard isPlainToken(secret), isPlainToken(account) else { return false }
        _ = ChildProcess.run(tool, ["-i"],
                             input: "add-generic-password -U -s \(Identity.id) -a \(account) -w \(secret)\n",
                             timeout: 60)
        return read(account: account) == secret
    }

    static func isPlainToken(_ s: String) -> Bool {
        !s.isEmpty && s.unicodeScalars.allSatisfy {
            $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_")
        }
    }
}
