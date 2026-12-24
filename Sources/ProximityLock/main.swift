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

        let statusBar = StatusBarController(
            coordinator: coordinator,
            togglePopoverAction: { [weak settingsController] button in
                settingsController?.togglePopover(relativeTo: button)
            },
            openOnboardingAction: { [weak settingsController] button in
                settingsController?.showPopover(relativeTo: button)
            },
            closePopoverAction: { [weak settingsController] in
                settingsController?.closePopover()
            }
        )
        self.statusBarController = statusBar

        coordinator.start()

        if coordinator.showOnboarding || !coordinator.config.hasTargetDevice {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak settingsController, weak statusBar] in
                settingsController?.showPopover(relativeTo: statusBar?.button)
            }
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
