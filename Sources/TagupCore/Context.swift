import Foundation

/// "How much" for the dialog: how many files a delete hits, how many changes a
/// reset throws away, how many people a message reaches. Counting stops after
/// about a second; the dialog then says what it got to, or "amount unknown".
public enum Amount {

    public static func line(for d: Decision, tool: String, input: [String: Any], cwd: String?,
                            budget: TimeInterval = 1) -> String? {
        let deadline = Date().addingTimeInterval(budget)
        let cats = Set(d.classification.categories)
        if tool == "Bash", let cmd = input["command"] as? String {
            return shell(cmd, cats: cats, cwd: cwd, deadline: deadline)
        }
        if let n = recipients(input), n > 0, cats.contains(.sendMessage) {
            return "🔢 reaches \(n) \(n == 1 ? "person" : "people")"
        }
        if let n = items(input), n > 1, !cats.isDisjoint(with: [.accountData, .money, .database, .githubWrite]) {
            return "🔢 \(n) items at once"
        }
        if tool == "MultiEdit", let edits = input["edits"] as? [Any] {
            return "🔢 \(edits.count) edit\(edits.count == 1 ? "" : "s") to one file"
        }
        if tool == "Write", let raw = input["file_path"] as? String {
            let p = Sensitive.resolve(raw, cwd: cwd)
            if let text = try? String(contentsOfFile: p, encoding: .utf8) {
                let n = text.split(separator: "\n", omittingEmptySubsequences: false).count
                return "🔢 replaces an existing \(n)-line file"
            }
            return "🔢 creates a new file"
        }
        if cats.contains(.database) || cats.contains(.accountData) { return "🔢 amount unknown" }
        return nil
    }

    // MARK: Shell

