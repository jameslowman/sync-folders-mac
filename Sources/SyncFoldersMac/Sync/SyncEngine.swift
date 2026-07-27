import Foundation

actor SyncEngine {
    let group: SyncGroup
    private let stateStore: StateStore
    private let baselineStore: BaselineStore
    private var watchers: [URL: FolderWatcher] = [:]
    private var debounceTask: Task<Void, Never>?
    private var pendingEvents: [URL: [FileEvent]] = [:]
    private var recentlyWritten: [String: Date] = [:]
    private var paused = false

    private struct Chosen {
        let peer: URL
        let url: URL
        let mtime: Date?
        let exists: Bool
    }

    private struct PeerSnapshot {
        let peer: URL
        let url: URL
        let hash: String
        let mtime: Date
    }

    init(group: SyncGroup) {
        self.group = group
        self.stateStore = StateStore(groupId: group.id)
        self.baselineStore = BaselineStore(groupId: group.id)
    }

    func start() async {
        await initialSync()
        prewarmBaselines()
        for peer in group.peerURLs {
            let watcher = FolderWatcher(root: peer) { [weak self] events in
                Task { await self?.receive(events: events, fromPeer: peer) }
            }
            watcher.start()
            watchers[peer] = watcher
        }
    }

    func stop() {
        for watcher in watchers.values { watcher.stop() }
        watchers.removeAll()
        debounceTask?.cancel()
        debounceTask = nil
        stateStore.flush()
    }

    func setPaused(_ value: Bool) {
        paused = value
        Logger.shared.info("Group '\(group.name)' \(value ? "paused" : "resumed")")
    }

    func forceResync() async {
        Logger.shared.info("Force resync: \(group.name)")
        await initialSync()
        prewarmBaselines()
    }

    // MARK: - Initial sync

    private func initialSync() async {
        let fm = FileManager.default
        var allRelPaths = Set<String>()

        for peer in group.peerURLs {
            try? fm.createDirectory(at: peer, withIntermediateDirectories: true)
            guard let enumerator = fm.enumerator(
                at: peer,
                includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey],
                options: []
            ) else { continue }

            while let next = enumerator.nextObject() {
                guard let url = next as? URL else { continue }
                let rel = relativePath(of: url, in: peer)
                if rel.isEmpty { continue }
                if Ignore.shouldIgnore(relativePath: rel) {
                    if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                        enumerator.skipDescendants()
                    }
                    continue
                }
                let isFile = (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? false
                if isFile { allRelPaths.insert(rel) }
            }
        }

        for rel in allRelPaths {
            reconcile(relativePath: rel)
        }
        Logger.shared.info("Initial sync done for '\(group.name)': \(allRelPaths.count) paths")
    }

    // Pre-populate the baseline store from peers' current contents so the very first
    // post-upgrade conflict still has a baseline to merge against. Without this, brand-new
    // installs (or installs that pre-date the baseline cache) would always fall through
    // to last-write-wins on the first conflict.
    private func prewarmBaselines() {
        let allState = stateStore.all()
        for (rel, fileState) in allState {
            if baselineStore.contentURL(for: fileState.sha256) != nil { continue }
            for peer in group.peerURLs {
                let url = peer.appendingPathComponent(rel)
                guard FileManager.default.fileExists(atPath: url.path) else { continue }
                if let hash = try? Hashing.sha256(of: url), hash == fileState.sha256 {
                    baselineStore.save(contentOf: url, hash: fileState.sha256)
                    break
                }
            }
        }
    }

    // MARK: - Event handling

    private func receive(events: [FileEvent], fromPeer peer: URL) async {
        guard !paused else { return }

        let filtered = events.filter { event in
            let rel = relativePath(of: event.url, in: peer)
            if rel.isEmpty { return false }
            if Ignore.shouldIgnore(relativePath: rel) { return false }
            // Must exceed FSEvents latency (0.5s) + debounce (0.4s), or our own writes
            // re-enter the pipeline and get re-hashed on every peer.
            if let writtenAt = recentlyWritten[event.url.canonicalPath],
               Date().timeIntervalSince(writtenAt) < 2.0 {
                return false
            }
            return true
        }
        guard !filtered.isEmpty else { return }

        pendingEvents[peer, default: []].append(contentsOf: filtered)
        scheduleProcess()
    }

    private func scheduleProcess() {
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            await self?.processPending()
        }
    }

    private func processPending() async {
        let snapshot = pendingEvents
        pendingEvents.removeAll()
        cleanupRecentlyWritten()

        var perPath: [String: Chosen] = [:]
        let fm = FileManager.default

        for (peer, events) in snapshot {
            for event in events {
                let rel = relativePath(of: event.url, in: peer)
                let exists = fm.fileExists(atPath: event.url.path)
                let mtime: Date? = exists
                    ? (try? event.url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
                    : nil
                let candidate = Chosen(peer: peer, url: event.url, mtime: mtime, exists: exists)
                if let existing = perPath[rel] {
                    if preferNew(candidate, over: existing) {
                        perPath[rel] = candidate
                    }
                } else {
                    perPath[rel] = candidate
                }
            }
        }

        for (rel, info) in perPath {
            if info.exists {
                let isDir = (try? info.url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if isDir { continue }
                reconcile(relativePath: rel)
            } else {
                handleDelete(relativePath: rel, originatingPeer: info.peer)
            }
        }
    }

    // MARK: - Reconcile (the heart of the engine)

    // For a single relative path: gather the current state of every peer, decide which
    // content is canonical (handling 3-way merges if multiple peers diverged from the
    // baseline), then write the canonical content to every peer atomically. This is the
    // multi-peer-aware replacement for the old per-pair Mirror.propagate.
    private func reconcile(relativePath rel: String) {
        let fm = FileManager.default
        let baseline = stateStore.get(rel)

        var snapshots: [PeerSnapshot] = []
        for peer in group.peerURLs {
            let url = peer.appendingPathComponent(rel)
            guard fm.fileExists(atPath: url.path) else { continue }
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDir { continue }
            let attrs = try? fm.attributesOfItem(atPath: url.path)
            let mtime = (attrs?[.modificationDate] as? Date) ?? .distantPast
            let size = (attrs?[.size] as? NSNumber)?.int64Value ?? -1
            let hash: String
            // rsync-style quick check: size+mtime match the last synced state → trust the
            // stored hash instead of re-reading the file. Falls back to hashing on any doubt.
            if let baseline, baseline.size == size,
               abs(baseline.mtime.timeIntervalSince(mtime)) < 0.001 {
                hash = baseline.sha256
            } else if let computed = try? Hashing.sha256(of: url) {
                hash = computed
            } else {
                continue
            }
            snapshots.append(PeerSnapshot(peer: peer, url: url, hash: hash, mtime: mtime))
        }

        guard !snapshots.isEmpty else { return }

        // Group peers by content hash. If they all agree, we're done.
        let uniqueHashes = Set(snapshots.map(\.hash))
        if uniqueHashes.count == 1 {
            let only = snapshots[0]
            // Persist state if it's drifted (e.g. a peer was edited identically in two places).
            if baseline?.sha256 != only.hash {
                persistState(rel: rel, snapshot: only)
            }
            // Make sure peers that don't yet have this file get it.
            for peer in group.peerURLs where !snapshots.contains(where: { $0.peer == peer }) {
                writeContent(of: only.url, to: peer.appendingPathComponent(rel))
            }
            return
        }

        // Divergence. Find peers whose content differs from baseline (the "edits").
        let changedSinceBaseline = snapshots.filter { $0.hash != baseline?.sha256 }

        var canonicalContent: Data
        var conflictPreservations: [PeerSnapshot] = []

        if changedSinceBaseline.count <= 1 {
            // Standard one-edit case: the only changed peer wins, everyone else is at baseline.
            let winner = changedSinceBaseline.first ?? snapshots.max(by: { $0.mtime < $1.mtime })!
            guard let content = try? Data(contentsOf: winner.url) else { return }
            canonicalContent = content
        } else {
            // Multiple peers changed since baseline → real conflict.
            let ordered = changedSinceBaseline.sorted(by: { $0.mtime < $1.mtime })
            if let baselineHash = baseline?.sha256,
               let baselineContent = baselineStore.load(hash: baselineHash) {
                // Iterative diff3: fold each newer divergent version into the running merge.
                var current = (try? Data(contentsOf: ordered[0].url)) ?? Data()
                for next in ordered.dropFirst() {
                    guard let nextContent = try? Data(contentsOf: next.url) else { continue }
                    if let merged = ConflictMerger.merge(mine: current, base: baselineContent, yours: nextContent) {
                        current = merged
                        Logger.shared.info("Merged \(rel): folded \(next.peer.lastPathComponent) into running result")
                    } else {
                        // Couldn't merge cleanly → preserve this peer's version locally as a conflict file
                        // and continue with the running merge.
                        conflictPreservations.append(next)
                    }
                }
                canonicalContent = current
            } else {
                // No baseline available → fall back to LWW. Newest wins; older divergent peers
                // keep their version as .conflict-<ts>.
                let newest = ordered.last!
                guard let content = try? Data(contentsOf: newest.url) else { return }
                canonicalContent = content
                for older in ordered.dropLast() {
                    conflictPreservations.append(older)
                }
            }
        }

        // Move conflict-loser files aside before we overwrite them with the canonical content.
        for cp in conflictPreservations {
            let conflictURL = cp.url.deletingLastPathComponent()
                .appendingPathComponent(makeConflictName(cp.url.lastPathComponent))
            do {
                try fm.moveItem(at: cp.url, to: conflictURL)
                Logger.shared.warn("Conflict preserved: \(conflictURL.path)")
            } catch {
                Logger.shared.error("Failed to preserve conflict for \(cp.url.path): \(error.localizedDescription)")
            }
        }

        // Write canonical content to every peer that doesn't already have it.
        let canonicalHash = Hashing.sha256(of: canonicalContent)
        let mtime = Date()
        for peer in group.peerURLs {
            let dest = peer.appendingPathComponent(rel)
            if let existingHash = try? Hashing.sha256(of: dest), existingHash == canonicalHash {
                continue
            }
            do {
                try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                let tempURL = dest.deletingLastPathComponent()
                    .appendingPathComponent(".sync-tmp-\(UUID().uuidString.prefix(8))-\(dest.lastPathComponent)")
                try canonicalContent.write(to: tempURL)
                if fm.fileExists(atPath: dest.path) {
                    try fm.removeItem(at: dest)
                }
                try fm.moveItem(at: tempURL, to: dest)
                try fm.setAttributes([.modificationDate: mtime], ofItemAtPath: dest.path)
                markRecentlyWritten(dest)
                Logger.shared.info("Reconciled \(rel) → \(peer.lastPathComponent)")
            } catch {
                Logger.shared.error("Failed write \(rel) → \(peer.lastPathComponent): \(error.localizedDescription)")
            }
        }

        let size = Int64(canonicalContent.count)
        stateStore.set(rel, state: FileState(sha256: canonicalHash, mtime: mtime, size: size))
        // Save the new canonical content as the baseline for future conflicts.
        let firstPeerURL = group.peerURLs[0].appendingPathComponent(rel)
        if fm.fileExists(atPath: firstPeerURL.path) {
            baselineStore.save(contentOf: firstPeerURL, hash: canonicalHash)
        }
    }

    private func persistState(rel: String, snapshot: PeerSnapshot) {
        let attrs = try? FileManager.default.attributesOfItem(atPath: snapshot.url.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        stateStore.set(rel, state: FileState(sha256: snapshot.hash, mtime: snapshot.mtime, size: size))
        baselineStore.save(contentOf: snapshot.url, hash: snapshot.hash)
    }

    private func writeContent(of source: URL, to dest: URL) {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            let tempURL = dest.deletingLastPathComponent()
                .appendingPathComponent(".sync-tmp-\(UUID().uuidString.prefix(8))-\(dest.lastPathComponent)")
            try fm.copyItem(at: source, to: tempURL)
            if fm.fileExists(atPath: dest.path) {
                try fm.removeItem(at: dest)
            }
            try fm.moveItem(at: tempURL, to: dest)
            markRecentlyWritten(dest)
            Logger.shared.info("Backfilled \(dest.path)")
        } catch {
            Logger.shared.error("Failed backfill \(dest.path): \(error.localizedDescription)")
        }
    }

    private func handleDelete(relativePath rel: String, originatingPeer: URL) {
        let fm = FileManager.default
        for peer in group.peerURLs where peer != originatingPeer {
            let url = peer.appendingPathComponent(rel)
            guard fm.fileExists(atPath: url.path) else { continue }
            do {
                try Trash.move(file: url, peerRoot: peer, peerName: peer.lastPathComponent, groupId: group.id)
                markRecentlyWritten(url)
                Logger.shared.info("Moved to trash: \(url.path)")
            } catch {
                Logger.shared.error("Failed to trash \(url.path): \(error.localizedDescription)")
            }
        }
        stateStore.remove(rel)
    }

    private func makeConflictName(_ filename: String) -> String {
        let ts = Trash.filenameTimestamp()
        let url = URL(fileURLWithPath: filename)
        let stem = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        return ext.isEmpty ? "\(stem).conflict-\(ts)" : "\(stem).conflict-\(ts).\(ext)"
    }

    private func preferNew(_ candidate: Chosen, over existing: Chosen) -> Bool {
        if candidate.exists != existing.exists { return candidate.exists }
        let c = candidate.mtime ?? .distantPast
        let e = existing.mtime ?? .distantPast
        return c > e
    }

    private func relativePath(of url: URL, in root: URL) -> String {
        let rootPath = root.canonicalPath
        let urlPath = url.canonicalPath
        if urlPath == rootPath { return "" }
        if urlPath.hasPrefix(rootPath + "/") {
            return String(urlPath.dropFirst(rootPath.count + 1))
        }
        return urlPath
    }

    private func markRecentlyWritten(_ url: URL) {
        recentlyWritten[url.canonicalPath] = Date()
    }

    private func cleanupRecentlyWritten() {
        let cutoff = Date().addingTimeInterval(-10)
        recentlyWritten = recentlyWritten.filter { $0.value > cutoff }
    }
}
