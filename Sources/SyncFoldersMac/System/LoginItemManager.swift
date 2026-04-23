import Foundation

enum LoginItemManager {
    static var isEnabled: Bool {
        FileManager.default.fileExists(atPath: AppPaths.launchAgentURL.path)
    }

    static func enable(executablePath: String) throws {
        let fm = FileManager.default
        try fm.createDirectory(
            at: AppPaths.launchAgentURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let home = NSHomeDirectory()
        let plist: [String: Any] = [
            "Label": AppPaths.bundleId,
            "ProgramArguments": [executablePath],
            "RunAtLoad": true,
            "KeepAlive": true,
            "StandardOutPath": "\(home)/Library/Logs/\(AppPaths.appName).log",
            "StandardErrorPath": "\(home)/Library/Logs/\(AppPaths.appName).log"
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: AppPaths.launchAgentURL, options: .atomic)
        _ = runLaunchctl(["bootout", "gui/\(getuid())", AppPaths.launchAgentURL.path])
        _ = runLaunchctl(["bootstrap", "gui/\(getuid())", AppPaths.launchAgentURL.path])
    }

    static func disable() {
        _ = runLaunchctl(["bootout", "gui/\(getuid())", AppPaths.launchAgentURL.path])
        try? FileManager.default.removeItem(at: AppPaths.launchAgentURL)
    }

    @discardableResult
    private static func runLaunchctl(_ args: [String]) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = args
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus
        } catch {
            return -1
        }
    }
}
