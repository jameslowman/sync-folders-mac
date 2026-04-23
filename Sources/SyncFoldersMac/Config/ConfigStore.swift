import Foundation

final class ConfigStore: @unchecked Sendable {
    static let shared = ConfigStore()

    private let url: URL
    private let queue = DispatchQueue(label: "\(AppPaths.bundleId).config")

    init() {
        AppPaths.ensureSupportDirectories()
        self.url = AppPaths.applicationSupport.appendingPathComponent("config.json")
    }

    func load() -> Config {
        queue.sync {
            guard let data = try? Data(contentsOf: url) else { return .empty }
            let decoder = JSONDecoder()
            return (try? decoder.decode(Config.self, from: data)) ?? .empty
        }
    }

    func save(_ config: Config) throws {
        try queue.sync {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(config)
            try data.write(to: url, options: .atomic)
        }
    }
}
