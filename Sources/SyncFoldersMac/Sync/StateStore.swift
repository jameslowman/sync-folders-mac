import Foundation

struct FileState: Codable, Equatable {
    let sha256: String
    let mtime: Date
    let size: Int64
}

final class StateStore: @unchecked Sendable {
    private let url: URL
    private let queue = DispatchQueue(label: "\(AppPaths.bundleId).state")
    private var cache: [String: FileState]
    private var dirty = false
    private var flushScheduled = false

    init(groupId: UUID) {
        AppPaths.ensureSupportDirectories()
        self.url = AppPaths.stateDirectory.appendingPathComponent("\(groupId.uuidString).json")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: url),
           let decoded = try? decoder.decode([String: FileState].self, from: data) {
            self.cache = decoded
        } else {
            self.cache = [:]
        }
    }

    func get(_ relativePath: String) -> FileState? {
        queue.sync { cache[relativePath] }
    }

    func set(_ relativePath: String, state: FileState) {
        queue.sync {
            cache[relativePath] = state
            scheduleFlush()
        }
    }

    func remove(_ relativePath: String) {
        queue.sync {
            cache.removeValue(forKey: relativePath)
            scheduleFlush()
        }
    }

    func all() -> [String: FileState] {
        queue.sync { cache }
    }

    func flush() {
        queue.sync { persistIfDirty() }
    }

    // Persisting is debounced: a sync burst (initial scan touches every file) would
    // otherwise rewrite the entire JSON once per file.
    private func scheduleFlush() {
        dirty = true
        guard !flushScheduled else { return }
        flushScheduled = true
        queue.asyncAfter(deadline: .now() + 2) { [weak self] in
            self?.persistIfDirty()
        }
    }

    private func persistIfDirty() {
        guard dirty else { return }
        dirty = false
        flushScheduled = false
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(cache) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
