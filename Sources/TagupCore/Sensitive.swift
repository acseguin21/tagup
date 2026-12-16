import Foundation

/// Quiet changes: the actions that are easy to miss in a long session and hard
/// to notice afterwards. Secrets, files outside the project, system and startup
/// settings, Claude's own setup, databases, data in connected apps, sharing,
/// and data leaving the Mac.
///
/// Like the rest of the classifier this is deliberately broad: a false positive
/// costs one Touch ID prompt, a false negative is a change you never saw.
public enum Sensitive {

    // MARK: Paths

    /// Files that hold secrets. Templates (.env.example) don't count.
    static let secretPathPattern =
        #"(^|/)\.env(\.(?!example\b|sample\b|template\b|dist\b|defaults?\b)[\w.-]+)?$|(^|/)\.envrc$|(^|/)\.ssh(/|$)|(^|/)id_(rsa|dsa|ecdsa|ed25519)$|(^|/)\.aws/(credentials|config)$|(^|/)\.netrc$|(^|/)\.npmrc$|(^|/)\.pypirc$|(^|/)\.git-credentials$|(^|/)\.docker/config\.json$|(^|/)\.kube/config$|(^|/)\.config/gh/hosts\.yml$|(^|/)\.config/tagup/anthropic-key$|\.(pem|p12|pfx|key|keystore|jks)$|(^|/)(credentials|secrets?|service[-_]account)[\w.-]*\.(json|ya?ml|toml)$|(^|/)\.gnupg(/|$)|/Library/Keychains(/|$)"#

    /// Files that change how the Mac or the shell starts.
    static let systemPathPattern =
        #"(^|/)\.(zshrc|zshenv|zprofile|zlogin|bashrc|bash_profile|profile|bash_login|inputrc|config/fish/config\.fish)$|/Library/(LaunchAgents|LaunchDaemons|StartupItems)(/|$)|^/etc/|^/private/etc/|^/Library/Preferences/|(^|/)Library/Preferences/[^/]+\.plist$|^/usr/local/etc/|(^|/)\.ssh/config$|(^|/)\.gitconfig$|(^|/)\.config/git/config$"#

    /// The agent's own setup and tagup's: settings, hooks, MCP servers, instructions,
    /// memory. Covers Claude Code and Codex alike (~/.codex, /etc/codex, AGENTS.md).
    static let claudeSetupPathPattern =
        #"(^|/)\.claude(/|\.json$|$)|(^|/)\.codex(/|$)|^(/private)?/etc/codex(/|$)|(^|/)AGENTS(\.override)?\.md$|(^|/)CLAUDE(\.local)?\.md$|(^|/)\.mcp\.json$|(^|/)Library/Application Support/(ClaudeCode|Claude|tagup)(/|$)|(^|/)\.config/tagup(/|$)|^/usr/local/(libexec/tagup\.app|bin/tagup)"#

    public static func isSecretPath(_ p: String) -> Bool { Classifier.matches(p, secretPathPattern) }
    public static func isSystemPath(_ p: String) -> Bool { Classifier.matches(p, systemPathPattern) }
    public static func isClaudeSetupPath(_ p: String) -> Bool { Classifier.matches(p, claudeSetupPathPattern) }

    /// Expands ~ and $HOME and resolves a path against `cwd`.
    public static func resolve(_ raw: String, cwd: String?) -> String {
        var p = raw.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        let home = NSHomeDirectory()
        if p == "~" { p = home }
        else if p.hasPrefix("~/") { p = home + p.dropFirst(1) }
        p = p.replacingOccurrences(of: "${HOME}", with: home).replacingOccurrences(of: "$HOME", with: home)
        if !p.hasPrefix("/"), let cwd { p = (cwd as NSString).appendingPathComponent(p) }
        return (p as NSString).standardizingPath
    }

    /// The project Claude is working in: the git repository containing `cwd`,
    /// or `cwd` itself when it isn't in a repository. Found by looking for `.git`
    /// on disk, so it costs a few stat calls and never runs git.
    public static func projectRoot(cwd: String?) -> String? {
        guard let cwd, !cwd.isEmpty else { return nil }
        var dir = (cwd as NSString).standardizingPath
        let fm = FileManager.default
        while dir != "/" && !dir.isEmpty {
            if fm.fileExists(atPath: (dir as NSString).appendingPathComponent(".git")) { return dir }
            dir = (dir as NSString).deletingLastPathComponent
        }
        return (cwd as NSString).standardizingPath
    }

