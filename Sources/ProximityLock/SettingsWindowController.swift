import AppKit
import CoreBluetooth
import ProximityCore
import SwiftUI

@MainActor
final class SettingsWindowController: NSWindowController {
    private let popover: NSPopover
    private let coordinator: AppCoordinator

    init(coordinator: AppCoordinator) {
        self.coordinator = coordinator

        let popover = NSPopover()
        popover.contentSize = NSSize(width: 376, height: 564)
        popover.behavior = .transient
        popover.animates = true
        popover.contentViewController = NSHostingController(
            rootView: ControlCenterView(coordinator: coordinator, onQuit: {
                coordinator.stop()
                NSApplication.shared.terminate(nil)
            })
        )
        self.popover = popover

        let fallbackWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 376, height: 564),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        fallbackWindow.title = "ProximityLock"
        fallbackWindow.titleVisibility = .hidden
        fallbackWindow.titlebarAppearsTransparent = true
        fallbackWindow.isOpaque = false
        fallbackWindow.backgroundColor = .clear
        fallbackWindow.isMovableByWindowBackground = true
        fallbackWindow.isReleasedWhenClosed = false
        fallbackWindow.center()
        fallbackWindow.contentView = NSHostingView(
            rootView: ControlCenterView(coordinator: coordinator, onQuit: {
                coordinator.stop()
                NSApplication.shared.terminate(nil)
            })
        )

        super.init(window: fallbackWindow)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func togglePopover(relativeTo button: NSStatusBarButton?) {
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        showPopover(relativeTo: button)
    }

    func showPopover(relativeTo button: NSStatusBarButton?) {
        coordinator.refreshPermissions()
        if let button, button.window != nil {
            window?.orderOut(nil)
            NSApplication.shared.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            if let popoverWindow = popover.contentViewController?.view.window {
                popoverWindow.autorecalculatesKeyViewLoop = false
                popoverWindow.makeKey()
                popoverWindow.makeFirstResponder(nil)
                DispatchQueue.main.async {
                    popoverWindow.makeFirstResponder(nil)
                }
            }
        } else {
            showAndActivate()
        }
    }

    func showAndActivate() {
        coordinator.refreshPermissions()
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(nil)
        DispatchQueue.main.async { [weak self] in
            self?.window?.makeFirstResponder(nil)
        }
        NSApplication.shared.activate(ignoringOtherApps: true)
    }
}

