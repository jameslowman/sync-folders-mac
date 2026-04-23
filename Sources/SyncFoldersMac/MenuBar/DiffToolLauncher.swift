import Foundation
import AppKit

enum DiffToolLauncher {
    enum LaunchError: Error, LocalizedError {
        case noToolAvailable
        var errorDescription: String? {
            "No diff tool found. Install Meld with `brew install --cask meld`, "
            + "or install Xcode Command Line Tools to get FileMerge (`opendiff`)."
        }
    }

    enum Tool {
        case meld(executable: String)
        case opendiff
    }

    // Pick the best available diff tool. Prefer Meld since it's the user's stated choice;
    // fall back to FileMerge (`opendiff`) which ships with Command Line Tools.
    static func detect() -> Tool? {
        let meldCandidates = ["/opt/homebrew/bin/meld", "/usr/local/bin/meld", "/usr/bin/meld"]
        if let meld = meldCandidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
            return .meld(executable: meld)
        }
        if FileManager.default.isExecutableFile(atPath: "/usr/bin/opendiff") {
            return .opendiff
        }
        return nil
    }

    static func compare(left: URL, right: URL, leftLabel: String, rightLabel: String) throws {
        guard let tool = detect() else { throw LaunchError.noToolAvailable }

        let proc = Process()
        switch tool {
        case .meld(let exe):
            proc.executableURL = URL(fileURLWithPath: exe)
            proc.arguments = [
                "--label=\(leftLabel)", left.path,
                "--label=\(rightLabel)", right.path,
            ]
        case .opendiff:
            // opendiff doesn't take --label; FileMerge shows the file path in the title bar.
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/opendiff")
            proc.arguments = [left.path, right.path]
        }
        try proc.run()
    }
}
