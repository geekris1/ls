import CoreBluetooth
import ProximityCore
import SwiftUI

struct OnboardingView: View {
    private enum Step: Int, CaseIterable, Identifiable {
        case bluetooth = 0
        case bindDevice = 1
        case unlockPermissions = 2
        case calibrate = 3

        var id: Int { rawValue }

        var title: String {
            switch self {
            case .bluetooth: return "蓝牙权限"
            case .bindDevice: return "绑定手机"
            case .unlockPermissions: return "自动解锁"
            case .calibrate: return "坐姿校准"
            }
        }

        var icon: String {
            switch self {
            case .bluetooth: return "dot.radiowaves.left.and.right"
            case .bindDevice: return "iphone"
            case .unlockPermissions: return "lock.open.desktopcomputer"
            case .calibrate: return "ruler"
            }
        }
    }

    @ObservedObject var coordinator: AppCoordinator
    @State private var currentStep: Step = .bluetooth
    @State private var passwordDraft: String = ""
    @State private var passwordFeedback: String?
    @State private var passwordFeedbackIsError: Bool = false

    var body: some View {
        VStack(spacing: 18) {
            headerBar
            stepRail

            GlassSurface(cornerRadius: 18, padding: 22) {
                VStack(alignment: .leading, spacing: 16) {
                    switch currentStep {
                    case .bluetooth:
                        bluetoothStepContent
                    case .bindDevice:
                        bindDeviceStepContent
                    case .unlockPermissions:
                        unlockPermissionsStepContent
                    case .calibrate:
                        calibrationStepContent
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            footerNavigation
        }
        .padding(.top, 38)
        .padding(.horizontal, 24)
        .padding(.bottom, 20)
        .onAppear {
            coordinator.refreshPermissions()
            coordinator.refreshScan()
            selectFirstIncompleteStep()
        }
    }

    private var headerBar: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                Text("欢迎使用 ProximityLock")
                    .font(.system(size: 20, weight: .semibold))
                Text("按步骤开通蓝牙与解锁权限，完成后离开工位自动锁屏、坐回桌前自动解锁。")
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
            }
            Spacer()
            Button("跳过向导") {
                coordinator.completeOnboarding()
            }
            .buttonStyle(GlassPillButtonStyle(variant: .secondary, compact: true))
        }
    }

    private var stepRail: some View {
        HStack(spacing: 8) {
            ForEach(Step.allCases) { step in
                let isCurrent = step == currentStep
                let isDone = isStepCompleted(step)
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                        currentStep = step
                    }
                } label: {
                    HStack(spacing: 7) {
                        ZStack {
                            Circle()
                                .fill(
                                    isDone
                                        ? Color.green.opacity(0.22)
                                        : (isCurrent ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.08))
                                )
                                .frame(width: 22, height: 22)
                            if isDone {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundColor(.green)
                            } else {
                                Image(systemName: step.icon)
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundColor(isCurrent ? .accentColor : .secondary)
                            }
                        }

                        Text(step.title)
                            .font(.system(size: 12, weight: isCurrent ? .semibold : .medium))
                            .foregroundColor(isCurrent ? .primary : .secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .padding(.horizontal, 10)
                    .background(
                        Capsule(style: .continuous)
                            .fill(.ultraThinMaterial)
                            .opacity(isCurrent ? 1.0 : 0.55)
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(
                                isCurrent
                                    ? Color.accentColor.opacity(0.55)
                                    : Color.white.opacity(0.22),
                                lineWidth: isCurrent ? 1.2 : 0.8
                            )
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var bluetoothStepContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                stepIconBadge(
                    systemName: "dot.radiowaves.left.and.right",
                    tint: coordinator.bluetoothState == .poweredOn ? .green : .accentColor
                )
                VStack(alignment: .leading, spacing: 3) {
                    Text("第一步：确认蓝牙权限已开启")
                        .font(.system(size: 16, weight: .semibold))
                    Text("应用仅通过低功耗蓝牙广播读取信号强度，无需在 iPhone 上安装任何 App。")
                        .font(.system(size: 13))
                        .foregroundColor(.secondary)
                }
            }

            Divider().opacity(0.45)

            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("当前蓝牙状态")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    StatusIndicatorBadge(
                        text: coordinator.bluetoothStateDescription,
                        tint: bluetoothStatusTint
                    )
                }
                Spacer()
                HStack(spacing: 8) {
                    if coordinator.bluetoothState == .unauthorized {
                        Button("前往蓝牙权限设置") {
                            coordinator.openBluetoothSettings()
                        }
                        .buttonStyle(GlassPillButtonStyle(variant: .primary))
                    }
                    Button("重新检测") {
                        coordinator.refreshScan()
                    }
                    .buttonStyle(GlassPillButtonStyle(variant: .secondary))
                }
            }

            Text(bluetoothGuidanceText)
                .font(.system(size: 12.5))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
    }

