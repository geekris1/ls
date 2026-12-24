import CoreBluetooth
import ProximityCore
import SwiftUI

struct SetupChecklistSection: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var coordinator: AppCoordinator

    @State private var expandedDevicePicker: Bool = false
    @State private var passwordDraft: String = ""
    @State private var passwordNotice: String?
    @State private var passwordNoticeIsError: Bool = false

    private var bluetoothReady: Bool {
        coordinator.bluetoothState == .poweredOn
    }

    private var deviceReady: Bool {
        coordinator.config.hasTargetDevice
    }

    private var unlockReady: Bool {
        if !coordinator.config.autoUnlockEnabled {
            return true
        }
        return coordinator.accessibilityTrusted && coordinator.hasStoredPassword
    }

    private var completedCount: Int {
        [bluetoothReady, deviceReady, unlockReady].filter { $0 }.count
    }

    var body: some View {
        LiquidSection(padding: 14) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("首次使用准备（\(completedCount)/3）")
                            .font(.system(size: 13, weight: .semibold))
                        Text("按顺序完成以下 3 项即可全自动运行")
                            .font(.system(size: 11.5))
                            .foregroundColor(LiquidPalette.secondaryText(colorScheme))
                    }
                    Spacer()
                    if completedCount == 3 {
                        Button("完成") {
                            withAnimation(.easeOut(duration: 0.2)) {
                                coordinator.completeOnboarding()
                            }
                        }
                        .buttonStyle(LiquidCapsuleButtonStyle(role: .primary, compact: true))
                    } else {
                        Button("稍后") {
                            withAnimation(.easeOut(duration: 0.2)) {
                                coordinator.completeOnboarding()
                            }
                        }
                        .buttonStyle(LiquidCapsuleButtonStyle(role: .subtle, compact: true))
                    }
                }

                Divider().opacity(0.35)

                checklistRow(
                    stepNumber: 1,
                    title: "开启蓝牙权限",
                    subtitle: bluetoothReady ? "蓝牙已就绪" : "需要蓝牙扫描 iPhone 信号",
                    isDone: bluetoothReady
                ) {
                    if !bluetoothReady {
                        if coordinator.bluetoothState == .unauthorized || coordinator.bluetoothState == .poweredOff {
                            Button("打开蓝牙设置") {
                                coordinator.openBluetoothSettings()
                            }
                            .buttonStyle(LiquidCapsuleButtonStyle(role: .primary, compact: true))
                        } else {
                            Button("重试") {
                                coordinator.refreshScan()
                            }
                            .buttonStyle(LiquidCapsuleButtonStyle(role: .subtle, compact: true))
                        }
                    }
                }

                Divider().opacity(0.25)

                VStack(alignment: .leading, spacing: 8) {
                    checklistRow(
                        stepNumber: 2,
                        title: "绑定你的 iPhone",
                        subtitle: deviceReady
                            ? "已绑定 \(coordinator.config.targetDeviceName ?? "iPhone")"
                            : "无需手机装 App，一键选定",
                        isDone: deviceReady
                    ) {
                        Button(expandedDevicePicker ? "收起" : (deviceReady ? "更换" : "选择设备")) {
                            withAnimation(.easeOut(duration: 0.18)) {
                                expandedDevicePicker.toggle()
                            }
                            if expandedDevicePicker {
                                coordinator.refreshScan()
                            }
                        }
                        .buttonStyle(
                            LiquidCapsuleButtonStyle(
                                role: deviceReady ? .subtle : .primary,
                                compact: true
                            )
                        )
                    }

                    if expandedDevicePicker || (bluetoothReady && !deviceReady) {
                        inlineDeviceList
                    }
                }

                Divider().opacity(0.25)

                VStack(alignment: .leading, spacing: 8) {
                    checklistRow(
                        stepNumber: 3,
                        title: "开通自动解锁（可选）",
                        subtitle: unlockSubtitle,
                        isDone: unlockReady
                    ) {
                        if !unlockReady {
                            Button("仅锁屏") {
                                coordinator.updateConfig { cfg in
                                    cfg.autoUnlockEnabled = false
                                }
                            }
                            .buttonStyle(LiquidCapsuleButtonStyle(role: .subtle, compact: true))
                        }
                    }

                    if coordinator.config.autoUnlockEnabled && !unlockReady {
                        VStack(alignment: .leading, spacing: 8) {
                            if !coordinator.accessibilityTrusted {
                                HStack {
                                    Text("允许辅助功能向锁屏界面输入密码")
                                        .font(.system(size: 11.5))
                                        .foregroundColor(LiquidPalette.secondaryText(colorScheme))
                                    Spacer()
                                    Button("授权辅助功能") {
                                        coordinator.requestAccessibilityPermission()
                                    }
                                    .buttonStyle(LiquidCapsuleButtonStyle(role: .primary, compact: true))
                                }
                            }

                            if !coordinator.hasStoredPassword {
                                HStack(spacing: 6) {
                                    SecureField("输入 macOS 登录密码（仅存本机钥匙串）", text: $passwordDraft)
                                        .textFieldStyle(.roundedBorder)
                                        .font(.system(size: 12))
                                        .onSubmit {
                                            submitPassword()
                                        }

                                    Button("保存") {
                                        submitPassword()
                                    }
                                    .buttonStyle(LiquidCapsuleButtonStyle(role: .primary, compact: true))
                                    .disabled(passwordDraft.isEmpty)
                                }
                            }
                        }
                        .padding(.leading, 26)
                    }

                    if let passwordNotice {
                        Text(passwordNotice)
                            .font(.system(size: 11))
                            .foregroundColor(passwordNoticeIsError ? .red : .green)
                            .padding(.leading, 26)
                    }
                }
            }
        }
    }

    private func submitPassword() {
        guard !passwordDraft.isEmpty else { return }
        if let err = coordinator.savePassword(passwordDraft) {
            passwordNotice = err
            passwordNoticeIsError = true
        } else {
            passwordDraft = ""
            passwordNotice = "已加密写入系统钥匙串"
            passwordNoticeIsError = false
        }
    }

    private var unlockSubtitle: String {
        if !coordinator.config.autoUnlockEnabled {
            return "已设为仅离开自动锁屏"
        }
        if coordinator.accessibilityTrusted && coordinator.hasStoredPassword {
            return "辅助功能与钥匙串密码已就绪"
        }
        if !coordinator.accessibilityTrusted && !coordinator.hasStoredPassword {
            return "需开启辅助功能并保存钥匙串密码"
        }
        return coordinator.accessibilityTrusted ? "还差保存登录密码" : "还差授权辅助功能"
    }

    private var inlineDeviceList: some View {
        VStack(alignment: .leading, spacing: 4) {
            if coordinator.discoveredDevices.isEmpty {
                HStack {
                    Text("正在搜索附近设备，请保持 iPhone 蓝牙开启…")
                        .font(.system(size: 11.5))
                        .foregroundColor(LiquidPalette.secondaryText(colorScheme))
                    Spacer()
                    Button("刷新") {
                        coordinator.refreshScan()
                    }
                    .buttonStyle(LiquidCapsuleButtonStyle(role: .subtle, compact: true))
                }
                .padding(.vertical, 4)
            } else {
                ForEach(coordinator.discoveredDevices.prefix(5)) { device in
                    let isBound = device.id.uuidString.caseInsensitiveCompare(
                        coordinator.config.targetDeviceUUID ?? ""
                    ) == .orderedSame
                    Button {
                        coordinator.bindDevice(device)
                        withAnimation(.easeOut(duration: 0.18)) {
                            expandedDevicePicker = false
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: device.isApple ? "iphone" : "dot.radiowaves.left.and.right")
                                .font(.system(size: 12))
                                .foregroundColor(isBound ? .green : .accentColor)
                                .frame(width: 16)
                            Text(device.displayName)
                                .font(.system(size: 12.5, weight: isBound ? .semibold : .regular))
                                .foregroundColor(LiquidPalette.primaryText(colorScheme))
                                .lineLimit(1)
                            Spacer()
                            Text("\(device.lastRSSI) dBm")
                                .font(.system(size: 11))
                                .monospacedDigit()
                                .foregroundColor(LiquidPalette.secondaryText(colorScheme))
                            if isBound {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 12))
                                    .foregroundColor(.green)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(isBound ? Color.green.opacity(0.10) : Color.primary.opacity(0.04))
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.leading, 26)
    }

    private func checklistRow<Accessory: View>(
        stepNumber: Int,
        title: String,
        subtitle: String,
        isDone: Bool,
        @ViewBuilder accessory: () -> Accessory
    ) -> some View {
        HStack(alignment: .center, spacing: 10) {
            ZStack {
                Circle()
                    .fill(isDone ? Color.green.opacity(0.20) : Color.accentColor)
                    .frame(width: 20, height: 20)
                if isDone {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.green)
                } else {
                    Text("\(stepNumber)")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(.white)
                }
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundColor(LiquidPalette.secondaryText(colorScheme))
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            accessory()
        }
    }
}
