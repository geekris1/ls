import CoreBluetooth
import Foundation
import ProximityCore

@MainActor
final class AppCoordinator: ObservableObject {
    @Published var config: ProximityConfig
    @Published private(set) var phase: ProximityPhase
    @Published var isPaused: Bool = false {
        didSet {
            if isPaused != oldValue {
                appendEvent(isPaused ? "已暂停自动锁屏与解锁" : "已恢复近场监测")
                tick()
            }
        }
    }
    @Published private(set) var filteredRSSI: Double?
    @Published private(set) var estimatedMeters: Double?
    @Published private(set) var lastSampleAge: TimeInterval?
    @Published private(set) var discoveredDevices: [DiscoveredDevice] = []
    @Published private(set) var bluetoothState: CBManagerState = .unknown
    @Published private(set) var accessibilityTrusted: Bool = false
    @Published private(set) var hasStoredPassword: Bool = false
    @Published private(set) var isScreenLocked: Bool = false
    @Published private(set) var isCalibrating: Bool = false
    @Published private(set) var calibrationProgress: Double = 0.0
    @Published private(set) var calibrationSampleCount: Int = 0
    @Published private(set) var calibrationFeedback: String?
    @Published var showOnboarding: Bool = false

    private let configStore: ConfigStore
    private let keychainStore: KeychainStore
    private let systemController: SystemController
    private let bleScanner: BLEScanner
    private let activityLogger: ActivityLogger

    private var signalFilter = SignalFilter()
    private var stateMachine: ProximityStateMachine
    private var calibrationSession = CalibrationSession()
    private var tickTimer: Timer?
    private var lastAccessibilityCheckUptime: TimeInterval = 0
    private var isStarted = false

    init(
        configStore: ConfigStore = ConfigStore(),
        keychainStore: KeychainStore = KeychainStore(),
        systemController: SystemController = SystemController(),
        bleScanner: BLEScanner = BLEScanner(),
        activityLogger: ActivityLogger = ActivityLogger()
    ) {
        self.configStore = configStore
        self.keychainStore = keychainStore
        self.systemController = systemController
        self.bleScanner = bleScanner
        self.activityLogger = activityLogger

        let loadedConfig = configStore.load()
        self.config = loadedConfig
        let initialPhase: ProximityPhase = loadedConfig.hasTargetDevice ? .armedNear : .unpaired
        self.stateMachine = ProximityStateMachine(config: loadedConfig, initialPhase: initialPhase)
        self.phase = initialPhase

        self.hasStoredPassword = keychainStore.hasPassword()
        self.accessibilityTrusted = systemController.isAccessibilityTrusted(prompt: false)
        self.isScreenLocked = systemController.isScreenLocked()
        self.showOnboarding = !configStore.hasCompletedOnboarding

        syncScannerTarget()
        wireCallbacks()
    }