    private var bindDeviceStepContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                stepIconBadge(
                    systemName: "iphone.radiowaves.left.and.right",
                    tint: coordinator.config.hasTargetDevice ? .green : .accentColor
                )
                VStack(alignment: .leading, spacing: 3) {
                    Text("第二步：选择并绑定你的 iPhone")
                        .font(.system(size: 16, weight: .semibold))
                    Text("确保 iPhone 已开启蓝牙且放在桌旁，点击下方列表中的设备即可绑定。")
                        .font(.system(size: 13))
                        .foregroundColor(.secondary)
                }
                Spacer()
                Button("刷新扫描") {
                    coordinator.refreshScan()
                }
                .buttonStyle(GlassPillButtonStyle(variant: .secondary, compact: true))
            }

            Divider().opacity(0.45)

            if coordinator.discoveredDevices.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(
                        coordinator.bluetoothState == .poweredOn
                            ? "正在扫描附近蓝牙设备…"
                            : "蓝牙尚未就绪，请先返回第一步开启蓝牙权限。"
                    )
                    .font(.system(size: 13, weight: .medium))
                    Text("将 iPhone 亮屏一下或保持在 Mac 附近，数秒内就会出现在列表中。")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .padding(.vertical, 20)
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(coordinator.discoveredDevices.prefix(7)) { device in
                            let isBound = isDeviceBound(device)
                            HStack(spacing: 10) {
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
                                    .fill(isBound ? Color.green.opacity(0.10) : Color.primary.opacity(0.035))
                            )
                        }
                    }
                }
            }
        }
    }

    private var unlockPermissionsStepContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                stepIconBadge(
                    systemName: "lock.open.desktopcomputer",
                    tint: (coordinator.accessibilityTrusted && coordinator.hasStoredPassword) ? .green : .accentColor
                )
                VStack(alignment: .leading, spacing: 3) {
                    Text("第三步：开通自动解锁权限（可选）")
                        .font(.system(size: 16, weight: .semibold))
                    Text("若只需离开自动锁屏，可直接跳过本步；启用坐回桌前自动解锁需完成下面两项。")
                        .font(.system(size: 13))
                        .foregroundColor(.secondary)
                }
            }

            Divider().opacity(0.45)

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("1. 辅助功能权限")
                        .font(.system(size: 13, weight: .semibold))
                    Text("用于在回到桌前时向系统锁屏密码框输入密码。")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                StatusIndicatorBadge(
                    text: coordinator.accessibilityTrusted ? "已授权" : "待授权",
                    tint: coordinator.accessibilityTrusted ? .green : .orange
                )
                if !coordinator.accessibilityTrusted {
                    Button("授权辅助功能") {
                        coordinator.requestAccessibilityPermission()
                    }
                    .buttonStyle(GlassPillButtonStyle(variant: .primary, compact: true))
                }
            }

            Divider().opacity(0.35)

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("2. macOS 登录密码（仅存本机钥匙串）")
                            .font(.system(size: 13, weight: .semibold))
                        Text("密码仅加密写入本机系统钥匙串，不落明文文件、不上传网络。")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    StatusIndicatorBadge(
                        text: coordinator.hasStoredPassword ? "已保存" : "未保存",
                        tint: coordinator.hasStoredPassword ? .green : .orange
                    )
                }

                HStack(spacing: 8) {
                    SecureField("输入 macOS 登录密码（不回显）", text: $passwordDraft)
                        .textFieldStyle(.roundedBorder)

                    Button("保存到钥匙串") {
                        if let error = coordinator.savePassword(passwordDraft) {
                            passwordFeedback = error
                            passwordFeedbackIsError = true
                        } else {
                            passwordDraft = ""
                            passwordFeedback = "已安全写入钥匙串并完成回读校验。"
                            passwordFeedbackIsError = false
                        }
                    }
                    .buttonStyle(GlassPillButtonStyle(variant: .primary, compact: true))
                    .disabled(passwordDraft.isEmpty)
                }

                if let passwordFeedback {
                    Text(passwordFeedback)
                        .font(.caption)
                        .foregroundColor(passwordFeedbackIsError ? .red : .green)
                }
            }

            Spacer(minLength: 0)
        }
    }

    private var calibrationStepContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                stepIconBadge(systemName: "ruler", tint: .accentColor)
                VStack(alignment: .leading, spacing: 3) {
                    Text("第四步：校准你的日常坐姿（1 米基准）")
                        .font(.system(size: 16, weight: .semibold))
                    Text("不同桌板材质与手机放裤兜/桌面的衰减不同。校准后可精准做到“坐下才解锁”。")
                        .font(.system(size: 13))
                        .foregroundColor(.secondary)
                }
            }

            Divider().opacity(0.45)

            HStack(spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("当前 1 米基准")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text(String(format: "%.1f dBm", coordinator.config.distanceModel.txPower))
                        .font(.system(size: 18, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("实时滤波信号")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text(coordinator.filteredRSSI.map { String(format: "%.1f dBm", $0) } ?? "--")
                        .font(.system(size: 18, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("当前估算距离")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text(coordinator.estimatedMeters.map { String(format: "%.2f m", $0) } ?? "--")
                        .font(.system(size: 18, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                }

                Spacer()

                if coordinator.isCalibrating {
                    Button("取消校准") {
                        coordinator.cancelCalibration()
                    }
                    .buttonStyle(GlassPillButtonStyle(variant: .secondary))
                } else {
                    Button("开始 5 秒坐姿校准") {
                        coordinator.startSeatedCalibration()
                    }
                    .buttonStyle(GlassPillButtonStyle(variant: .primary))
                    .disabled(!coordinator.config.hasTargetDevice)
                }
            }

            if coordinator.isCalibrating {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: coordinator.calibrationProgress)
                        .progressViewStyle(.linear)
                    Text("请保持平时坐电脑前的姿势静置，已采集 \(coordinator.calibrationSampleCount) 个有效信号包…")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            } else if let feedback = coordinator.calibrationFeedback {
                Text(feedback)
                    .font(.caption)
                    .foregroundColor(.secondary)
            } else {
                Text("把 iPhone 放在你平时坐桌前最常放的位置（裤兜或桌面），点击右侧按钮静候 5 秒即可。")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Spacer(minLength: 0)
        }
    }

    private var footerNavigation: some View {
        HStack {
            if currentStep != .bluetooth {
                Button("上一步") {
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                        currentStep = Step(rawValue: currentStep.rawValue - 1) ?? .bluetooth
                    }
                }
                .buttonStyle(GlassPillButtonStyle(variant: .secondary))
            }

            Spacer()

            if currentStep == .unlockPermissions {
                Button("仅用自动锁屏，跳过此步") {
                    coordinator.updateConfig { cfg in
                        cfg.autoUnlockEnabled = false
                    }
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                        currentStep = .calibrate
                    }
                }
                .buttonStyle(GlassPillButtonStyle(variant: .secondary))
            }

            if currentStep == .calibrate {
                Button("完成并进入控制台") {
                    coordinator.completeOnboarding()
                }
                .buttonStyle(GlassPillButtonStyle(variant: .primary))
            } else {
                Button("下一步") {
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                        currentStep = Step(rawValue: currentStep.rawValue + 1) ?? .calibrate
                    }
                }
                .buttonStyle(GlassPillButtonStyle(variant: .primary))
                .disabled(!canAdvanceFromCurrentStep)
            }
        }
    }

    private var canAdvanceFromCurrentStep: Bool {
        switch currentStep {
        case .bluetooth:
            return coordinator.bluetoothState == .poweredOn
        case .bindDevice:
            return coordinator.config.hasTargetDevice
        case .unlockPermissions, .calibrate:
            return true
        }
    }

    private func isStepCompleted(_ step: Step) -> Bool {
        switch step {
        case .bluetooth:
            return coordinator.bluetoothState == .poweredOn
        case .bindDevice:
            return coordinator.config.hasTargetDevice
        case .unlockPermissions:
            if !coordinator.config.autoUnlockEnabled {
                return true
            }
            return coordinator.accessibilityTrusted && coordinator.hasStoredPassword
        case .calibrate:
            return coordinator.calibrationFeedback?.contains("校准完成") == true
        }
    }

    private func selectFirstIncompleteStep() {
        if coordinator.bluetoothState != .poweredOn {
            currentStep = .bluetooth
        } else if !coordinator.config.hasTargetDevice {
            currentStep = .bindDevice
        } else if coordinator.config.autoUnlockEnabled && (!coordinator.accessibilityTrusted || !coordinator.hasStoredPassword) {
            currentStep = .unlockPermissions
        } else {
            currentStep = .calibrate
        }
    }

    private var bluetoothStatusTint: Color {
        switch coordinator.bluetoothState {
        case .poweredOn: return .green
        case .unauthorized, .poweredOff: return .orange
        default: return .secondary
        }
    }

    private var bluetoothGuidanceText: String {
        switch coordinator.bluetoothState {
        case .poweredOn:
            return "蓝牙已就绪，可以直接点击右下角“下一步”绑定你的 iPhone。"
        case .unauthorized:
            return "当前未授予蓝牙权限。请点击“前往蓝牙权限设置”，在列表中开启 ProximityLock，然后返回点击“重新检测”。"
        case .poweredOff:
            return "请先在系统控制中心或系统设置中开启 Mac 蓝牙开关。"
        default:
            return "正在等待系统蓝牙服务响应…"
        }
    }

    private func isDeviceBound(_ device: DiscoveredDevice) -> Bool {
        guard let uuid = coordinator.config.targetDeviceUUID else { return false }
        return device.id.uuidString.caseInsensitiveCompare(uuid) == .orderedSame
    }

    private func stepIconBadge(systemName: String, tint: Color) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(tint.opacity(0.16))
                .frame(width: 40, height: 40)
            Image(systemName: systemName)
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(tint)
        }
    }
}
