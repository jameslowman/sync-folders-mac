// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SyncFoldersMac",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "SyncFoldersMac",
            path: "Sources/SyncFoldersMac"
        )
    ]
)