    /// Whether a resolved path is outside the project. Device files like
    /// /dev/null are never "outside".
    public static func isOutside(_ resolved: String, root: String?) -> Bool {
        guard let root else { return false }
        if resolved.hasPrefix("/dev/") { return false }
        // /tmp is /private/tmp on macOS; compare both spellings.
        let candidates = [resolved, resolved.hasPrefix("/private/") ? String(resolved.dropFirst(8)) : "/private" + resolved]
        let roots = [root, root.hasPrefix("/private/") ? String(root.dropFirst(8)) : "/private" + root]
        return !candidates.contains { c in roots.contains { c == $0 || c.hasPrefix($0 + "/") } }
    }

    // MARK: Claude's own file tools

    static let fileWriteTools: Set = ["Write", "Edit", "MultiEdit", "NotebookEdit", Agent.applyPatchTool]
    static let fileReadTools: Set = ["Read", "Grep", "Glob", "NotebookRead"]

    /// The paths a file tool touches.
    public static func toolPaths(tool: String, input: [String: Any]) -> [String] {
        if tool == Agent.applyPatchTool {
            return Agent.patchFiles(input["command"] as? String ?? "").map(\.path)
        }
        return ["file_path", "notebook_path", "path"].compactMap { input[$0] as? String }.filter { !$0.isEmpty }
            + (tool == "Glob" ? [input["pattern"] as? String].compactMap { $0 } : [])
    }

    /// Categories for Read, Write, Edit and friends.
    static func fileToolCategories(tool: String, input: [String: Any], cwd: String?) -> [ActionCategory] {
        let writes = fileWriteTools.contains(tool)
        guard writes || fileReadTools.contains(tool) else { return [] }
        let root = projectRoot(cwd: cwd)
        var out: [ActionCategory] = []
        for raw in toolPaths(tool: tool, input: input) {
            let p = resolve(raw, cwd: cwd)
            if isSecretPath(p) || isSecretPath(raw) { out.append(.secrets) }   // reads count too
            guard writes else { continue }
            if isClaudeSetupPath(p) { out.append(.claudeSetup) }
            if isSystemPath(p) { out.append(.system) }
            if isOutside(p, root: root) { out.append(.outsideProject) }
        }
        // A Codex patch can delete files, which Claude Code would do with rm.
        if tool == Agent.applyPatchTool,
           Agent.patchFiles(input["command"] as? String ?? "").contains(where: { $0.kind == .delete }) {
            out.append(.destructiveShell)
        }
        return out
    }

    // MARK: Shell commands

    /// Commands that print or use credentials without naming a file.
    static let secretCommandPatterns = [
        #"(^|[;&|(]\s*)(printenv|env)\s*($|[;&|)])"#,                       // dump the environment
        #"\bsecurity\s+(find|dump|export)-[\w-]*"#,                         // keychain
        #"\bgh\s+auth\s+(token|status\s+--show-token)"#,
        #"\baws\s+(configure\s+(get|export-credentials)|sts\s+get-session-token|ecr\s+get-login-password)"#,
        #"\bgcloud\s+auth\s+(print-access-token|print-identity-token|application-default\s+print-access-token)"#,
        #"\b(op\s+(read|item\s+get|inject)|bw\s+get|pass\s+show|vault\s+(kv\s+get|read))\b"#,
        #"\bgpg\b[^;&|\n]*--export-secret"#,
        #"\bkubectl\b[^;&|\n]*\bget\s+secrets?\b"#,
    ]

    static let systemCommandPatterns = [
        #"\bdefaults\s+(write|delete|import)\b"#,
        #"\blaunchctl\s+(load|bootstrap|enable|submit|setenv|config)\b"#,
        #"\bcrontab\b(?![^;&|\n]*\s-l\b)"#,
        #"\b(systemsetup|scutil\s+--set|pmset|nvram|chsh|sfltool|kextload|spctl)\b"#,
        #"\bnetworksetup\s+-set"#,
        #"\bprofiles\s+(install|remove|-I|-R)\b"#,
        #"\bdscl\s+\S+\s+-(create|change|delete|append|passwd)\b"#,
        #"\bosascript\b[^;&|\n]*login item"#,
        #"\bgit\s+config\s+--(global|system)\b(?![^;&|\n]*\s(--get|--list|-l)\b)"#,
    ]

