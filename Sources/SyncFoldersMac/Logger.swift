import Foundation
import OSLog

final class Logger: @unchecked Sendable {
    static let shared = Logger()

    enum Level: String { case info, warn, error }

    struct Entry {
        let timestamp: Date
        let level: Level
        let message: String
    }

    private let osLog = os.Logger(subsystem: AppPaths.bundleId, category: "app")
    private let queue = DispatchQueue(label: "\(AppPaths.bundleId).logger")
    private var ring: [Entry] = []
    private let maxEntries = 500

    func info(_ message: String) {
        osLog.info("\(message, privacy: .public)")
        record(.info, message)
    }

    func warn(_ message: String) {
        osLog.warning("\(message, privacy: .public)")
        record(.warn, message)
    }

    func error(_ message: String) {
        osLog.error("\(message, privacy: .public)")
        record(.error, message)
    }

    func recent() -> [Entry] {
        queue.sync { ring }
    }

    private func record(_ level: Level, _ message: String) {
        queue.sync {
            ring.append(Entry(timestamp: Date(), level: level, message: message))
            if ring.count > maxEntries {
                ring.removeFirst(ring.count - maxEntries)
            }
        }
    }
}
