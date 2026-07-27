import Foundation

enum Ignore {
    // "worktrees": Claude Code checks out full agent worktrees under .claude/worktrees —
    // machine-local runtime state, never syncable (each is a full repo copy).
    private static let directorySegments: Set<String> = [".git", ".sync-state", "worktrees"]
    private static let exactNames: Set<String> = [".DS_Store", ".sync-state.json"]
    private static let suffixes: [String] = [".swp", "~", ".lock"]
    private static let prefixes: [String] = [".sync-tmp-"]

    static func shouldIgnore(relativePath: String) -> Bool {
        let parts = relativePath.split(separator: "/").map(String.init)
        for part in parts {
            if directorySegments.contains(part) { return true }
            if exactNames.contains(part) { return true }
            for suffix in suffixes where part.hasSuffix(suffix) { return true }
            for prefix in prefixes where part.hasPrefix(prefix) { return true }
            // Conflict copies stay local to the peer where the conflict was resolved.
            // Otherwise they cascade across peers and create nested conflict files.
            if part.contains(".conflict-") { return true }
        }
        return false
    }
}