    static let claudeSetupCommandPatterns = [
        #"\bclaude\s+(mcp\s+(add|add-json|add-from-claude-desktop|remove|reset-project-choices)|config\s+(set|add|remove)|plugin\s+(install|uninstall|enable|disable)|migrate-installer|update)\b"#,
        #"\bcodex\s+(mcp\s+(add|remove)|features\s+(enable|disable)|login|logout)\b"#,
        #"\btagup\s+(configure|smart-key)\b"#,
    ]

    static let databasePatterns = [
        #"\b(drop|truncate)\s+(table|database|schema|index|view)\b"#,
        #"\balter\s+(table|database|schema)\b"#,
        #"\bdelete\s+from\s+[\w."`\[\]]+\s*(;|"|'|$)"#,                    // DELETE with no WHERE
        #"\bupdate\s+[\w."`\[\]]+\s+set\b(?![^;"']*\bwhere\b)"#,            // UPDATE with no WHERE
        #"\b(flushall|flushdb)\b"#,
        #"\b(rails|rake|bin/rails)\s+db:(migrate|rollback|drop|reset|schema:load|setup|seed)"#,
        #"\bprisma\s+(migrate\s+(deploy|dev|reset)|db\s+(push|execute))"#,
        #"\balembic\s+(upgrade|downgrade|stamp)"#,
        #"\bmanage\.py\s+(migrate|flush|sqlflush|loaddata)"#,
        #"\b(knex|sequelize(-cli)?|typeorm|drizzle-kit|mikro-orm)\b[^;&|\n]*\b(migrat\w*|push|db:drop|schema:drop)"#,
        #"\b(flyway|liquibase)\s+(migrate|update|clean|rollback)"#,
        #"\b(supabase\s+db\s+(push|reset)|goose\s+(up|down|reset)|dbmate\s+(up|down|drop|migrate)|diesel\s+migration\s+(run|revert|redo)|migrate\s+-path)"#,
        #"\b(psql|mysql|mariadb|mongosh|mongo|redis-cli|clickhouse-client|cqlsh|pgcli|mycli)\b[^;&|\n]*(prod|production|primary|master|rds\.amazonaws\.com|database\.azure\.com|cloudsql|neon\.tech|supabase\.co|psdb\.cloud|mongodb\+srv|cockroachlabs\.cloud)"#,
        #"\b(pg_restore|mysqlimport|mongorestore)\b"#,
    ]

    static let sharingPatterns = [
        #"\bgh\s+repo\s+(create|edit)\b[^;&|\n]*(--public|--visibility[ =]public)"#,
        #"\bgh\s+gist\s+create\b[^;&|\n]*(--public|-p\b)"#,
        #"\bchmod\s+(-R\s+)?([0-7]?[0-7][0-7][2367]\b|[ao]\+w|o\+[rwx]+)"#,
        #"\b(aws\s+s3api\s+put-(bucket|object)-(acl|policy)|--acl\s+public-read)"#,
        #"\bgsutil\s+(acl|iam)\s+ch\b[^;&|\n]*allUsers"#,
        #"\b(ngrok|cloudflared\s+tunnel|localtunnel|lt\s+--port|tailscale\s+(funnel|serve))\b"#,
        #"--(host|bind)[ =]0\.0\.0\.0\b"#,
    ]

    static let pasteHosts = #"(pastebin\.com|paste\.rs|0x0\.st|transfer\.sh|termbin\.com|ix\.io|file\.io|hastebin|dpaste|paste\.ee|bashupload|temp\.sh|catbox\.moe|webhook\.site|requestbin|pipedream\.net)"#

