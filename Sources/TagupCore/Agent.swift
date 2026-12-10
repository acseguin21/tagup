import Foundation

/// The coding agent whose tool calls tagup is guarding.
///
/// Claude Code and Codex (the agent in the ChatGPT desktop app and the Codex
/// CLI) send PreToolUse hooks in nearly the same shape: `tool_name`,
/// `tool_input`, `session_id`, `cwd`, and exit 2 with a reason on stderr blocks
/// the call. Shell commands are `Bash` and MCP tools are `mcp__server__tool` in
/// both. The differences tagup cares about:
///
/// - Codex edits files with one `apply_patch` tool whose `tool_input.command`
///   is the patch text, which can touch several files.
/// - Codex keeps its own setup in `~/.codex`, `/etc/codex` and `AGENTS.md`.
/// - The dialog should name the agent that is actually asking.
public enum Agent: String, CaseIterable, Sendable {
    case claude
    case codex

    /// The agent this process is running for. Set once at startup, from
    /// `tagup hook --agent codex`; Claude Code when not given.
    nonisolated(unsafe) public static var current: Agent = .claude

    /// The name the dialog uses: "confirm Codex can delete files".
    public var displayName: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        }
    }

    /// Picks the agent from a hook command's arguments (`--agent codex`);
    /// Claude Code when there is no `--agent`. A missing or unknown name is nil,
    /// so the caller can block instead of guessing.
    public static func from(arguments args: [String]) -> Agent? {
        guard let i = args.firstIndex(of: "--agent") else { return .claude }
        guard i + 1 < args.count else { return nil }
        return Agent(rawValue: args[i + 1].lowercased())
    }

    // MARK: Codex apply_patch

    /// The tool name Codex reports for every file edit.
    public static let applyPatchTool = "apply_patch"

    /// One file a Codex patch touches.
    public struct PatchFile: Equatable, Sendable {
        public enum Kind: Equatable, Sendable { case add, update, delete, moveTo }
        public var kind: Kind
        public var path: String
    }

    /// The files a Codex patch adds, changes, deletes or moves to, read from its
    /// `*** Add File:`, `*** Update File:`, `*** Delete File:` and `*** Move to:`
    /// lines. Lines inside a hunk start with a space, `+` or `-`, so file
    /// content can't pose as a header.
    public static func patchFiles(_ patch: String) -> [PatchFile] {
        let headers: [(String, PatchFile.Kind)] = [
            ("*** Add File:", .add), ("*** Update File:", .update),
            ("*** Delete File:", .delete), ("*** Move to:", .moveTo),
        ]
        var out: [PatchFile] = []
        for line in patch.split(omittingEmptySubsequences: true, whereSeparator: \.isNewline) {
            for (prefix, kind) in headers where line.hasPrefix(prefix) {
                let path = line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
                if !path.isEmpty { out.append(PatchFile(kind: kind, path: path)) }
            }
        }
        return out
    }
}
