import AppKit
import Combine
import Foundation
import ProximityCore

@MainActor
final class StatusBarController: NSObject {
    private struct RenderKey: Equatable {
        let pose: ShibaMenuPose
        let title: String
        let isPaused: Bool
        let isCalibrating: Bool
        let calibrationPercent: Int
        let hasTargetDevice: Bool
    }

    private let coordinator: AppCoordinator
    private let togglePopoverAction: (NSStatusBarButton?) -> Void
    private let openOnboardingAction: (NSStatusBarButton?) -> Void
    private let closePopoverAction: () -> Void

    private let statusItem: NSStatusItem
    private let contextMenu = NSMenu()
    private let pauseResumeItem = NSMenuItem(title: "暂停监测", action: #selector(handleTogglePause), keyEquivalent: "p")
    private let calibrateItem = NSMenuItem(title: "校准解锁基准", action: #selector(handleCalibrate), keyEquivalent: "k")
    private let onboardingItem = NSMenuItem(title: "权限与设备向导…", action: #selector(handleOpenOnboarding), keyEquivalent: "")
    private let openLogItem = NSMenuItem(title: "打开日志文件", action: #selector(handleOpenLogFile), keyEquivalent: "l")
    private let quitItem = NSMenuItem(title: "退出 ProximityLock", action: #selector(handleQuit), keyEquivalent: "q")

    private var cancellables: Set<AnyCancellable> = []
    private var lastRenderedKey: RenderKey?

    init(
        coordinator: AppCoordinator,
        togglePopoverAction: @escaping (NSStatusBarButton?) -> Void,
        openOnboardingAction: @escaping (NSStatusBarButton?) -> Void,
        closePopoverAction: @escaping () -> Void = {}
    ) {
        self.coordinator = coordinator
        self.togglePopoverAction = togglePopoverAction
        self.openOnboardingAction = openOnboardingAction
        self.closePopoverAction = closePopoverAction
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        setupStatusButton()
        setupContextMenu()
        bindCoordinator()
        refreshUI()
    }

    var button: NSStatusBarButton? {
        statusItem.button
    }

    private func setupStatusButton() {
        guard let button = statusItem.button else { return }
        button.target = self
        button.action = #selector(handleStatusBarClick)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    private func setupContextMenu() {
        pauseResumeItem.target = self
        calibrateItem.target = self
        onboardingItem.target = self
        openLogItem.target = self
        quitItem.target = self

        contextMenu.addItem(pauseResumeItem)
        contextMenu.addItem(calibrateItem)
        contextMenu.addItem(onboardingItem)
        contextMenu.addItem(openLogItem)
        contextMenu.addItem(.separator())
        contextMenu.addItem(quitItem)
    }

    private func bindCoordinator() {
        let stateStream = Publishers.CombineLatest3(
            coordinator.$phase,
            coordinator.$estimatedMeters,
            coordinator.$isPaused
        ).map { _ in () }

        let configAndCalibrationStream = Publishers.CombineLatest3(
            coordinator.$config,
            coordinator.$isCalibrating,
            coordinator.$calibrationProgress
        ).map { _ in () }

        Publishers.Merge(stateStream, configAndCalibrationStream)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshUI()
            }
            .store(in: &cancellables)
    }

    private func refreshUI() {
        let pose = shibaPose(for: coordinator.phase)
        let title: String
        if !coordinator.isPaused,
           coordinator.config.hasTargetDevice,
           let meters = coordinator.estimatedMeters {
            title = String(format: " %.1fm", meters)
        } else {
            title = ""
        }
        let calibrationPercent = coordinator.isCalibrating
            ? Int((coordinator.calibrationProgress * 100).rounded())
            : -1
        let renderKey = RenderKey(
            pose: pose,
            title: title,
            isPaused: coordinator.isPaused,
            isCalibrating: coordinator.isCalibrating,
            calibrationPercent: calibrationPercent,
            hasTargetDevice: coordinator.config.hasTargetDevice
        )
        guard renderKey != lastRenderedKey else { return }
        lastRenderedKey = renderKey

        if let button = statusItem.button {
            let image = MenuBarShibaIcon.image(for: pose)
            image.accessibilityDescription = coordinator.phaseDescription
            button.image = image
            button.imagePosition = .imageLeading
            button.title = title
        }

        pauseResumeItem.title = coordinator.isPaused ? "恢复监测" : "暂停监测"

        if coordinator.isCalibrating {
            calibrateItem.title = "取消校准（\(calibrationPercent)%）"
            calibrateItem.isEnabled = true
        } else {
            calibrateItem.title = "校准解锁基准"
            calibrateItem.isEnabled = coordinator.config.hasTargetDevice
        }
    }

    private func shibaPose(for phase: ProximityPhase) -> ShibaMenuPose {
        switch phase {
        case .armedNear, .unlocking:
            return .awake
        case .locking, .lockedStay, .lockedAway:
            return .guarding
        case .paused, .unpaired, .unlockCooldown:
            return .sleeping
        }
    }

    @objc private func handleStatusBarClick() {
        guard let event = NSApp.currentEvent else {
            togglePopoverAction(statusItem.button)
            return
        }
        let isContextMenuTrigger = event.type == .rightMouseUp
            || (event.type == .leftMouseUp && event.modifierFlags.contains(.control))
        if isContextMenuTrigger {
            closePopoverAction()
            statusItem.menu = contextMenu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else {
            togglePopoverAction(statusItem.button)
        }
    }

    @objc private func handleTogglePause() {
        coordinator.togglePause()
    }

    @objc private func handleCalibrate() {
        if coordinator.isCalibrating {
            coordinator.cancelCalibration()
        } else {
            coordinator.startSeatedCalibration()
        }
    }

    @objc private func handleOpenOnboarding() {
        coordinator.reopenOnboarding()
        openOnboardingAction(statusItem.button)
    }

    @objc private func handleOpenLogFile() {
        coordinator.openLogFile()
    }

    @objc private func handleQuit() {
        coordinator.stop()
        NSApplication.shared.terminate(nil)
    }
}
