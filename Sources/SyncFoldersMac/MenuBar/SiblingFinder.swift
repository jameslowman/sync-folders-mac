import Foundation

enum SiblingFinder {
    // Given /Users/james/Repos/repo1/.claude/knowledge-graph, find sibling directories of
    // `repo1` that contain the same `.claude/knowledge-graph` suffix. We try the longest
    // possible suffix first, since that's the most specific (and most likely correct) match —
    // siblings of a high-level "Repos" folder rarely share deep subpaths by coincidence.
    static func find(for url: URL) -> [URL] {
        let canonical = URL(fileURLWithPath: url.canonicalPath)
        let parts = canonical.pathComponents
        guard parts.count > 2 else { return [] }
        let fm = FileManager.default

        for splitIndex in 1..<(parts.count - 1) {
            let prefix = NSString.path(withComponents: Array(parts[0...splitIndex - 1]))
            let middle = parts[splitIndex]
            let suffix = Array(parts[(splitIndex + 1)...])

            let prefixURL = URL(fileURLWithPath: prefix)
            guard let siblings = try? fm.contentsOfDirectory(
                at: prefixURL,
                includingPropertiesForKeys: [.isDirectoryKey]
            ) else { continue }

            var matches: [URL] = []
            for sib in siblings {
                if sib.lastPathComponent == middle { continue }
                let isDir = (try? sib.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if !isDir { continue }
                var candidate = sib
                for component in suffix {
                    candidate.appendPathComponent(component)
                }
                if fm.fileExists(atPath: candidate.path) {
                    matches.append(URL(fileURLWithPath: candidate.canonicalPath))
                }
            }
            if !matches.isEmpty { return matches.sorted { $0.path < $1.path } }
        }
        return []
    }
}
