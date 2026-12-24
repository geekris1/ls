import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var coordinator: AppCoordinator?
    private var statusBarController: StatusBarController?
    private var settingsWindowController: SettingsWindowController?

    @MainActor
    func applicationDidFinishLaunching(_ notification: Notification) {
        let coordinator = AppCoordinator()
        self.coordinator = coordinator

        let settingsController = SettingsWindowController(coordinator: coordinator)
        self.settingsWindowController = settingsController

        self.statusBarController = StatusBarController(coordinator: coordinator) { [weak settingsController] in
            settingsController?.showAndActivate()
        }

        coordinator.start()

        if coordinator.showOnboarding || !coordinator.config.hasTargetDevice {
            settingsController.showAndActivate()
        }
    }

    @MainActor
    func applicationWillTerminate(_ notification: Notification) {
        coordinator?.stop()
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
