import Foundation
import CoreServices

final class FolderWatcher: @unchecked Sendable {
    let root: URL
    private var stream: FSEventStreamRef?
    private let handler: ([FileEvent]) -> Void
    private let queue: DispatchQueue

    init(root: URL, handler: @escaping ([FileEvent]) -> Void) {
        self.root = root
        self.handler = handler
        self.queue = DispatchQueue(label: "\(AppPaths.bundleId).fsevents.\(UUID().uuidString.prefix(8))")
    }

    func start() {
        guard stream == nil else { return }

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )

        let pathsToWatch = [root.path] as CFArray
        let flags: UInt32 = UInt32(
            kFSEventStreamCreateFlagFileEvents
            | kFSEventStreamCreateFlagNoDefer
            | kFSEventStreamCreateFlagUseCFTypes
        )

        let callback: FSEventStreamCallback = { (_, info, numEvents, eventPaths, eventFlags, _) in
            guard let info = info else { return }
            let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
            let cfPaths = unsafeBitCast(eventPaths, to: CFArray.self)
            guard let paths = cfPaths as? [String] else { return }

            var events: [FileEvent] = []
            events.reserveCapacity(numEvents)
            for i in 0..<numEvents {
                let bits = eventFlags[i]
                let path = paths[i]
                let url = URL(fileURLWithPath: path)
                let kind: FileEvent.Kind
                if bits & UInt32(kFSEventStreamEventFlagItemRemoved) != 0 {
                    kind = .removed
                } else if bits & UInt32(kFSEventStreamEventFlagItemRenamed) != 0 {
                    kind = .renamed
                } else {
                    kind = .createdOrModified
                }
                events.append(FileEvent(url: url, kind: kind, timestamp: Date()))
            }
            watcher.handler(events)
        }

        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            pathsToWatch,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.5,
            flags
        ) else {
            Logger.shared.error("Failed to create FSEventStream for \(root.path)")
            return
        }

        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)
        self.stream = stream
        Logger.shared.info("Watching \(root.path)")
    }

    func stop() {
        guard let stream = stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    deinit { stop() }
}
