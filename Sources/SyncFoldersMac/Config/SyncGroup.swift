import Foundation

struct SyncGroup: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String
    var peerPaths: [String]

    var peerURLs: [URL] { peerPaths.map { URL(fileURLWithPath: $0) } }

    init(id: UUID = UUID(), name: String, peers: [URL]) {
        self.id = id
        self.name = name
        // Canonicalize (resolve symlinks) so FSEvents paths like /private/tmp/... match the peer
        // path we pass to FSEventStreamCreate. Without this, /tmp vs /private/tmp silently diverges.
        self.peerPaths = peers.map { $0.canonicalPath }
    }
}
