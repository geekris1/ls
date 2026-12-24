import AppKit
import Combine
import Foundation
import ProximityCore

@MainActor
final class StatusBarController: NSObject {
    private let coordinator: AppCoordinator
    private let togglePopoverAction: (NSStatusBarButton?) -> Void
    private let openOnboardingAction: (NSStatusBarButton?) -> Void

    private let statusItem: NSStatusItem
    private let contextMenu = NSMenu()
    private let pauseResumeItem = NSMenuItem(title: "暂停监测", action: #selector(handleTogglePause), keyEquivalent: "p")
    private let calibrateItem = NSMenuItem(title: "立即校准坐姿 (1m)", action: #selector(handleCalibrate), keyEquivalent: "k")
    private let onboardingItem = NSMenuItem(title: "权限与设备向导…", action: #selector(handleOpenOnboarding), keyEquivalent: "")
    private let openLogItem = NSMenuItem(title: "打开日志文件", action: #selector(handleOpenLogFile), keyEquivalent: "l")
    private let quitItem = NSMenuItem(title: "退出 ProximityLock", action: #selector(handleQuit), keyEquivalent: "q")

    private var cancellables: Set<AnyCancellable> = []

    init(
        coordinator: AppCoordinator,
        togglePopoverAction: @escaping (NSStatusBarButton?) -> Void,
        openOnboardingAction: @escaping (NSStatusBarButton?) -> Void
    ) {
        self.coordinator = coordinator
        self.togglePopoverAction = togglePopoverAction
        self.openOnboardingAction = openOnboardingAction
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
        let stateStream = Publishers.CombineLatest4(
            coordinator.$phase,
            coordinator.$estimatedMeters,
            coordinator.$filteredRSSI,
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
        if let button = statusItem.button {
            let symbolName = symbolName(for: coordinator.phase)
            if let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: coordinator.phaseDescription) {
                image.isTemplate = true
                button.image = image
                button.imagePosition = .imageLeading
            }

            if !coordinator.isPaused,
               coordinator.config.hasTargetDevice,
               let meters = coordinator.estimatedMeters {
                button.title = String(format: " %.1fm", meters)
            } else {
                button.title = ""
            }
        }

        pauseResumeItem.title = coordinator.isPaused ? "恢复监测" : "暂停监测"

        if coordinator.isCalibrating {
            let percent = Int((coordinator.calibrationProgress * 100).rounded())
            calibrateItem.title = "取消校准（\(percent)%）"
            calibrateItem.isEnabled = true
        } else {
            calibrateItem.title = "立即校准坐姿 (1m)"
            calibrateItem.isEnabled = coordinator.config.hasTargetDevice
        }
    }

    private func symbolName(for phase: ProximityPhase) -> String {
        switch phase {
        case .paused:
            return "pause.circle"
        case .unpaired:
            return "antenna.radiowaves.left.and.right.slash"
        case .armedNear:
            return "lock.open.fill"
        case .locking:
            return "lock.rotation"
        case .lockedStay:
            return "lock.fill"
        case .lockedAway:
            return "lock.shield.fill"
        case .unlocking:
            return "key.fill"
        case .unlockCooldown:
            return "exclamationmark.lock.fill"
        }
    }

    @objc private func handleStatusBarClick() {
        guard let event = NSApp.currentEvent else {
            togglePopoverAction(statusItem.button)
            return
        }
        if event.type == .rightMouseUp {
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
