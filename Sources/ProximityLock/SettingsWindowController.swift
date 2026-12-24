import AppKit
import CoreBluetooth
import ProximityCore
import SwiftUI

@MainActor
final class SettingsWindowController: NSWindowController {
    init(coordinator: AppCoordinator) {
        let rootView = SettingsView(coordinator: coordinator)
        let hostingView = NSHostingView(rootView: rootView)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 740),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "ProximityLock 偏好设置"
        window.minSize = NSSize(width: 580, height: 620)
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

private struct SettingsView: View {
    @ObservedObject var coordinator: AppCoordinator

    @State private var passwordDraft: String = ""
    @State private var passwordMessage: String?
    @State private var passwordMessageIsError: Bool = false

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                liveStatusSection
                devicePickerSection
                distanceAndTimingSection
                unlockAndSecuritySection
                recentLogSection
            }
            .padding(20)
        }
        .frame(minWidth: 580, minHeight: 620)
        .onAppear {
            coordinator.refreshPermissions()
        }
    }

    private var liveStatusSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("当前状态")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Text(coordinator.phaseDescription)
                            .font(.headline)
                    }
                    Spacer()
                    Button(coordinator.isPaused ? "恢复监测" : "暂停监测") {
                        coordinator.togglePause()
                    }
                }

                Divider()

                HStack(spacing: 16) {
                    metricTile(
                        title: "估算距离",
                        value: coordinator.estimatedMeters.map { String(format: "%.2f m", $0) } ?? "--"
                    )
                    metricTile(
                        title: "滤波信号 (RSSI)",
                        value: coordinator.filteredRSSI.map { String(format: "%.1f dBm", $0) } ?? "--"
                    )
                    metricTile(
                        title: "最近信号延迟",
                        value: coordinator.lastSampleAge.map { String(format: "%.1f 秒前", $0) } ?? "暂无信号"
                    )
                    metricTile(
                        title: "蓝牙状态",
                        value: coordinator.bluetoothStateDescription
                    )
                }
            }
            .padding(6)
        } label: {
            Label("实时监测状态", systemImage: "waveform.path.ecg")
                .font(.headline)
        }
    }

    private var devicePickerSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    if coordinator.config.hasTargetDevice {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("已绑定：\(coordinator.config.targetDeviceName ?? "未命名设备")")
                                .font(.subheadline)
                                .fontWeight(.semibold)
                            if let uuid = coordinator.config.targetDeviceUUID {
                                Text("UUID：\(uuid)")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                    .textSelection(.enabled)
                            }
                        }
                        Spacer()
                        Button("解绑") {
                            coordinator.unbindDevice()
                        }
                    } else {
                        Text("尚未绑定 iPhone，请从下方扫描列表中选择您的设备。")
                            .foregroundColor(.secondary)
                        Spacer()
                    }

                    Button("刷新扫描") {
                        coordinator.refreshScan()
                    }
                }

                Divider()

                if coordinator.discoveredDevices.isEmpty {
                    Text(
                        coordinator.bluetoothState == .poweredOn
                            ? "正在扫描附近有名称的蓝牙设备，请确保 iPhone 已开启蓝牙…"
                            : "蓝牙未就绪（\(coordinator.bluetoothStateDescription)）"
                    )
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .padding(.vertical, 8)
                } else {
                    VStack(spacing: 6) {
                        ForEach(coordinator.discoveredDevices.prefix(8)) { device in
                            let isBound = device.id.uuidString.caseInsensitiveCompare(
                                coordinator.config.targetDeviceUUID ?? ""
                            ) == .orderedSame

                            HStack {
                                Image(systemName: device.isApple ? "iphone" : "dot.radiowaves.left.and.right")
                                    .foregroundColor(device.isApple ? .accentColor : .secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(device.displayName)
                                            .fontWeight(isBound ? .semibold : .regular)
                                        if device.isApple {
                                            Text("Apple")
                                                .font(.caption2)
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1)
                                                .background(Color.accentColor.opacity(0.15))
                                                .cornerRadius(4)
                                        }
                                    }
                                    Text(device.id.uuidString)
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                                Text("\(device.lastRSSI) dBm")
                                    .font(.caption)
                                    .monospacedDigit()
                                    .foregroundColor(.secondary)
                                Button(isBound ? "已绑定" : "绑定") {
                                    coordinator.bindDevice(device)
                                }
                                .disabled(isBound)
                            }
                            .padding(.vertical, 4)
                            .padding(.horizontal, 8)
                            .background(isBound ? Color.accentColor.opacity(0.08) : Color.clear)
                            .cornerRadius(6)
                        }
                    }
                }
            }
            .padding(6)
        } label: {
            Label("设备绑定", systemImage: "iphone.radiowaves.left.and.right")
                .font(.headline)
        }
    }

    private var distanceAndTimingSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                sliderRow(
                    title: "自动锁屏距离",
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
                    title: "自动解锁距离（仅坐回桌前）",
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

                Divider()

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
                    title: "信号丢失超时",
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
                    title: "回到桌前停留时长",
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

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("坐姿 1 米信号校准")
                                .font(.subheadline)
                                .fontWeight(.medium)
                            Text(String(
                                format: "当前 1 米基准信号：%.1f dBm（路径损耗指数 %.1f）",
                                coordinator.config.distanceModel.txPower,
                                coordinator.config.distanceModel.pathLossExponent
                            ))
                            .font(.caption)
                            .foregroundColor(.secondary)
                        }
                        Spacer()
                        if coordinator.isCalibrating {
                            Button("取消校准") {
                                coordinator.cancelCalibration()
                            }
                        } else {
                            Button("一键坐姿 1 米校准") {
                                coordinator.startSeatedCalibration()
                            }
                            .disabled(!coordinator.config.hasTargetDevice)
                        }
                    }

                    if coordinator.isCalibrating {
                        ProgressView(value: coordinator.calibrationProgress)
                        Text("正在采样 5 秒，已收集 \(coordinator.calibrationSampleCount) 个有效信号包…")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    if let feedback = coordinator.calibrationFeedback {
                        Text(feedback)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }
            .padding(6)
        } label: {
            Label("距离与定时阈值", systemImage: "ruler")
                .font(.headline)
        }
    }

    private var unlockAndSecuritySection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                Toggle(
                    "启用回到桌前自动解锁",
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
                    "看视频 / 开会时防误锁（检测到阻止息屏断言时暂停锁屏）",
                    isOn: Binding(
                        get: { coordinator.config.preventLockWhenDisplayAsserted },
                        set: { enabled in
                            coordinator.updateConfig { cfg in
                                cfg.preventLockWhenDisplayAsserted = enabled
                            }
                        }
                    )
                )

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("macOS 登录密码（仅存系统钥匙串）")
                            .font(.subheadline)
                            .fontWeight(.medium)
                        Spacer()
                        Text(coordinator.hasStoredPassword ? "已安全保存" : "未保存")
                            .font(.caption)
                            .foregroundColor(coordinator.hasStoredPassword ? .green : .orange)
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
                                passwordMessage = "登录密码已安全保存到系统钥匙串。"
                                passwordMessageIsError = false
                            }
                        }
                        .disabled(passwordDraft.isEmpty)

                        Button("清除密码") {
                            coordinator.deletePassword()
                            passwordDraft = ""
                            passwordMessage = "已清除钥匙串中的登录密码。"
                            passwordMessageIsError = false
                        }
                        .disabled(!coordinator.hasStoredPassword)
                    }

                    if let passwordMessage {
                        Text(passwordMessage)
                            .font(.caption)
                            .foregroundColor(passwordMessageIsError ? .red : .secondary)
                    }
                }

                Divider()

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("辅助功能权限（自动输入密码解锁必需）")
                            .font(.subheadline)
                            .fontWeight(.medium)
                        Text(coordinator.accessibilityTrusted ? "已授权，可执行自动解锁" : "未授权，自动解锁暂不可用")
                            .font(.caption)
                            .foregroundColor(coordinator.accessibilityTrusted ? .green : .orange)
                    }
                    Spacer()
                    Button("刷新权限状态") {
                        coordinator.refreshPermissions()
                    }
                    Button("打开辅助功能设置") {
                        coordinator.requestAccessibilityPermission()
                    }
                }
            }
            .padding(6)
        } label: {
            Label("自动解锁与安全", systemImage: "lock.shield")
                .font(.headline)
        }
    }

    private var recentLogSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 6) {
                if coordinator.recentEvents.isEmpty {
                    Text("暂无状态切换记录")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .padding(.vertical, 4)
                } else {
                    ForEach(coordinator.recentEvents.prefix(10)) { event in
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
            .padding(6)
        } label: {
            Label("最近状态日志", systemImage: "list.bullet.rectangle")
                .font(.headline)
        }
    }

    private func metricTile(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundColor(.secondary)
            Text(value)
                .font(.system(.body, design: .rounded))
                .fontWeight(.semibold)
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
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.subheadline)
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
