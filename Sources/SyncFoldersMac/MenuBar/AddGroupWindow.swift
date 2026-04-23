import AppKit
import SwiftUI

@MainActor
final class AddGroupWindow {
    private var window: NSWindow?

    func present(coordinator: EngineCoordinator) {
        if let existing = window, existing.isVisible {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let view = AddGroupView(coordinator: coordinator) { [weak self] in
            self?.window?.close()
            self?.window = nil
        }
        let hosting = NSHostingController(rootView: view)
        let win = NSWindow(contentViewController: hosting)
        win.title = "Add Sync Group"
        win.styleMask = [.titled, .closable]
        win.isReleasedWhenClosed = false
        win.setFrameAutosaveName("AddSyncGroupWindow")
        win.center()
        self.window = win
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }
}
