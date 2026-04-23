import Foundation

struct Config: Codable, Equatable {
    var groups: [SyncGroup]
    var paused: Bool

    static let empty = Config(groups: [], paused: false)
}
