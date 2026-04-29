import Foundation

@MainActor
final class EngineCoordinator {
    private(set) var config: Config
    private var engines: [UUID: SyncEngine] = [:]

    init(initialConfig: Config) {
        self.config = initialConfig
    }

    func start() async {
        for group in config.groups {
            await startEngine(for: group)
        }
    }

    func stop() async {
        for engine in engines.values {
            await engine.stop()
        }
        engines.removeAll()
    }

    func addGroup(_ group: SyncGroup) async throws {
        config.groups.append(group)
        try ConfigStore.shared.save(config)
        await startEngine(for: group)
    }

    func addPeer(toGroupId id: UUID, peer: URL) async throws {
        guard let idx = config.groups.firstIndex(where: { $0.id == id }) else { return }
        let existing = config.groups[idx]
        let canonical = peer.canonicalPath
        if existing.peerPaths.contains(canonical) { return }

        if let engine = engines.removeValue(forKey: id) {
            await engine.stop()
        }
        let updated = SyncGroup(
            id: existing.id,
            name: existing.name,
            peers: existing.peerURLs + [peer]
        )
        config.groups[idx] = updated
        try ConfigStore.shared.save(config)
        await startEngine(for: updated)
    }

    func removeGroup(id: UUID) async throws {
        if let engine = engines.removeValue(forKey: id) {
            await engine.stop()
        }
        config.groups.removeAll { $0.id == id }
        try ConfigStore.shared.save(config)
    }

    func forceResync(groupId: UUID) async {
        await engines[groupId]?.forceResync()
    }

    func setPaused(_ paused: Bool) async throws {
        config.paused = paused
        try ConfigStore.shared.save(config)
        for engine in engines.values {
            await engine.setPaused(paused)
        }
    }

    func scanAllGroupsForConflicts() -> [ConflictFinding] {
        config.groups.flatMap { ConflictScanner.scan(group: $0) }
    }

    private func startEngine(for group: SyncGroup) async {
        let engine = SyncEngine(group: group)
        await engine.setPaused(config.paused)
        await engine.start()
        engines[group.id] = engine
    }
}