struct ControlCenterView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var coordinator: AppCoordinator
    let onQuit: () -> Void

    @State private var showDevicePicker: Bool = false
    @State private var showPasswordEditor: Bool = false
    @State private var showAdvanced: Bool = false

    @State private var passwordDraft: String = ""
    @State private var passwordFeedback: String?
    @State private var passwordFeedbackIsError: Bool = false

    var body: some View {
        LiquidPopoverSurface {
            VStack(spacing: 0) {
                headerRow
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                    .padding(.bottom, 10)
                    .zIndex(20)

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 10) {
                        if shouldShowChecklist {
                            SetupChecklistSection(coordinator: coordinator)
                        }

                        if coordinator.config.hasTargetDevice || !shouldShowChecklist {
                            liveDistanceHero
                        }
                        distanceControlsSection
                        quickSwitchesSection
                        advancedDisclosureSection
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 14)
                }
            }
        }
        .frame(width: 376, height: 564)
        .onAppear {
            coordinator.refreshPermissions()
        }
    }

    private var shouldShowChecklist: Bool {
        coordinator.showOnboarding
            || coordinator.bluetoothState != .poweredOn
            || !coordinator.config.hasTargetDevice
    }

    private var headerRow: some View {
        HStack(spacing: 10) {
            appLogoBadge

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(coordinator.config.targetDeviceName ?? "ProximityLock")
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 7, height: 7)
                }
                Text(coordinator.phaseDescription)
                    .font(.system(size: 11.5))
                    .foregroundColor(LiquidPalette.secondaryText(colorScheme))
                    .lineLimit(1)
            }

            Spacer()

            LiquidCircleIconButton(
                systemName: coordinator.isPaused ? "play.fill" : "pause.fill",
                helpText: coordinator.isPaused ? "恢复监测" : "暂停监测",
                isActive: coordinator.isPaused
            ) {
                coordinator.togglePause()
            }

            LiquidCircleIconButton(
                systemName: "iphone.radiowaves.left.and.right",
                helpText: "切换绑定设备",
                isActive: showDevicePicker
            ) {
                withAnimation(.easeOut(duration: 0.18)) {
                    showDevicePicker.toggle()
                }
                if showDevicePicker {
                    coordinator.refreshScan()
                }
            }

            LiquidCircleIconButton(
                systemName: "power",
                helpText: "退出 ProximityLock"
            ) {
                onQuit()
            }
        }
    }

    private var liveDistanceHero: some View {
        LiquidSection(padding: 14) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    if let meters = coordinator.estimatedMeters {
                        Text(String(format: "%.2f", meters))
                            .font(.system(size: 34, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                        Text("m")
                            .font(.system(size: 15, weight: .medium, design: .rounded))
                            .foregroundColor(LiquidPalette.secondaryText(colorScheme))
                    } else {
                        Text("--")
                            .font(.system(size: 34, weight: .semibold, design: .rounded))
                            .foregroundColor(LiquidPalette.secondaryText(colorScheme))
                        Text("等待信号")
                            .font(.system(size: 12))
                            .foregroundColor(LiquidPalette.secondaryText(colorScheme))
                    }

                    Spacer()

                    VStack(alignment: .trailing, spacing: 2) {
                        Text(coordinator.filteredRSSI.map { String(format: "%.0f dBm", $0) } ?? "-- dBm")
                            .font(.system(size: 12.5, weight: .medium))
                            .monospacedDigit()
                        Text(coordinator.lastSampleAge.map { String(format: "%.1f 秒前更新", $0) } ?? "未收到广播")
                            .font(.system(size: 11))
                            .foregroundColor(LiquidPalette.secondaryText(colorScheme))
                            .monospacedDigit()
                    }
                }

                ProximityDistanceBar(
                    currentMeters: coordinator.estimatedMeters,
                    unlockMeters: coordinator.config.unlockDistanceMeters,
                    lockMeters: coordinator.config.lockDistanceMeters
                )

                if showDevicePicker {
                    Divider().opacity(0.3)
                    compactDevicePicker
                }
            }
        }
    }

    private var compactDevicePicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("选择绑定的 iPhone")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                if coordinator.config.hasTargetDevice {
                    Button("解绑") {
                        coordinator.unbindDevice()
                    }
                    .buttonStyle(LiquidCapsuleButtonStyle(role: .destructive, compact: true))
                }
                Button("刷新") {
                    coordinator.refreshScan()
                }
                .buttonStyle(LiquidCapsuleButtonStyle(role: .subtle, compact: true))
            }

            if coordinator.discoveredDevices.isEmpty {
                Text("暂未发现带名称的蓝牙设备，请确认 iPhone 已开启蓝牙。")
                    .font(.system(size: 11.5))
                    .foregroundColor(LiquidPalette.secondaryText(colorScheme))
                    .padding(.vertical, 4)
            } else {
                ForEach(coordinator.discoveredDevices.prefix(6)) { device in
                    let isBound = device.id.uuidString.caseInsensitiveCompare(
                        coordinator.config.targetDeviceUUID ?? ""
                    ) == .orderedSame
                    Button {
                        coordinator.bindDevice(device)
                        withAnimation(.easeOut(duration: 0.18)) {
                            showDevicePicker = false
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
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(isBound ? Color.green.opacity(0.10) : Color.primary.opacity(0.04))
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var distanceControlsSection: some View {
        LiquidSection(padding: 14) {
            VStack(alignment: .leading, spacing: 12) {
                let unlockMax = min(
                    ProximityConfig.unlockDistanceRange.upperBound,
                    coordinator.config.lockDistanceMeters - ProximityConfig.minimumHysteresisMeters
                )
                compactSliderRow(
                    title: "坐下解锁距离",
                    valueText: String(format: "%.1f m", coordinator.config.unlockDistanceMeters),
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

                compactSliderRow(
                    title: "离开锁屏距离",
                    valueText: String(format: "%.1f m", coordinator.config.lockDistanceMeters),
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

                Divider().opacity(0.3)

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("坐姿 1 米校准")
                                .font(.system(size: 12.5, weight: .medium))
                            Text(String(format: "基准 %.1f dBm · 按日常坐姿点一次即可", coordinator.config.distanceModel.txPower))
                                .font(.system(size: 11))
                                .foregroundColor(LiquidPalette.secondaryText(colorScheme))
                                .monospacedDigit()
                        }
                        Spacer()
                        if coordinator.isCalibrating {
                            Button("取消") {
                                coordinator.cancelCalibration()
                            }
                            .buttonStyle(LiquidCapsuleButtonStyle(role: .subtle, compact: true))
                        } else {
                            Button("校准坐姿") {
                                coordinator.startSeatedCalibration()
                            }
                            .buttonStyle(LiquidCapsuleButtonStyle(role: .primary, compact: true))
                            .disabled(!coordinator.config.hasTargetDevice)
                            .help("保持平时坐电脑前的姿势静置 5 秒，校准 1 米基准信号")
                        }
                    }

                    if coordinator.isCalibrating {
                        ProgressView(value: coordinator.calibrationProgress)
                            .progressViewStyle(.linear)
                        Text("保持坐姿静置 5 秒，已采集 \(coordinator.calibrationSampleCount) 个信号包…")
                            .font(.system(size: 11))
                            .foregroundColor(LiquidPalette.secondaryText(colorScheme))
                    } else if let feedback = coordinator.calibrationFeedback {
                        Text(feedback)
                            .font(.system(size: 11))
                            .foregroundColor(LiquidPalette.secondaryText(colorScheme))
                    }
                }
            }
        }
    }

    private var quickSwitchesSection: some View {
        LiquidSection(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("坐回桌前自动解锁")
                        .font(.system(size: 12.5, weight: .medium))
                    Spacer()
                    Toggle(
                        "",
                        isOn: Binding(
                            get: { coordinator.config.autoUnlockEnabled },
                            set: { enabled in
                                coordinator.updateConfig { cfg in
                                    cfg.autoUnlockEnabled = enabled
                                }
                            }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }

                if coordinator.config.autoUnlockEnabled {
                    HStack(spacing: 8) {
                        statusChip(
                            title: coordinator.accessibilityTrusted ? "辅助功能已授权" : "需辅助功能",
                            ok: coordinator.accessibilityTrusted,
                            helpText: coordinator.accessibilityTrusted
                                ? "已获辅助功能权限，点击可打开系统设置管理"
                                : "点击前往系统设置授予辅助功能权限，以支持自动输入密码解锁"
                        ) {
                            coordinator.requestAccessibilityPermission()
                        }

                        statusChip(
                            title: coordinator.hasStoredPassword ? "已存钥匙串密码" : "未存密码",
                            ok: coordinator.hasStoredPassword,
                            helpText: "点击展开或修改保存在本机系统钥匙串中的登录密码"
                        ) {
                            withAnimation(.easeOut(duration: 0.18)) {
                                showPasswordEditor.toggle()
                            }
                        }
                        Spacer()
                    }

                    if showPasswordEditor || !coordinator.hasStoredPassword {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                SecureField("输入 macOS 登录密码（仅存钥匙串）", text: $passwordDraft)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 12))

                                Button("保存") {
                                    if let err = coordinator.savePassword(passwordDraft) {
                                        passwordFeedback = err
                                        passwordFeedbackIsError = true
                                    } else {
                                        passwordDraft = ""
                                        passwordFeedback = "已写入钥匙串并校验可读"
                                        passwordFeedbackIsError = false
                                        showPasswordEditor = false
                                    }
                                }
                                .buttonStyle(LiquidCapsuleButtonStyle(role: .primary, compact: true))
                                .disabled(passwordDraft.isEmpty)

                                if coordinator.hasStoredPassword {
                                    Button("清除") {
                                        coordinator.deletePassword()
                                        passwordDraft = ""
                                        passwordFeedback = "已清除钥匙串密码"
                                        passwordFeedbackIsError = false
                                    }
                                    .buttonStyle(LiquidCapsuleButtonStyle(role: .destructive, compact: true))
                                }
                            }

                            if let passwordFeedback {
                                Text(passwordFeedback)
                                    .font(.system(size: 11))
                                    .foregroundColor(passwordFeedbackIsError ? .red : .secondary)
                            }
                        }
                    }
                }

                Divider().opacity(0.3)

                HStack {
                    Text("看视频 / 开会时防误锁")
                        .font(.system(size: 12.5, weight: .medium))
                    Spacer()
                    Toggle(
                        "",
                        isOn: Binding(
                            get: { coordinator.config.preventLockWhenDisplayAsserted },
                            set: { enabled in
                                coordinator.updateConfig { cfg in
                                    cfg.preventLockWhenDisplayAsserted = enabled
                                }
                            }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }
            }
        }
    }

    private var advancedDisclosureSection: some View {
        LiquidSection(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    withAnimation(.easeOut(duration: 0.18)) {
                        showAdvanced.toggle()
                    }
                } label: {
                    HStack {
                        Text("高级参数")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundColor(LiquidPalette.primaryText(colorScheme))
                        Spacer()
                        Image(systemName: showAdvanced ? "chevron.up" : "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(LiquidPalette.secondaryText(colorScheme))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("展开或收起离开确认时长、丢包超时等高级参数与日志文件入口")

                if showAdvanced {
                    Divider().opacity(0.3)

                    compactSliderRow(
                        title: "离开确认时长",
                        valueText: String(format: "%.0f 秒", coordinator.config.awayConfirmSeconds),
                        value: Binding(
                            get: { coordinator.config.awayConfirmSeconds },
                            set: { v in coordinator.updateConfig { $0.awayConfirmSeconds = v.rounded() } }
                        ),
                        range: ProximityConfig.awayConfirmRange,
                        step: 1.0
                    )

                    compactSliderRow(
                        title: "断连丢包超时",
                        valueText: String(format: "%.0f 秒", coordinator.config.signalLostTimeoutSeconds),
                        value: Binding(
                            get: { coordinator.config.signalLostTimeoutSeconds },
                            set: { v in coordinator.updateConfig { $0.signalLostTimeoutSeconds = v.rounded() } }
                        ),
                        range: ProximityConfig.signalLostTimeoutRange,
                        step: 1.0
                    )

                    compactSliderRow(
                        title: "坐稳驻留时长",
                        valueText: String(format: "%.1f 秒", coordinator.config.nearConfirmSeconds),
                        value: Binding(
                            get: { coordinator.config.nearConfirmSeconds },
                            set: { v in coordinator.updateConfig { $0.nearConfirmSeconds = (v * 2).rounded() / 2 } }
                        ),
                        range: ProximityConfig.nearConfirmRange,
                        step: 0.5
                    )

                    compactSliderRow(
                        title: "键鼠活跃保护",
                        valueText: String(format: "%.0f 秒", coordinator.config.userIdleGuardSeconds),
                        value: Binding(
                            get: { coordinator.config.userIdleGuardSeconds },
                            set: { v in coordinator.updateConfig { $0.userIdleGuardSeconds = v.rounded() } }
                        ),
                        range: ProximityConfig.userIdleGuardRange,
                        step: 1.0
                    )

                    Divider().opacity(0.3)

                    HStack(spacing: 8) {
                        Button("重新打开权限向导") {
                            withAnimation(.easeOut(duration: 0.2)) {
                                coordinator.reopenOnboarding()
                            }
                        }
                        .buttonStyle(LiquidCapsuleButtonStyle(role: .subtle, compact: true))
                        .help("重新在顶部显示 3 步蓝牙与解锁权限配置清单")

                        Spacer()

                        Button("打开日志文件") {
                            coordinator.openLogFile()
                        }
                        .buttonStyle(LiquidCapsuleButtonStyle(role: .subtle, compact: true))
                        .help("用默认应用打开日志文件：\(coordinator.logFilePath)")
                    }
                }
            }
        }
    }

    private var appLogoBadge: some View {
        Group {
            if let iconImage = Self.loadBundleAppIcon() {
                Image(nsImage: iconImage)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 30, height: 30)
            }
        }
    }

    private static func loadBundleAppIcon() -> NSImage? {
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let image = NSImage(contentsOf: url) {
            return image
        }
        return NSApplication.shared.applicationIconImage
    }

    private var statusDotColor: Color {
        if coordinator.isPaused || !coordinator.config.hasTargetDevice {
            return .secondary
        }
        switch coordinator.phase {
        case .armedNear:
            return .green
        case .unlocking:
            return .accentColor
        case .unlockCooldown:
            return .red
        default:
            return .orange
        }
    }

    private func compactSliderRow(
        title: String,
        valueText: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double
    ) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                Spacer()
                Text(valueText)
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .foregroundColor(LiquidPalette.secondaryText(colorScheme))
            }
            LiquidSlider(value: value, in: range, step: step)
        }
    }

    private func statusChip(title: String, ok: Bool, helpText: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .font(.system(size: 10.5))
                    .foregroundColor(ok ? .green : .orange)
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.primary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                Capsule(style: .continuous)
                    .fill(ok ? Color.green.opacity(0.10) : Color.orange.opacity(0.12))
            )
        }
        .buttonStyle(.plain)
        .help(helpText)
    }
}
