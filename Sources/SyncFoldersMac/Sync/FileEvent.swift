import Foundation

struct FileEvent: Sendable {
    enum Kind: Sendable {
        case createdOrModified
        case removed
        case renamed
    }
    let url: URL
    let kind: Kind
    let timestamp: Date
}
