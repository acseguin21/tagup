import Foundation

/// What a `git push` would ship, read from git itself (not from Claude), so the
/// dialog can say "3 commits to origin/main · latest “Fix login”".
/// Only runs when a push is about to prompt. Read-only git commands, 2 s cap,
/// no pager. Returns nil whenever it can't be sure, so the dialog never guesses.
public enum GitPreview {

    public static func line(command: String, cwd: String?) -> String? {
        guard let cwd, !cwd.isEmpty, let push = pushArgs(command) else { return nil }
        guard let branch = git(cwd, ["rev-parse", "--abbrev-ref", "HEAD"]), branch != "HEAD" else { return nil }

        // Only describe pushes of the current branch: `git push`, `git push origin`,
        // `git push origin <current>` or `git push origin HEAD`.
        let positional = Self.positional(push)
        if positional.count > 2 { return nil }
        if positional.count == 2, positional[1] != branch, positional[1] != "HEAD" { return nil }

        let upstream = git(cwd, ["rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{u}"])
        let remote = positional.first ?? upstream?.split(separator: "/").first.map(String.init) ?? "origin"
        let target = "\(remote)/\(branch)"
        let force = push.contains { $0 == "-f" || $0.hasPrefix("--force") }
        let forceNote = force ? " · ⚠️ force" : ""

        let base = git(cwd, ["rev-parse", "--verify", "--quiet", target]) != nil ? target : upstream
        var latest: String {
            git(cwd, ["log", "-1", "--format=%s"]).map { " · latest “\(Classifier.clip($0, 50))”" } ?? ""
        }
        guard let base else {
            // Commits the remote doesn't have yet from any branch.
            let n = git(cwd, ["rev-list", "--count", "HEAD", "--not", "--remotes=\(remote)"]).flatMap(Int.init) ?? 0
            return "📦 new branch \(target), \(n) commit\(n == 1 ? "" : "s")\(latest)\(forceNote)"
        }
        guard let n = git(cwd, ["rev-list", "--count", "\(base)..HEAD"]).flatMap(Int.init) else { return nil }
        if n == 0 { return "📦 nothing new to push to \(target)\(forceNote)" }
        return "📦 \(n) commit\(n == 1 ? "" : "s") to \(target)\(latest)\(forceNote)"
    }

    /// Arguments after `push` in the first `git … push` of a shell command.
    /// Nil when the push may run somewhere other than the hook's cwd.
    static func pushArgs(_ command: String) -> [String]? {
        for part in command.components(separatedBy: CharacterSet(charactersIn: ";&|\n")) {
            let words = part.split(whereSeparator: \.isWhitespace).map(String.init)
            // `cd other && git push`: we'd be describing the wrong repository.
            if let first = words.first?.trimmingCharacters(in: CharacterSet(charactersIn: "({")),
               ["cd", "pushd", "popd"].contains(first) { return nil }
            guard let g = words.firstIndex(of: "git"), let p = words[g...].firstIndex(of: "push") else { continue }
            // Skip `git -C dir push`: we'd be describing the wrong repository.
            if words[g..<p].contains("-C") { return nil }
            return Array(words[(p + 1)...])
        }
        return nil
    }

    /// The remote and refspecs of `git push` arguments, skipping options and the
    /// values of options that take one (`-o ci.skip`, `--repo url`).
    static func positional(_ args: [String]) -> [String] {
        let takesValue: Set = ["-o", "--push-option", "--repo", "--receive-pack", "--exec"]
        var out: [String] = [], skip = false
        for a in args {
            if skip { skip = false; continue }
            if takesValue.contains(a) { skip = true; continue }
            if !a.hasPrefix("-") { out.append(a) }
        }
        return out
    }

    /// Runs /usr/bin/git read-only in `cwd`; trimmed stdout, or nil on failure or after `timeout`.
    static func git(_ cwd: String, _ args: [String], timeout: TimeInterval = 2) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["--no-pager", "-c", "core.fsmonitor=false", "-C", cwd] + args
        var env = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") && !$0.key.hasPrefix("DYLD_") }
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["GIT_OPTIONAL_LOCKS"] = "0"
        p.environment = env
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in done.signal() }
        // Read on another thread so a hung git can't block past the timeout.
        let box = DataBox()
        let read = DispatchSemaphore(value: 0)
        do { try p.run() } catch { return nil }
        DispatchQueue.global().async { box.data = out.fileHandleForReading.readDataToEndOfFile(); read.signal() }
        if done.wait(timeout: .now() + timeout) == .timedOut { p.terminate(); return nil }
        guard read.wait(timeout: .now() + 1) == .success else { return nil }
        let data = box.data
        guard p.terminationStatus == 0 else { return nil }
        let s = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }

    private final class DataBox: @unchecked Sendable { var data = Data() }
}