    func start() {
        guard !isStarted else { return }
        isStarted = true

        bleScanner.start()
        appendEvent("ProximityLock 已启动，正在扫描附近蓝牙设备")

        tickTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tick()
            }
        }
        tick()
    }

    func stop() {
        tickTimer?.invalidate()
        tickTimer = nil
        bleScanner.stop()
        isStarted = false
    }

    func updateConfig(_ mutate: (inout ProximityConfig) -> Void) {
        var next = config
        mutate(&next)
        next.sanitize()
        guard next != config else { return }
        config = next
        stateMachine.config = next
        configStore.save(next)
        syncScannerTarget()
    }

    func bindDevice(_ device: DiscoveredDevice) {
        updateConfig { cfg in
            cfg.targetDeviceUUID = device.id.uuidString
            cfg.targetDeviceName = device.displayName
        }
        signalFilter.reset()
        stateMachine.resetTimers()
        filteredRSSI = nil
        estimatedMeters = nil
        lastSampleAge = nil
        calibrationSession.cancel()
        isCalibrating = false
        calibrationFeedback = nil
        appendEvent("已绑定设备：\(device.displayName)")
        tick()
    }

    func unbindDevice() {
        let oldName = config.targetDeviceName ?? "设备"
        updateConfig { cfg in
            cfg.targetDeviceUUID = nil
            cfg.targetDeviceName = nil
        }
        signalFilter.reset()
        stateMachine.resetTimers()
        filteredRSSI = nil
        estimatedMeters = nil
        lastSampleAge = nil
        calibrationSession.cancel()
        isCalibrating = false
        appendEvent("已解绑\(oldName)")
        tick()
    }

    func refreshScan() {
        bleScanner.refreshScan()
        appendEvent("已刷新蓝牙扫描")
    }

    func togglePause() {
        isPaused.toggle()
    }

    func startSeatedCalibration() {
        guard config.hasTargetDevice else {
            calibrationFeedback = "请先绑定一台 iPhone 设备后再校准"
            return
        }
        let now = monotonicNow()
        calibrationSession.start(at: now)
        isCalibrating = true
        calibrationProgress = 0.0
        calibrationSampleCount = 0
        calibrationFeedback = "请将手机放在桌前或裤兜静置 5 秒…"
        appendEvent("开始解锁基准校准")
    }

    func cancelCalibration() {
        guard isCalibrating else { return }
        calibrationSession.cancel()
        isCalibrating = false
        calibrationProgress = 0.0
        calibrationSampleCount = 0
        calibrationFeedback = "已取消校准"
        appendEvent("已取消解锁基准校准")
    }

    func savePassword(_ password: String) -> String? {
        guard !password.isEmpty else {
            return "密码不能为空"
        }
        do {
            try keychainStore.savePassword(password)
            let verified = keychainStore.loadPassword() == password
            hasStoredPassword = verified
            guard verified else {
                return "密码已写入钥匙串，但无法立即回读，请在系统钥匙串中允许 ProximityLock 访问"
            }
            appendEvent("已将登录密码安全保存到系统钥匙串")
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func deletePassword() {
        keychainStore.deletePassword()
        hasStoredPassword = false
        appendEvent("已从系统钥匙串清除登录密码")
    }

    func requestAccessibilityPermission() {
        accessibilityTrusted = systemController.isAccessibilityTrusted(prompt: true)
        if !accessibilityTrusted {
            systemController.openAccessibilitySettings()
        }
    }

    func openAccessibilitySettings() {
        systemController.openAccessibilitySettings()
    }

    func openBluetoothSettings() {
        systemController.openBluetoothSettings()
    }

    func openLogFile() {
        activityLogger.openLogFile()
    }

    var logFilePath: String {
        activityLogger.logFilePath
    }

    func completeOnboarding() {
        configStore.hasCompletedOnboarding = true
        showOnboarding = false
        appendEvent("已完成首次配置引导")
    }

    func reopenOnboarding() {
        refreshPermissions()
        refreshScan()
        showOnboarding = true
    }

    func refreshPermissions() {
        accessibilityTrusted = systemController.isAccessibilityTrusted(prompt: false)
        hasStoredPassword = keychainStore.hasPassword()
    }

    var bluetoothStateDescription: String {
        switch bluetoothState {
        case .poweredOn: return "已开启"
        case .poweredOff: return "已关闭"
        case .unauthorized: return "未授权蓝牙权限"
        case .unsupported: return "硬件不支持"
        case .resetting: return "正在重置"
        case .unknown: return "初始化中"
        @unknown default: return "未知状态"
        }
    }

    var phaseDescription: String {
        Self.describe(phase: phase)
    }

    static func describe(phase: ProximityPhase) -> String {
        switch phase {
        case .paused:
            return "已暂停"
        case .unpaired:
            return "未绑定设备"
        case .armedNear:
            return "监测中（在桌前）"
        case .locking:
            return "正在锁屏…"
        case .lockedStay:
            return "已手动锁屏（在桌前）"
        case .lockedAway:
            return "已离开并锁屏"
        case .unlocking:
            return "正在自动解锁…"
        case .unlockCooldown:
            return "解锁冷却中（需离开重入或手动解锁）"
        }
    }

    private func wireCallbacks() {
        bleScanner.onStateChange = { [weak self] state in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.bluetoothState = state
                self.appendEvent("蓝牙状态变更为：\(self.bluetoothStateDescription)")
            }
        }

        bleScanner.onDevicesUpdated = { [weak self] devices in
            Task { @MainActor [weak self] in
                self?.discoveredDevices = devices
            }
        }

        bleScanner.onTargetSample = { [weak self] rssi, _, resolvedName in
            Task { @MainActor [weak self] in
                self?.handleTargetSample(rssi: rssi, resolvedName: resolvedName)
            }
        }

        systemController.onScreenLockStateChanged = { [weak self] locked in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isScreenLocked = locked
                self.appendEvent(locked ? "检测到屏幕已锁定" : "检测到屏幕已解锁")
                self.tick()
            }
        }
    }

    private func syncScannerTarget() {
        bleScanner.targetDeviceUUID = config.targetDeviceUUID
        bleScanner.targetDeviceName = config.targetDeviceName
    }

    private func handleTargetSample(rssi: RSSI, resolvedName: String?) {
        let now = monotonicNow()
        signalFilter.record(rssi: rssi, at: now)

        if calibrationSession.isRunning {
            calibrationSession.record(rssi: rssi)
            calibrationSampleCount = calibrationSession.samples.count
        }

        if let resolvedName,
           !resolvedName.isEmpty,
           config.targetDeviceName != resolvedName,
           config.targetDeviceUUID != nil {
            updateConfig { cfg in
                cfg.targetDeviceName = resolvedName
            }
        }
    }

    private func tick() {
        let now = monotonicNow()

        let permissionInterval: TimeInterval = showOnboarding ? 0.5 : 2.0
        if now - lastAccessibilityCheckUptime >= permissionInterval {
            lastAccessibilityCheckUptime = now
            accessibilityTrusted = systemController.isAccessibilityTrusted(prompt: false)
        }

        if calibrationSession.isRunning {
            calibrationProgress = calibrationSession.progress(at: now)
            calibrationSampleCount = calibrationSession.samples.count
            if let result = calibrationSession.finishIfReady(
                at: now,
                pathLossExponent: config.distanceModel.pathLossExponent
            ) {
                isCalibrating = false
                calibrationProgress = 1.0
                switch result {
                case .succeeded(let txPower, let measuredSeatRSSI, let sampleCount):
                    updateConfig { cfg in
                        cfg.distanceModel.txPower = txPower
                    }
                    let txFormatted = String(format: "%.1f dBm", txPower)
                    let seatFormatted = String(format: "%.1f dBm", measuredSeatRSSI)
                    calibrationFeedback = "校准完成（采样 \(sampleCount) 次），已更新桌前解锁基准"
                    appendEvent("解锁基准校准完成：桌前采样 \(seatFormatted)，基准参数 \(txFormatted)（采样 \(sampleCount) 次）")
                case .failedInsufficientSamples(let sampleCount):
                    calibrationFeedback = "校准失败：5 秒内仅收到 \(sampleCount) 个信号包，请确认手机在桌前且蓝牙已开启"
                    appendEvent("解锁基准校准失败：样本不足（\(sampleCount) 个）")
                }
            }
        }

        let currentFiltered = signalFilter.filteredRSSI(at: now)
        let currentAge = signalFilter.lastSampleAge(at: now)
        filteredRSSI = currentFiltered
        lastSampleAge = currentAge
        if let currentFiltered {
            estimatedMeters = config.distanceModel.meters(forRSSIValue: currentFiltered).value
        } else {
            estimatedMeters = nil
        }

        let locked = systemController.isScreenLocked()
        isScreenLocked = locked

        let recentNearBuckets = signalFilter.distinctBucketCount(
            since: now - signalFilter.windowSeconds,
            at: now,
            minimumRSSI: config.unlockRSSIThreshold
        )
        let idleSeconds = systemController.userIdleSeconds()
        let displayAsserted = config.preventLockWhenDisplayAsserted
            ? systemController.hasDisplaySleepPreventor()
            : false
        let canAttemptUnlock = config.autoUnlockEnabled && hasStoredPassword && accessibilityTrusted

        let previousPhase = stateMachine.phase
        let input = ProximityTickInput(
            now: now,
            filteredRSSI: currentFiltered,
            lastSampleAge: currentAge,
            recentNearBucketCount: recentNearBuckets,
            isScreenLocked: locked,
            userIdleSeconds: idleSeconds,
            hasDisplaySleepPreventor: displayAsserted,
            isPaused: isPaused,
            hasTargetDevice: config.hasTargetDevice,
            canAttemptUnlock: canAttemptUnlock
        )

        let action = stateMachine.step(input: input)
        phase = stateMachine.phase

        if phase != previousPhase {
            appendEvent("状态切换：\(Self.describe(phase: previousPhase)) → \(Self.describe(phase: phase))")
        }

        execute(action: action)
    }

    private func execute(action: ProximityAction) {
        switch action {
        case .none:
            break
        case .lockScreen:
            let ok = systemController.lockScreen()
            appendEvent(ok ? "远离确认，已触发自动锁屏" : "尝试自动锁屏失败：无法调用系统锁屏接口")
        case .unlockScreen:
            guard accessibilityTrusted else {
                appendEvent("无法自动解锁：缺少辅助功能权限")
                return
            }
            guard let password = keychainStore.loadPassword(), !password.isEmpty else {
                hasStoredPassword = false
                appendEvent("无法自动解锁：钥匙串中未保存登录密码")
                return
            }
            appendEvent("回到桌前确认，正在唤醒并自动解锁")
            systemController.wakeAndTypePassword(password)
        }
    }

    private func appendEvent(_ message: String) {
        activityLogger.log(message)
    }

    private func monotonicNow() -> TimeInterval {
        ProcessInfo.processInfo.systemUptime
    }
}
