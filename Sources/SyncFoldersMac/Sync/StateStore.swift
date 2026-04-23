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
            persist()
        }
    }

    func remove(_ relativePath: String) {
        queue.sync {
            cache.removeValue(forKey: relativePath)
            persist()
        }
    }

    func all() -> [String: FileState] {
        queue.sync { cache }
    }

    private func persist() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(cache) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
