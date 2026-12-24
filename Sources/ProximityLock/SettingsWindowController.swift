import AppKit
import CoreBluetooth
import ProximityCore
import SwiftUI

@MainActor
final class SettingsWindowController: NSWindowController {
    init(coordinator: AppCoordinator) {
        let rootView = SettingsRootView(coordinator: coordinator)
        let hostingView = NSHostingView(rootView: rootView)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 560),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "ProximityLock"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.isMovableByWindowBackground = true
        window.minSize = NSSize(width: 660, height: 500)
        window.center()
        window.isReleasedWhenClosed = false
        window.contentView = hostingView
        super.init(window: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func showAndActivate() {
        window?.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }
}

private enum SettingsTab: String, CaseIterable, Identifiable {
    case overview
    case tuning
    case security

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "总览与设备"
        case .tuning: return "距离与校准"
        case .security: return "解锁与权限"
        }
    }

    var icon: String {
        switch self {
        case .overview: return "dot.radiowaves.left.and.right"
        case .tuning: return "slider.horizontal.3"
        case .security: return "lock.shield"
        }
    }
}

private struct SettingsRootView: View {
    @ObservedObject var coordinator: AppCoordinator

    var body: some View {
        LiquidWindowCanvas(accentTint: windowAccentTint) {
            Group {
                if coordinator.showOnboarding {
                    OnboardingView(coordinator: coordinator)
                        .transition(.opacity)
                } else {
                    MainConsoleView(coordinator: coordinator)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.22), value: coordinator.showOnboarding)
        }
        .frame(minWidth: 660, minHeight: 500)
        .onAppear {
            coordinator.refreshPermissions()
        }
    }

    private var windowAccentTint: Color {
        if coordinator.isPaused {
            return .secondary
        }
        if coordinator.isCalibrating {
            return .orange
        }
        switch coordinator.phase {
        case .armedNear:
            return .accentColor
        case .lockedAway, .locking:
            return .orange
        case .unlocking:
            return .green
        case .unlockCooldown:
            return .red
        default:
            return .accentColor
        }
    }
}

