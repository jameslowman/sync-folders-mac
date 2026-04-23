import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var coordinator: EngineCoordinator?
    private var menuBarController: MenuBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppPaths.ensureSupportDirectories()
        Logger.shared.info("SyncFoldersMac launching")

        let config = ConfigStore.shared.load()
        let coordinator = EngineCoordinator(initialConfig: config)
        self.coordinator = coordinator

        let controller = MenuBarController(coordinator: coordinator)
        controller.install()
        self.menuBarController = controller

        Task { await coordinator.start() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        Logger.shared.info("SyncFoldersMac shutting down")
        if let coordinator = coordinator {
            let semaphore = DispatchSemaphore(value: 0)
            Task {
                await coordinator.stop()
                semaphore.signal()
            }
            _ = semaphore.wait(timeout: .now() + 2)
        }
    }
}
