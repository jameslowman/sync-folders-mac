import AppKit

@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    private let statusItem: NSStatusItem
    private let coordinator: EngineCoordinator
    private let addGroupWindow = AddGroupWindow()
    private let conflictReportWindow = ConflictReportWindow()

    init(coordinator: EngineCoordinator) {
        self.coordinator = coordinator
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
    }

    func install() {
        if let button = statusItem.button {
            button.image = NSImage(
                systemSymbolName: "arrow.triangle.2.circlepath",
                accessibilityDescription: "Sync Folders"
            )
            button.image?.isTemplate = true
        }
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        rebuildMenu()
    }

    // MARK: - NSMenuDelegate

    func menuWillOpen(_ menu: NSMenu) {
        rebuildMenu()
    }

    // MARK: - Build

    private func rebuildMenu() {
        guard let menu = statusItem.menu else { return }
        menu.removeAllItems()

        let header = NSMenuItem(title: "Sync Folders", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        let groups = coordinator.config.groups
        if groups.isEmpty {
            let none = NSMenuItem(title: "No sync groups", action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
        } else {
            for group in groups {
                let item = NSMenuItem(
                    title: "\(group.name) · \(group.peerPaths.count) peers",
                    action: nil,
                    keyEquivalent: ""
                )
                item.submenu = buildGroupSubmenu(for: group)
                menu.addItem(item)
            }
        }

        let add = NSMenuItem(title: "Add sync group…", action: #selector(addGroup(_:)), keyEquivalent: "a")
        add.target = self
        menu.addItem(add)

        menu.addItem(.separator())

        let pauseTitle = coordinator.config.paused ? "Resume syncing" : "Pause syncing"
        let pause = NSMenuItem(title: pauseTitle, action: #selector(togglePause(_:)), keyEquivalent: "")
        pause.target = self
        menu.addItem(pause)

        let loginTitle = LoginItemManager.isEnabled ? "Disable launch at login" : "Launch at login"
        let login = NSMenuItem(title: loginTitle, action: #selector(toggleLoginItem(_:)), keyEquivalent: "")
        login.target = self
        menu.addItem(login)

        let logs = NSMenuItem(title: "Show recent activity…", action: #selector(showLogs(_:)), keyEquivalent: "")
        logs.target = self
        menu.addItem(logs)

        let trash = NSMenuItem(title: "Reveal trash in Finder", action: #selector(revealTrash(_:)), keyEquivalent: "")
        trash.target = self
        menu.addItem(trash)

        let scan = NSMenuItem(title: "Scan for conflict files…", action: #selector(showConflictReport(_:)), keyEquivalent: "")
        scan.target = self
        menu.addItem(scan)

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "Quit Sync Folders", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
    }

    private func buildGroupSubmenu(for group: SyncGroup) -> NSMenu {
        let menu = NSMenu()
        for peer in group.peerURLs {
            let item = NSMenuItem(title: peer.path, action: #selector(revealPeer(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = peer
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let addPeer = NSMenuItem(title: "Add folder to this group…", action: #selector(addPeerToGroup(_:)), keyEquivalent: "")
        addPeer.target = self
        addPeer.representedObject = group.id
        menu.addItem(addPeer)
        let resync = NSMenuItem(title: "Force resync", action: #selector(forceResync(_:)), keyEquivalent: "")
        resync.target = self
        resync.representedObject = group.id
        menu.addItem(resync)
        let remove = NSMenuItem(title: "Remove group…", action: #selector(removeGroup(_:)), keyEquivalent: "")
        remove.target = self
        remove.representedObject = group.id
        menu.addItem(remove)
        return menu
    }

    // MARK: - Actions

    @objc private func addGroup(_ sender: Any?) {
        addGroupWindow.present(coordinator: coordinator)
    }

    @objc private func addPeerToGroup(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID,
              let group = coordinator.config.groups.first(where: { $0.id == id }) else { return }

        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.treatsFilePackagesAsDirectories = true
        panel.prompt = "Add"
        panel.message = "Pick a folder to add to '\(group.name)'. Its contents will be merged with the existing peers."
        guard panel.runModal() == .OK, let url = panel.url else { return }

        if group.peerPaths.contains(url.canonicalPath) {
            showAlert("That folder is already in this group.", style: .informational)
            return
        }

        Task { [weak self] in
            guard let self = self else { return }
            do {
                try await self.coordinator.addPeer(toGroupId: id, peer: url)
            } catch {
                self.showAlert("Failed to add folder: \(error.localizedDescription)", style: .critical)
            }
            self.rebuildMenu()
        }
    }

    @objc private func removeGroup(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        let alert = NSAlert()
        alert.messageText = "Remove sync group?"
        alert.informativeText = "Files on disk will be left as-is. Only this app stops syncing them."
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task { [weak self] in
            guard let self = self else { return }
            try? await self.coordinator.removeGroup(id: id)
            self.rebuildMenu()
        }
    }

    @objc private func forceResync(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        Task { await coordinator.forceResync(groupId: id) }
    }

    @objc private func togglePause(_ sender: Any?) {
        let newValue = !coordinator.config.paused
        Task { [weak self] in
            guard let self = self else { return }
            try? await self.coordinator.setPaused(newValue)
            self.rebuildMenu()
        }
    }

    @objc private func toggleLoginItem(_ sender: Any?) {
        if LoginItemManager.isEnabled {
            LoginItemManager.disable()
        } else {
            do {
                let path = Bundle.main.executablePath ?? CommandLine.arguments[0]
                try LoginItemManager.enable(executablePath: path)
            } catch {
                showAlert("Failed to enable login item: \(error.localizedDescription)", style: .critical)
            }
        }
        rebuildMenu()
    }

    @objc private func revealPeer(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc private func revealTrash(_ sender: Any?) {
        let trash = AppPaths.trashDirectory
        try? FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([trash])
    }

    @objc private func showConflictReport(_ sender: Any?) {
        conflictReportWindow.present(coordinator: coordinator)
    }

    @objc private func showLogs(_ sender: Any?) {
        let entries = Logger.shared.recent().suffix(200)
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        let text = entries.map { entry in
            "[\(formatter.string(from: entry.timestamp))] \(entry.level.rawValue.uppercased()): \(entry.message)"
        }.joined(separator: "\n")

        let alert = NSAlert()
        alert.messageText = "Recent activity"
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 640, height: 420))
        scroll.hasVerticalScroller = true
        let textView = NSTextView(frame: scroll.bounds)
        textView.string = text.isEmpty ? "(no activity yet)" : text
        textView.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        textView.isEditable = false
        textView.autoresizingMask = [.width]
        scroll.documentView = textView
        alert.accessoryView = scroll
        alert.addButton(withTitle: "Close")
        alert.runModal()
    }

    private func showAlert(_ message: String, style: NSAlert.Style) {
        let alert = NSAlert()
        alert.messageText = message
        alert.alertStyle = style
        alert.runModal()
    }
}
