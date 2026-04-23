import Foundation

// Content-addressed cache of file contents we've successfully synced. Keyed by sha256 so
// identical content is naturally deduped across paths and over time. Required for 3-way
// merges: we already store the baseline *hash* in StateStore, but diff3 needs the actual
// baseline *content*.
//
// Layout: ~/Library/Application Support/SyncFoldersMac/baselines/<groupId>/<sha[0..2]>/<sha>
final class BaselineStore: @unchecked Sendable {
    private let dir: URL
    private let queue = DispatchQueue(label: "\(AppPaths.bundleId).baseline")
    // Cap per-file size so the cache can't blow up disk usage. 2 MB covers any markdown,
    // source file, or registry.json we'd realistically merge; binaries/build artifacts skip.
    static let maxBytes: Int = 2 * 1024 * 1024

    init(groupId: UUID) {
        dir = AppPaths.applicationSupport
            .appendingPathComponent("baselines")
            .appendingPathComponent(groupId.uuidString)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    func save(contentOf fileURL: URL, hash: String) {
        queue.sync {
            let dest = path(for: hash)
            let fm = FileManager.default
            if fm.fileExists(atPath: dest.path) { return }
            let attrs = try? fm.attributesOfItem(atPath: fileURL.path)
            let size = (attrs?[.size] as? NSNumber)?.intValue ?? Int.max
            guard size <= Self.maxBytes else { return }
            try? fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? fm.copyItem(at: fileURL, to: dest)
        }
    }

    func load(hash: String) -> Data? {
        queue.sync {
            try? Data(contentsOf: path(for: hash))
        }
    }

    func contentURL(for hash: String) -> URL? {
        let url = path(for: hash)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func gc(referencedHashes: Set<String>) {
        queue.sync {
            guard let enumerator = FileManager.default.enumerator(
                at: dir,
                includingPropertiesForKeys: [.isRegularFileKey]
            ) else { return }
            for case let url as URL in enumerator {
                let hash = url.lastPathComponent
                if !referencedHashes.contains(hash) {
                    try? FileManager.default.removeItem(at: url)
                }
            }
        }
    }

    private func path(for hash: String) -> URL {
        let bucket = String(hash.prefix(2))
        return dir.appendingPathComponent(bucket).appendingPathComponent(hash)
    }
}