    static func shell(_ cmd: String, cats: Set<ActionCategory>, cwd: String?, deadline: Date) -> String? {
        // Throwing away uncommitted work: count what git says is changed.
        if Classifier.matches(cmd, #"\bgit\b[^;&|\n]*\b(reset\b[^;&|\n]*--hard|checkout\s+(--\s+)?\.\s*($|[;&|])|restore\s+(--\S+\s+)*\.\s*($|[;&|])|stash\s+(drop|clear))"#),
           let cwd {
            let left = max(0.2, deadline.timeIntervalSinceNow)
            guard let out = GitPreview.git(cwd, ["status", "--porcelain"], timeout: left) else { return "🔢 no uncommitted changes to lose" }
            let n = out.split(separator: "\n").count
            return "🔢 throws away changes in \(n) file\(n == 1 ? "" : "s")"
        }
        if Classifier.matches(cmd, #"\bgit\b[^;&|\n]*\bclean\b"#), let cwd {
            let flags = Classifier.matches(cmd, #"clean\b[^;&|\n]*-[a-z]*x"#) ? ["-x"] : []
            let dirs = Classifier.matches(cmd, #"clean\b[^;&|\n]*-[a-z]*d"#) ? ["-d"] : []
            let left = max(0.2, deadline.timeIntervalSinceNow)
            let n = GitPreview.git(cwd, ["clean", "-n"] + dirs + flags, timeout: left)?.split(separator: "\n").count ?? 0
            return "🔢 deletes \(n) untracked item\(n == 1 ? "" : "s")"
        }
        if let table = noWhereTable(cmd) { return "🔢 every row in \(table)" }

        // rm, rmdir, unlink, shred: count what's really there.
        let targets = deleteTargets(cmd)
        if !targets.isEmpty {
            var paths: [String] = []
            for t in targets { paths += expand(Sensitive.resolve(t, cwd: cwd)) }
            guard !paths.isEmpty else { return "🔢 nothing there to delete" }
            let (files, bytes, done) = count(paths, deadline: deadline)
            if done && files == 0 {
                return "🔢 deletes \(paths.count) empty folder\(paths.count == 1 ? "" : "s")"
            }
            let size = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
            return done ? "🔢 deletes \(files) file\(files == 1 ? "" : "s") (\(size))"
                        : "🔢 deletes more than \(files) files (still counting after 1 s)"
        }
        if Classifier.matches(cmd, #"\bfind\b[^;&|\n]*-delete|\bxargs\b[^;&|\n]*\brm\b"#) { return "🔢 amount unknown" }
        if cats.contains(.database) || cats.contains(.accountData) { return "🔢 amount unknown" }
        return nil
    }

    /// Arguments of rm, rmdir, unlink, shred and srm.
    static func deleteTargets(_ cmd: String) -> [String] {
        var out: [String] = []
        for segment in cmd.components(separatedBy: CharacterSet(charactersIn: ";&|\n()")) {
            var words = segment.split(whereSeparator: \.isWhitespace).map(String.init)
            while let w = words.first, ["sudo", "env", "nohup", "time", "command"].contains(w) || w.contains("=") { words.removeFirst() }
            guard let verb = words.first.map({ ($0 as NSString).lastPathComponent }),
                  ["rm", "rmdir", "unlink", "shred", "srm"].contains(verb) else { continue }
            out += words.dropFirst().filter { !$0.hasPrefix("-") }
        }
        return out
    }

    /// Glob expansion (rm *.log); a path with no wildcard is kept if it exists.
    static func expand(_ pattern: String) -> [String] {
        guard pattern.contains(where: { "*?[".contains($0) }) else {
            return FileManager.default.fileExists(atPath: pattern) ? [pattern] : []
        }
        var g = glob_t()
        defer { globfree(&g) }
        guard glob(pattern, 0, nil, &g) == 0 else { return [] }
        return (0..<Int(g.gl_pathc)).compactMap { g.gl_pathv[$0].map { String(cString: $0) } }
    }

    /// Files and bytes under the paths, until the deadline.
    static func count(_ paths: [String], deadline: Date) -> (Int, Int64, Bool) {
        var files = 0, bytes: Int64 = 0
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
        for p in paths {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: p, isDirectory: &isDir) else { continue }
            if !isDir.boolValue {
                files += 1
                bytes += ((try? fm.attributesOfItem(atPath: p))?[.size] as? NSNumber)?.int64Value ?? 0
                continue
            }
            guard let e = fm.enumerator(at: URL(fileURLWithPath: p), includingPropertiesForKeys: keys,
                                        options: [], errorHandler: { _, _ in true }) else { continue }
            for case let url as URL in e {
                let v = try? url.resourceValues(forKeys: Set(keys))
                if v?.isRegularFile == true { files += 1; bytes += Int64(v?.fileSize ?? 0) }
                if files % 256 == 0, Date() > deadline { return (files, bytes, false) }
            }
        }
        return (files, bytes, true)
    }

    /// The table in a DELETE or UPDATE with no WHERE clause.
    static func noWhereTable(_ cmd: String) -> String? {
        for pattern in [#"\bdelete\s+from\s+([\w."`\[\]]+)\s*(;|"|'|$)"#, #"\bupdate\s+([\w."`\[\]]+)\s+set\b(?![^;"']*\bwhere\b)"#] {
            guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
                  let m = re.firstMatch(in: cmd, range: NSRange(cmd.startIndex..., in: cmd)),
                  let r = Range(m.range(at: 1), in: cmd) else { continue }
            return String(cmd[r]).trimmingCharacters(in: CharacterSet(charactersIn: "\"`[]"))
        }
        return nil
    }

    // MARK: Connectors

    static func recipients(_ input: [String: Any]) -> Int? {
        var n = 0, found = false
        for k in ["to", "cc", "bcc", "recipients", "attendees", "emails", "users", "channels"] {
            guard let v = input[k] else { continue }
            found = true
            if let a = v as? [Any] { n += a.count }
            else if let s = v as? String { n += s.split(separator: ",").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count }
        }
        return found ? n : nil
    }

    static func items(_ input: [String: Any]) -> Int? {
        let counts = input.compactMap { k, v -> Int? in
            let key = k.lowercased()
            guard key.hasSuffix("ids") || key == "items" || key == "transactions" || key == "files" || key == "updates" || key == "requests",
                  let a = v as? [Any] else { return nil }
            return a.count
        }
        return counts.max()
    }
}

/// The user's latest request to Claude, read from the session transcript, for
/// the AI check's "does this match what you asked?" question.
public enum Transcript {

    /// The last thing the user typed, without system reminders. Nil when the
    /// transcript isn't one of Claude Code's, can't be read, or has no request.
    public static func lastUserRequest(path: String?) -> String? {
        guard let path, path.contains("/.claude/"), path.hasSuffix(".jsonl"),
              let h = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        let window: UInt64 = 768 * 1024
        try? h.seek(toOffset: size > window ? size - window : 0)
        guard let data = try? h.readToEnd() else { return nil }
        let lines = String(decoding: data, as: UTF8.self).split(separator: "\n")
        for line in lines.reversed() {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  obj["type"] as? String == "user", obj["isMeta"] as? Bool != true,
                  let msg = obj["message"] as? [String: Any] else { continue }
            var text = ""
            if let s = msg["content"] as? String { text = s }
            else if let blocks = msg["content"] as? [[String: Any]] {
                if blocks.contains(where: { $0["type"] as? String == "tool_result" }) { continue }
                text = blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined(separator: "\n")
            }
            let cleaned = clean(text)
            if !cleaned.isEmpty { return Classifier.clip(cleaned, 600) }
        }
        return nil
    }

    /// Drops <system-reminder> and other tagged blocks the app adds around a message.
    static func clean(_ s: String) -> String {
        var out = s
        for tag in ["system-reminder", "command-message", "command-name", "command-args", "local-command-stdout", "desktop-app-activity"] {
            out = out.replacingOccurrences(of: "<\(tag)>[\\s\\S]*?</\(tag)>", with: "", options: .regularExpression)
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
