import Foundation
import Darwin

enum AppPaths {
    static let bundleId = "biz.starboard.sync-folders-mac"
    static let appName = "SyncFoldersMac"

    static var applicationSupport: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent(appName)
    }

    static var stateDirectory: URL {
        applicationSupport.appendingPathComponent("state")
    }

    static var trashDirectory: URL {
        applicationSupport.appendingPathComponent("trash")
    }

    static var launchAgentURL: URL {
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first!
        return library.appendingPathComponent("LaunchAgents/\(bundleId).plist")
    }

    static func ensureSupportDirectories() {
        let fm = FileManager.default
        for url in [applicationSupport, stateDirectory, trashDirectory] {
            try? fm.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }
}

extension URL {
    // POSIX-style forward symlink resolution. We can't use `resolvingSymlinksInPath()` here
    // because on macOS it *reverse*-maps /private/tmp → /tmp and /private/var → /var for
    // existing files, but not for missing ones — that inconsistency breaks path equality
    // against FSEvents output, which always uses the /private form.
    var canonicalPath: String {
        var buf = [CChar](repeating: 0, count: Int(PATH_MAX))
        if realpath(path, &buf) != nil {
            return String(cString: buf)
        }
        // Missing path (e.g. a deleted file): resolve the parent, append the leaf.
        let parent = deletingLastPathComponent()
        if realpath(parent.path, &buf) != nil {
            return String(cString: buf) + "/" + lastPathComponent
        }
        return path
    }
}
