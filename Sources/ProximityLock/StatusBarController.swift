import AppKit
import Combine
import Foundation
import ProximityCore

@MainActor
final class StatusBarController: NSObject {
    private let coordinator: AppCoordinator
    private let openSettingsAction: () -> Void

    private let statusItem: NSStatusItem
    private let menu = NSMenu()
    private let statusInfoItem = NSMenuItem(title: "状态：初始化中", action: nil, keyEquivalent: "")
    private let deviceInfoItem = NSMenuItem(title: "设备：未绑定", action: nil, keyEquivalent: "")
    private let pauseResumeItem = NSMenuItem(title: "暂停监测", action: #selector(handleTogglePause), keyEquivalent: "p")
    private let calibrateItem = NSMenuItem(title: "立即校准坐姿 (1m)", action: #selector(handleCalibrate), keyEquivalent: "k")
    private let onboardingItem = NSMenuItem(title: "权限与设备向导…", action: #selector(handleOpenOnboarding), keyEquivalent: "")
    private let settingsItem = NSMenuItem(title: "偏好设置…", action: #selector(handleOpenSettings), keyEquivalent: ",")
    private let quitItem = NSMenuItem(title: "退出 ProximityLock", action: #selector(handleQuit), keyEquivalent: "q")

    private var cancellables: Set<AnyCancellable> = []

    init(coordinator: AppCoordinator, openSettingsAction: @escaping () -> Void) {
        self.coordinator = coordinator
        self.openSettingsAction = openSettingsAction
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        setupMenu()
        bindCoordinator()
        refreshUI()
    }

    private func setupMenu() {
        statusInfoItem.isEnabled = false
        deviceInfoItem.isEnabled = false

        pauseResumeItem.target = self
        calibrateItem.target = self
        onboardingItem.target = self
        settingsItem.target = self
        quitItem.target = self

        menu.addItem(statusInfoItem)
        menu.addItem(deviceInfoItem)
        menu.addItem(.separator())
        menu.addItem(pauseResumeItem)
        menu.addItem(calibrateItem)
        menu.addItem(onboardingItem)
        menu.addItem(settingsItem)
        menu.addItem(.separator())
        menu.addItem(quitItem)

        statusItem.menu = menu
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

        statusInfoItem.title = "状态：\(coordinator.phaseDescription)"

        if let name = coordinator.config.targetDeviceName, coordinator.config.hasTargetDevice {
            if let rssi = coordinator.filteredRSSI, let meters = coordinator.estimatedMeters {
                deviceInfoItem.title = String(format: "设备：%@ (%.1fm / %.0f dBm)", name, meters, rssi)
            } else {
                deviceInfoItem.title = "设备：\(name)（等待信号…）"
            }
        } else {
            deviceInfoItem.title = "设备：未绑定"
        }

        pauseResumeItem.title = coordinator.isPaused ? "恢复监测" : "暂停监测"

        if coordinator.isCalibrating {
            let percent = Int((coordinator.calibrationProgress * 100).rounded())
            calibrateItem.title = "取消校准（进行中 \(percent)%）"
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
        openSettingsAction()
    }

    @objc private func handleOpenSettings() {
        openSettingsAction()
    }

    @objc private func handleQuit() {
        coordinator.stop()
        NSApplication.shared.terminate(nil)
    }
}