    static let dataLeavingPatterns = [
        #"\bcurl\b[^;&|\n]*(\s(-d|--data[\w-]*|-F|--form[\w-]*|-T|--upload-file|--json)\b|\s-X\s*(POST|PUT|PATCH)\b|\s--request\s+(POST|PUT|PATCH)\b)"#,
        #"\bwget\b[^;&|\n]*--(post|body)-(data|file)"#,
        #"\b(http|https|xh)\s+(POST|PUT|PATCH)\b"#,
        #"\b(scp|sftp|ftp)\s"#,
        #"\brsync\b[^;&|\n]*\s[\w.@-]+:[^\s]*\s*($|[;&|])"#,              // remote destination
        #"\b(nc|ncat|netcat|socat)\s+[^;&|\n]*\d+"#,
        #"\b(aws\s+s3\s+(cp|sync|mv)\b[^;&|\n]*\ss3://\S+\s*($|[;&|])|gsutil\s+(cp|rsync|mv)\b[^;&|\n]*\sgs://|azcopy\s+(copy|sync)|rclone\s+(copy|sync|move|copyto))"#,
        #"\bgh\s+gist\s+create\b"#,
        pasteHosts,
    ]

    /// The data-sending patterns only count when something leaves this machine.
    static func onlyLocal(_ cmd: String) -> Bool {
        let urls = matchesOf(cmd, #"https?://[^\s'"]+"#)
        guard !urls.isEmpty else {
            return Classifier.matches(cmd, #"(^|[\s@])(localhost|127\.0\.0\.1|\[::1\])(:\d+)?([/\s]|$)"#)
                && !Classifier.matches(cmd, #"\b(scp|sftp|ftp|rsync)\b"#)
        }
        return urls.allSatisfy { Classifier.matches($0, #"^https?://(localhost|127\.0\.0\.1|\[::1\]|0\.0\.0\.0|[\w.-]+\.(localhost|test|local))([:/]|$)"#) }
    }

    static func matchesOf(_ s: String, _ pattern: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = s as NSString
        return re.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }
    }

    /// Commands that write to the paths they're given.
    static let writeVerbs: Set = ["rm", "rmdir", "unlink", "mv", "cp", "mkdir", "touch", "ln", "chmod", "chown",
                                  "chgrp", "tee", "install", "rsync", "truncate", "shred", "srm", "ditto", "xattr"]
    /// For these only the last argument is written (the destination).
    static let destinationOnly: Set = ["cp", "install", "rsync", "ditto", "ln"]

    /// Paths a shell command writes, best effort: arguments of write commands,
    /// `>`/`>>` redirection targets, `sed -i` files and `dd of=`.
    public static func writtenPaths(_ cmd: String) -> [String] {
        var out: [String] = []
        for target in matchesOf(cmd, #"(?<![0-9&<>])>{1,2}\|?\s*[^\s;&|()<>]+"#) {
            let p = target.drop { ">| ".contains($0) }
            if !p.isEmpty, !p.hasPrefix("&") { out.append(String(p)) }
        }
        for m in matchesOf(cmd, #"\bof=[^\s;&|]+"#) { out.append(String(m.dropFirst(3))) }
        for segment in cmd.components(separatedBy: CharacterSet(charactersIn: ";&|\n()")) {
            var words = segment.split(whereSeparator: \.isWhitespace).map(String.init)
            // Skip prefixes: sudo, env VAR=1, nohup, time, command.
            while let w = words.first, ["sudo", "env", "nohup", "time", "command", "exec", "xargs"].contains(w) || w.contains("=") {
                words.removeFirst()
            }
            guard let verb = words.first.map({ ($0 as NSString).lastPathComponent }) else { continue }
            let args = words.dropFirst().filter { !$0.hasPrefix("-") && !$0.hasPrefix(">") && !$0.isEmpty }
            if writeVerbs.contains(verb) {
                if destinationOnly.contains(verb) { if let last = args.last { out.append(last) } }
                else if verb == "chmod" || verb == "chown" || verb == "chgrp" { out.append(contentsOf: args.dropFirst()) }
                else { out.append(contentsOf: args) }
            } else if (verb == "sed" || verb == "perl") && words.contains(where: { $0.hasPrefix("-i") || $0.hasPrefix("-pi") }) {
                if let last = args.last { out.append(last) }
            }
        }
        return out.filter { !$0.contains("://") && !Classifier.matches($0, #"^[\w.@-]+:"#) }   // not URLs or remote paths
    }

    /// Paths a shell command names at all (for secrets, which count on reads too).
    static func mentionedPaths(_ cmd: String) -> [String] {
        matchesOf(cmd, #"(?<![\w$])(~|\$HOME|\.{1,2})?/?[\w.@~-]*[\w.-]+(/[\w.@-]+)*"#).filter { $0.contains("/") || $0.hasPrefix(".") || $0.contains(".") }
    }

    static func shellCategories(_ cmd: String, cwd: String?) -> [ActionCategory] {
        var out: [ActionCategory] = []
        let mentioned = mentionedPaths(cmd).map { (raw: $0, resolved: resolve($0, cwd: cwd)) }
        let written = writtenPaths(cmd).map { resolve($0, cwd: cwd) }

        if mentioned.contains(where: { isSecretPath($0.raw) || isSecretPath($0.resolved) })
            || secretCommandPatterns.contains(where: { Classifier.matches(cmd, $0) }) {
            out.append(.secrets)
        }
        if written.contains(where: isSystemPath) || systemCommandPatterns.contains(where: { Classifier.matches(cmd, $0) }) {
            out.append(.system)
        }
        if written.contains(where: isClaudeSetupPath) || claudeSetupCommandPatterns.contains(where: { Classifier.matches(cmd, $0) }) {
            out.append(.claudeSetup)
        }
        let root = projectRoot(cwd: cwd)
        if written.contains(where: { isOutside($0, root: root) }) { out.append(.outsideProject) }
        if databasePatterns.contains(where: { Classifier.matches(cmd, $0) }) { out.append(.database) }
        if sharingPatterns.contains(where: { Classifier.matches(cmd, $0) }) { out.append(.sharing) }
        if dataLeavingPatterns.contains(where: { Classifier.matches(cmd, $0) }), !onlyLocal(cmd) { out.append(.dataLeaving) }
        return out
    }

    // MARK: Connectors (MCP)

    /// The desktop app's own tools and tagup-irrelevant local helpers: never account data.
    static let localServers = #"^(ccd_|visualize$|terminal$|claude_code_ios_simulator$|easel$|mcp-registry$|scheduled-tasks$|claude_browser$|claude-in-chrome$|computer-use$|remote-devices$)"#

    static let accountWriteAction =
        #"^(create|update|delete|trash|remove|move|copy|rename|edit|modify|label|unlabel|archive|unarchive|mark|unmark|apply|set|add|upload|patch|batch|bulk|merge|close|reopen|restore|empty|purge|clear|import|write|insert|append|replace|revoke|transfer)"#

    static let sharingAction =
        #"(^|_)(share|share_file|unshare|set_permissions?|update_permissions?|add_permission|add_collaborator|invite|make_public|set_visibility|publish|change_access)(_|$)"#

    static let databaseServer =
        #"(postgres|mysql|maria|supabase|neon|planetscale|mongo|redis|sqlite|bigquery|snowflake|clickhouse|database|\bdb\b|dynamo|firestore|cockroach|turso|prisma)"#

    static let sqlWrite = #"\b(insert|update|delete|drop|alter|truncate|create|grant|revoke|merge|replace|upsert)\b"#

    /// The SQL a database tool is about to run, if it says.
    static func sql(_ input: [String: Any]) -> String {
        ["sql", "query", "statement", "command"].compactMap { input[$0] as? String }.joined(separator: " ")
    }

    static func connectorCategories(server s: String, action a: String, input: [String: Any],
                                    already: [ActionCategory]) -> [ActionCategory] {
        guard !Classifier.matches(s, localServers) else { return [] }
        var out: [ActionCategory] = []
        if Classifier.matches(a, sharingAction) { out.append(.sharing) }
        if Classifier.matches(s, databaseServer) {
            let q = sql(input)
            if Classifier.matches(q, sqlWrite) || (!q.isEmpty ? false : !Classifier.matches(a, Classifier.readOnlyActionPattern)) {
                out.append(.database)
            }
            return out
        }
        // Writes in connected apps the other rules don't already cover.
        let covered: Set<ActionCategory> = [.money, .githubWrite, .sendMessage, .browser, .computerUse]
        if already.allSatisfy({ !covered.contains($0) }), Classifier.matches(a, accountWriteAction) {
            out.append(.accountData)
        }
        return out
    }
}
