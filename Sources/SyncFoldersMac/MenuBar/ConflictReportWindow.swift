import AppKit
import SwiftUI

@MainActor
final class ConflictReportWindow {
    private var window: NSWindow?

    func present(coordinator: EngineCoordinator) {
        if let existing = window, existing.isVisible {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }
        let view = ConflictReportView(coordinator: coordinator) { [weak self] in
            self?.window?.close()
            self?.window = nil
        }
        let hosting = NSHostingController(rootView: view)
        let win = NSWindow(contentViewController: hosting)
        win.title = "Conflict Files"
        win.styleMask = [.titled, .closable, .resizable]
        win.isReleasedWhenClosed = false
        win.setFrameAutosaveName("ConflictReportWindow")
        win.center()
        self.window = win
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }
}