private struct MainConsoleView: View {
    @ObservedObject var coordinator: AppCoordinator
    @State private var selectedTab: SettingsTab = .overview
    @State private var passwordDraft: String = ""
    @State private var passwordMessage: String?
    @State private var passwordMessageIsError: Bool = false
    @State private var showActivityLog: Bool = false

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    var body: some View {
        VStack(spacing: 14) {
            topNavigationBar

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch selectedTab {
                    case .overview:
                        overviewContent
                    case .tuning:
                        tuningContent
                    case .security:
                        securityContent
                    }
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 22)
                .padding(.top, 2)
            }
        }
        .padding(.top, 34)
    }

    private var topNavigationBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.accentColor)
                Text("ProximityLock")
                    .font(.system(size: 15, weight: .semibold))
            }

            Spacer()

            LiquidSegmentedControl(
                options: SettingsTab.allCases,
                selection: $selectedTab,
                title: { $0.title },
                icon: { $0.icon }
            )

            Spacer()

            Button(coordinator.isPaused ? "恢复监测" : "暂停监测") {
                coordinator.togglePause()
            }
            .buttonStyle(
                GlassPillButtonStyle(
                    variant: coordinator.isPaused ? .primary : .secondary,
                    compact: true
                )
            )
        }
        .padding(.horizontal, 22)
    }

    private var overviewContent: some View {
        VStack(spacing: 14) {
            GlassSurface(cornerRadius: 16, padding: 18) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("近场距离监测")
                                .font(.system(size: 15, weight: .semibold))
                            Text(
                                coordinator.config.hasTargetDevice
                                    ? "当前绑定：\(coordinator.config.targetDeviceName ?? "未命名设备")"
                                    : "尚未绑定 iPhone，请在下方选择设备"
                            )
                            .font(.caption)
                            .foregroundColor(.secondary)
                        }
                        Spacer()
                        StatusIndicatorBadge(text: coordinator.phaseDescription, tint: phaseTint)
                    }

                    HStack(spacing: 24) {
                        metricColumn(
                            label: "估算距离",
                            value: coordinator.estimatedMeters.map { String(format: "%.2f m", $0) } ?? "--"
                        )
                        metricColumn(
                            label: "滤波信号",
                            value: coordinator.filteredRSSI.map { String(format: "%.1f dBm", $0) } ?? "--"
                        )
                        metricColumn(
                            label: "最近信号",
                            value: coordinator.lastSampleAge.map { String(format: "%.1f 秒前", $0) } ?? "暂无"
                        )
                        metricColumn(
                            label: "蓝牙服务",
                            value: coordinator.bluetoothStateDescription
                        )
                    }

                    Divider().opacity(0.4)

                    ProximityRangeTrack(
                        currentMeters: coordinator.estimatedMeters,
                        unlockMeters: coordinator.config.unlockDistanceMeters,
                        lockMeters: coordinator.config.lockDistanceMeters
                    )
                }
            }

            GlassSurface(cornerRadius: 16, padding: 18) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("附近蓝牙设备")
                                .font(.system(size: 15, weight: .semibold))
                            if let uuid = coordinator.config.targetDeviceUUID, coordinator.config.hasTargetDevice {
                                Text("已绑定 UUID：\(uuid)")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                    .textSelection(.enabled)
                            }
                        }
                        Spacer()
                        if coordinator.config.hasTargetDevice {
                            Button("解绑") {
                                coordinator.unbindDevice()
                            }
                            .buttonStyle(GlassPillButtonStyle(variant: .destructive, compact: true))
                        }
                        Button("刷新扫描") {
                            coordinator.refreshScan()
                        }
                        .buttonStyle(GlassPillButtonStyle(variant: .secondary, compact: true))
                    }

                    Divider().opacity(0.4)

                    if coordinator.discoveredDevices.isEmpty {
                        Text(
                            coordinator.bluetoothState == .poweredOn
                                ? "正在扫描附近有名称的蓝牙设备，请保持 iPhone 蓝牙开启…"
                                : "蓝牙未就绪（\(coordinator.bluetoothStateDescription)），请在“解锁与权限”中检查蓝牙权限。"
                        )
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .padding(.vertical, 10)
                    } else {
                        VStack(spacing: 6) {
                            ForEach(coordinator.discoveredDevices.prefix(8)) { device in
                                deviceRow(device)
                            }
                        }
                    }
                }
            }
        }
    }

    private var tuningContent: some View {
        VStack(spacing: 14) {
            GlassSurface(cornerRadius: 16, padding: 18) {
                VStack(alignment: .leading, spacing: 14) {
                    Text("锁屏与坐姿解锁距离")
                        .font(.system(size: 15, weight: .semibold))

                    sliderRow(
                        title: "远离自动锁屏距离",
                        valueText: String(
                            format: "%.1f 米 (%.0f dBm)",
                            coordinator.config.lockDistanceMeters,
                            coordinator.config.lockRSSIThreshold
                        ),
                        value: Binding(
                            get: { coordinator.config.lockDistanceMeters },
                            set: { newValue in
                                coordinator.updateConfig { cfg in
                                    cfg.lockDistanceMeters = (newValue * 10).rounded() / 10
                                }
                            }
                        ),
                        range: ProximityConfig.lockDistanceRange,
                        step: 0.1
                    )

                    let unlockMax = min(
                        ProximityConfig.unlockDistanceRange.upperBound,
                        coordinator.config.lockDistanceMeters - ProximityConfig.minimumHysteresisMeters
                    )
                    sliderRow(
                        title: "坐回桌前解锁距离",
                        valueText: String(
                            format: "%.1f 米 (%.0f dBm)",
                            coordinator.config.unlockDistanceMeters,
                            coordinator.config.unlockRSSIThreshold
                        ),
                        value: Binding(
                            get: { coordinator.config.unlockDistanceMeters },
                            set: { newValue in
                                coordinator.updateConfig { cfg in
                                    cfg.unlockDistanceMeters = (newValue * 10).rounded() / 10
                                }
                            }
                        ),
                        range: ProximityConfig.unlockDistanceRange.lowerBound ... max(
                            ProximityConfig.unlockDistanceRange.lowerBound,
                            unlockMax
                        ),
                        step: 0.1
                    )

                    Divider().opacity(0.4)

                    Text("防误触计时")
                        .font(.system(size: 14, weight: .semibold))

                    sliderRow(
                        title: "离开确认时长",
                        valueText: String(format: "%.0f 秒", coordinator.config.awayConfirmSeconds),
                        value: Binding(
                            get: { coordinator.config.awayConfirmSeconds },
                            set: { newValue in
                                coordinator.updateConfig { cfg in
                                    cfg.awayConfirmSeconds = newValue.rounded()
                                }
                            }
                        ),
                        range: ProximityConfig.awayConfirmRange,
                        step: 1.0
                    )

                    sliderRow(
                        title: "信号完全丢失超时",
                        valueText: String(format: "%.0f 秒", coordinator.config.signalLostTimeoutSeconds),
                        value: Binding(
                            get: { coordinator.config.signalLostTimeoutSeconds },
                            set: { newValue in
                                coordinator.updateConfig { cfg in
                                    cfg.signalLostTimeoutSeconds = newValue.rounded()
                                }
                            }
                        ),
                        range: ProximityConfig.signalLostTimeoutRange,
                        step: 1.0
                    )

                    sliderRow(
                        title: "坐回桌前停留时长",
                        valueText: String(format: "%.1f 秒", coordinator.config.nearConfirmSeconds),
                        value: Binding(
                            get: { coordinator.config.nearConfirmSeconds },
                            set: { newValue in
                                coordinator.updateConfig { cfg in
                                    cfg.nearConfirmSeconds = (newValue * 2).rounded() / 2
                                }
                            }
                        ),
                        range: ProximityConfig.nearConfirmRange,
                        step: 0.5
                    )

                    sliderRow(
                        title: "键鼠活跃保护时长",
                        valueText: String(format: "%.0f 秒", coordinator.config.userIdleGuardSeconds),
                        value: Binding(
                            get: { coordinator.config.userIdleGuardSeconds },
                            set: { newValue in
                                coordinator.updateConfig { cfg in
                                    cfg.userIdleGuardSeconds = newValue.rounded()
                                }
                            }
                        ),
                        range: ProximityConfig.userIdleGuardRange,
                        step: 1.0
                    )
                }
            }

            GlassSurface(cornerRadius: 16, padding: 18) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("坐姿 1 米基准校准")
                                .font(.system(size: 15, weight: .semibold))
                            Text(
                                String(
                                    format: "当前基准：%.1f dBm（路径损耗指数 %.1f）",
                                    coordinator.config.distanceModel.txPower,
                                    coordinator.config.distanceModel.pathLossExponent
                                )
                            )
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .monospacedDigit()
                        }
                        Spacer()
                        if coordinator.isCalibrating {
                            Button("取消校准") {
                                coordinator.cancelCalibration()
                            }
                            .buttonStyle(GlassPillButtonStyle(variant: .secondary, compact: true))
                        } else {
                            Button("一键校准当前坐姿") {
                                coordinator.startSeatedCalibration()
                            }
                            .buttonStyle(GlassPillButtonStyle(variant: .primary, compact: true))
                            .disabled(!coordinator.config.hasTargetDevice)
                        }
                    }

                    if coordinator.isCalibrating {
                        ProgressView(value: coordinator.calibrationProgress)
                            .progressViewStyle(.linear)
                        Text("正在采样 5 秒，已收集 \(coordinator.calibrationSampleCount) 个有效信号包…")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    } else if let feedback = coordinator.calibrationFeedback {
                        Text(feedback)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }
        }
    }

    private var securityContent: some View {
        VStack(spacing: 14) {
            GlassSurface(cornerRadius: 16, padding: 18) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("系统权限状态")
                            .font(.system(size: 15, weight: .semibold))
                        Spacer()
                        Button("刷新权限") {
                            coordinator.refreshPermissions()
                        }
                        .buttonStyle(GlassPillButtonStyle(variant: .secondary, compact: true))
                        Button("重新打开引导向导") {
                            coordinator.reopenOnboarding()
                        }
                        .buttonStyle(GlassPillButtonStyle(variant: .secondary, compact: true))
                    }

                    Divider().opacity(0.4)

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("蓝牙权限")
                                .font(.system(size: 13, weight: .medium))
                            Text("持续接收 iPhone 低功耗蓝牙信号强度")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        StatusIndicatorBadge(
                            text: coordinator.bluetoothStateDescription,
                            tint: coordinator.bluetoothState == .poweredOn ? .green : .orange
                        )
                        if coordinator.bluetoothState != .poweredOn {
                            Button("蓝牙设置") {
                                coordinator.openBluetoothSettings()
                            }
                            .buttonStyle(GlassPillButtonStyle(variant: .primary, compact: true))
                        }
                    }

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("辅助功能权限")
                                .font(.system(size: 13, weight: .medium))
                            Text("仅在开启坐回桌前自动解锁时需要")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        StatusIndicatorBadge(
                            text: coordinator.accessibilityTrusted ? "已授权" : "未授权",
                            tint: coordinator.accessibilityTrusted ? .green : .orange
                        )
                        Button("辅助功能设置") {
                            coordinator.requestAccessibilityPermission()
                        }
                        .buttonStyle(
                            GlassPillButtonStyle(
                                variant: coordinator.accessibilityTrusted ? .secondary : .primary,
                                compact: true
                            )
                        )
                    }
                }
            }

            GlassSurface(cornerRadius: 16, padding: 18) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("自动解锁与钥匙串")
                        .font(.system(size: 15, weight: .semibold))

                    Toggle(
                        "启用坐回桌前自动解锁",
                        isOn: Binding(
                            get: { coordinator.config.autoUnlockEnabled },
                            set: { enabled in
                                coordinator.updateConfig { cfg in
                                    cfg.autoUnlockEnabled = enabled
                                }
                            }
                        )
                    )

                    Toggle(
                        "看视频或开会时防误锁（检测到阻止息屏断言时抑制锁屏）",
                        isOn: Binding(
                            get: { coordinator.config.preventLockWhenDisplayAsserted },
                            set: { enabled in
                                coordinator.updateConfig { cfg in
                                    cfg.preventLockWhenDisplayAsserted = enabled
                                }
                            }
                        )
                    )

                    Divider().opacity(0.4)

                    HStack {
                        Text("macOS 登录密码（仅存本机系统钥匙串）")
                            .font(.system(size: 13, weight: .medium))
                        Spacer()
                        StatusIndicatorBadge(
                            text: coordinator.hasStoredPassword ? "已安全保存" : "未保存",
                            tint: coordinator.hasStoredPassword ? .green : .orange
                        )
                    }

                    HStack(spacing: 8) {
                        SecureField("输入 macOS 登录密码（不会回显）", text: $passwordDraft)
                            .textFieldStyle(.roundedBorder)

                        Button("保存密码") {
                            if let error = coordinator.savePassword(passwordDraft) {
                                passwordMessage = error
                                passwordMessageIsError = true
                            } else {
                                passwordDraft = ""
                                passwordMessage = "登录密码已安全写入系统钥匙串并验证可读。"
                                passwordMessageIsError = false
                            }
                        }
                        .buttonStyle(GlassPillButtonStyle(variant: .primary, compact: true))
                        .disabled(passwordDraft.isEmpty)

                        Button("清除") {
                            coordinator.deletePassword()
                            passwordDraft = ""
                            passwordMessage = "已从系统钥匙串清除登录密码。"
                            passwordMessageIsError = false
                        }
                        .buttonStyle(GlassPillButtonStyle(variant: .destructive, compact: true))
                        .disabled(!coordinator.hasStoredPassword)
                    }

                    if let passwordMessage {
                        Text(passwordMessage)
                            .font(.caption)
                            .foregroundColor(passwordMessageIsError ? .red : .secondary)
                    }
                }
            }

            GlassSurface(cornerRadius: 16, padding: 14) {
                DisclosureGroup("最近状态日志（\(coordinator.recentEvents.count) 条）", isExpanded: $showActivityLog) {
                    VStack(alignment: .leading, spacing: 6) {
                        if coordinator.recentEvents.isEmpty {
                            Text("暂无状态切换记录")
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .padding(.top, 6)
                        } else {
                            ForEach(coordinator.recentEvents.prefix(12)) { event in
                                HStack(alignment: .top, spacing: 8) {
                                    Text(Self.timeFormatter.string(from: event.timestamp))
                                        .font(.caption)
                                        .monospacedDigit()
                                        .foregroundColor(.secondary)
                                    Text(event.message)
                                        .font(.caption)
                                    Spacer()
                                }
                            }
                        }
                    }
                    .padding(.top, 8)
                }
                .font(.system(size: 13, weight: .medium))
            }
        }
    }

    private func deviceRow(_ device: DiscoveredDevice) -> some View {
        let isBound = device.id.uuidString.caseInsensitiveCompare(
            coordinator.config.targetDeviceUUID ?? ""
        ) == .orderedSame

        return HStack(spacing: 10) {
            Image(systemName: device.isApple ? "iphone" : "dot.radiowaves.left.and.right")
                .font(.system(size: 14))
                .foregroundColor(isBound ? .green : (device.isApple ? .accentColor : .secondary))
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(device.displayName)
                        .font(.system(size: 13, weight: isBound ? .semibold : .medium))
                    if device.isApple {
                        Text("Apple")
                            .font(.caption2)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                            .foregroundColor(.accentColor)
                    }
                }
                Text(device.id.uuidString)
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .monospacedDigit()
            }

            Spacer()

            Text("\(device.lastRSSI) dBm")
                .font(.caption)
                .monospacedDigit()
                .foregroundColor(.secondary)

            Button(isBound ? "已绑定" : "绑定") {
                coordinator.bindDevice(device)
            }
            .buttonStyle(
                GlassPillButtonStyle(
                    variant: isBound ? .secondary : .primary,
                    compact: true
                )
            )
            .disabled(isBound)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isBound ? Color.green.opacity(0.10) : Color.primary.opacity(0.03))
        )
    }

    private var phaseTint: Color {
        switch coordinator.phase {
        case .paused, .unpaired:
            return .secondary
        case .armedNear:
            return .green
        case .locking, .lockedStay, .lockedAway:
            return .orange
        case .unlocking:
            return .accentColor
        case .unlockCooldown:
            return .red
        }
    }

    private func metricColumn(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption)
                .foregroundColor(.secondary)
            Text(value)
                .font(.system(size: 17, weight: .semibold, design: .rounded))
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func sliderRow(
        title: String,
        valueText: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                Spacer()
                Text(valueText)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundColor(.secondary)
            }
            Slider(value: value, in: range, step: step)
        }
    }
}
