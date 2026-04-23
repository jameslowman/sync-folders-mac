import Foundation

enum Trash {
    static func move(file fileURL: URL, peerRoot: URL, peerName: String, groupId: UUID) throws {
        let rootPath = peerRoot.standardizedFileURL.path
        let filePath = fileURL.standardizedFileURL.path
        let relativePath: String
        if filePath.hasPrefix(rootPath + "/") {
            relativePath = String(filePath.dropFirst(rootPath.count + 1))
        } else {
            relativePath = fileURL.lastPathComponent
        }

        let timestamp = filenameTimestamp()
        let destPath = AppPaths.trashDirectory
            .appendingPathComponent(groupId.uuidString)
            .appendingPathComponent(timestamp)
            .appendingPathComponent(peerName)
            .appendingPathComponent(relativePath)

        let fm = FileManager.default
        try fm.createDirectory(at: destPath.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.moveItem(at: fileURL, to: destPath)
    }

    static func filenameTimestamp(date: Date = Date()) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss-SSS"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f.string(from: date)
    }
}
