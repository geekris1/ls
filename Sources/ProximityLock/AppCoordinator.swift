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
    @Published var checklistDismissed: Bool = false

    private let configStore: ConfigStore
    private let keychainStore: KeychainStore
    private let systemController: SystemController
    private let bleScanner: BLEScanner
    private let activityLogger: ActivityLogger
    private let keychainQueue = DispatchQueue(label: "com.proximitylock.keychain", qos: .userInitiated)

    private var signalFilter = SignalFilter()
    private var stateMachine: ProximityStateMachine
    private var calibrationSession = CalibrationSession()
    private var tickTimer: Timer?
    private var currentTickInterval: TimeInterval = 0
    private var lastAccessibilityCheckUptime: TimeInterval = 0
    private var lastWakeHandleUptime: TimeInterval = -10
    private var lastSuppressedReason: String?
    private var lastLockedDiagUptime: TimeInterval = 0
    private var isStarted = false
    private(set) var isPanelVisible: Bool = false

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

        bleScanner.isDiscoveringDeviceList = isPanelVisible
        bleScanner.start()
        appendEvent("ProximityLock 已启动，正在扫描附近蓝牙设备")

        rescheduleTickTimerIfNeeded()
        tick()
    }

    func stop() {
        tickTimer?.invalidate()
        tickTimer = nil
        currentTickInterval = 0
        bleScanner.stop()
        systemController.cancelPendingUnlock()
        isStarted = false
    }

    func setPanelVisible(_ visible: Bool) {
        guard isPanelVisible != visible else { return }
        isPanelVisible = visible
        bleScanner.isDiscoveringDeviceList = visible
        if visible {
            refreshPermissions()
            tick()
        }
        rescheduleTickTimerIfNeeded()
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
        let isDifferentDevice = config.targetDeviceUUID?.caseInsensitiveCompare(device.id.uuidString) != .orderedSame
        updateConfig { cfg in
            cfg.targetDeviceUUID = device.id.uuidString
            cfg.targetDeviceName = device.displayName
            if isDifferentDevice {
                cfg.distanceModel = DistanceModel()
            }
        }
        signalFilter.reset()
        stateMachine.resetTimers()
        filteredRSSI = nil
        estimatedMeters = nil
        lastSampleAge = nil
        calibrationSession.cancel()
        isCalibrating = false
        calibrationProgress = 0.0
        calibrationSampleCount = 0
        calibrationFeedback = nil
        appendEvent("已绑定设备：\(device.displayName)")
        tick()
        rescheduleTickTimerIfNeeded()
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
        calibrationProgress = 0.0
        calibrationSampleCount = 0
        calibrationFeedback = nil
        appendEvent("已解绑\(oldName)")
        tick()
        rescheduleTickTimerIfNeeded()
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
        if let age = signalFilter.lastSampleAge(at: now),
           age <= 2.5,
           let recentFiltered = signalFilter.filteredRSSI(at: now),
           let seeded = RSSI(rawValue: Int(recentFiltered.rounded())) {
            calibrationSession.record(rssi: seeded)
        }
        isCalibrating = true
        calibrationProgress = 0.0
        calibrationSampleCount = calibrationSession.samples.count
        calibrationFeedback = "请将手机放在桌前或裤兜静置 6 秒…"
        appendEvent("开始解锁基准校准")
        rescheduleTickTimerIfNeeded()
    }

    func cancelCalibration() {
        guard isCalibrating else { return }
        calibrationSession.cancel()
        isCalibrating = false
        calibrationProgress = 0.0
        calibrationSampleCount = 0
        calibrationFeedback = "已取消校准"
        appendEvent("已取消解锁基准校准")
        rescheduleTickTimerIfNeeded()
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
        systemController.openBluetoothSettings(forPrivacy: bluetoothState == .unauthorized)
    }

    func openLogFile() {
        activityLogger.openLogFile()
    }

    var logFilePath: String {
        activityLogger.logFilePath
    }

    func completeOnboarding() {
        configStore.hasCompletedOnboarding = true
        checklistDismissed = true
        showOnboarding = false
        appendEvent("已完成首次配置引导")
    }

    func reopenOnboarding() {
        refreshPermissions()
        refreshScan()
        checklistDismissed = false
        showOnboarding = true
    }

    func refreshPermissions() {
        let trusted = systemController.isAccessibilityTrusted(prompt: false)
        if accessibilityTrusted != trusted {
            accessibilityTrusted = trusted
        }
        let stored = keychainStore.hasPassword()
        if hasStoredPassword != stored {
            hasStoredPassword = stored
        }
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
                if self.bluetoothState != state {
                    self.bluetoothState = state
                }
                if state != .poweredOn {
                    self.signalFilter.reset()
                    self.stateMachine.resetTimers()
                    if self.filteredRSSI != nil { self.filteredRSSI = nil }
                    if self.estimatedMeters != nil { self.estimatedMeters = nil }
                    if self.lastSampleAge != nil { self.lastSampleAge = nil }
                }
                self.appendEvent("蓝牙状态变更为：\(self.bluetoothStateDescription)")
                self.tick()
            }
        }

        bleScanner.onDevicesUpdated = { [weak self] devices in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.discoveredDevices != devices {
                    self.discoveredDevices = devices
                }
            }
        }

        bleScanner.onTargetSample = { [weak self] rssi, _, resolvedName in
            Task { @MainActor [weak self] in
                self?.handleTargetSample(rssi: rssi, resolvedName: resolvedName)
            }
        }

        bleScanner.onScanWatchdogRestart = { [weak self] in
            Task { @MainActor [weak self] in
                self?.appendEvent("蓝牙扫描 45 秒未收到任何外设广播，看门狗已自动重启扫描")
            }
        }

        systemController.onScreenLockStateChanged = { [weak self] locked in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let wasLocked = self.isScreenLocked
                if self.isScreenLocked != locked {
                    self.isScreenLocked = locked
                }
                if wasLocked && !locked {
                    self.handleScreenUnlockedTransition()
                }
                self.appendEvent(locked ? "检测到屏幕已锁定" : "检测到屏幕已解锁")
                self.tick()
            }
        }

        systemController.onSystemDidWake = { [weak self] in
            Task { @MainActor [weak self] in
                self?.handleSystemDidWake()
            }
        }
    }

    private func handleScreenUnlockedTransition() {
        systemController.cancelPendingUnlock()
        signalFilter.reset()
        if filteredRSSI != nil { filteredRSSI = nil }
        if estimatedMeters != nil { estimatedMeters = nil }
        if lastSampleAge != nil { lastSampleAge = nil }
    }

    private func handleSystemDidWake() {
        let now = monotonicNow()
        guard now - lastWakeHandleUptime >= 1.0 else { return }
        lastWakeHandleUptime = now

        signalFilter.reset()
        stateMachine.resetTimers()
        if filteredRSSI != nil { filteredRSSI = nil }
        if estimatedMeters != nil { estimatedMeters = nil }
        if lastSampleAge != nil { lastSampleAge = nil }
        bleScanner.refreshScan()
        appendEvent("检测到系统唤醒，已重置信号缓冲并刷新蓝牙扫描")
        tick()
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
            let count = calibrationSession.samples.count
            if calibrationSampleCount != count {
                calibrationSampleCount = count
            }
        }

        if let resolvedName,
           !resolvedName.isEmpty,
           config.targetDeviceName != resolvedName,
           config.targetDeviceUUID != nil {
            updateConfig { cfg in
                cfg.targetDeviceName = resolvedName
            }
        }

        if stateMachine.phase == .lockedAway && Double(rssi.rawValue) >= config.unlockRSSIThreshold {
            tick()
        }
    }

    private func tick() {
        let now = monotonicNow()

        let permissionInterval: TimeInterval = (isPanelVisible && showOnboarding) ? 0.5 : 2.0
        if now - lastAccessibilityCheckUptime >= permissionInterval {
            lastAccessibilityCheckUptime = now
            let trusted = systemController.isAccessibilityTrusted(prompt: false)
            if accessibilityTrusted != trusted {
                accessibilityTrusted = trusted
            }
        }

        if calibrationSession.isRunning {
            let roundedProgress = (calibrationSession.progress(at: now) * 50).rounded() / 50
            if calibrationProgress != roundedProgress {
                calibrationProgress = roundedProgress
            }
            let sampleCount = calibrationSession.samples.count
            if calibrationSampleCount != sampleCount {
                calibrationSampleCount = sampleCount
            }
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
                    calibrationFeedback = "校准失败：6 秒内仅收到 \(sampleCount) 个信号包，请确认手机在桌前且蓝牙已开启"
                    appendEvent("解锁基准校准失败：样本不足（\(sampleCount) 个）")
                }
                rescheduleTickTimerIfNeeded()
            }
        }

        let locked = systemController.isScreenLocked()
        let wasLocked = isScreenLocked
        if isScreenLocked != locked {
            isScreenLocked = locked
        }
        if wasLocked && !locked {
            handleScreenUnlockedTransition()
        }

        let currentFiltered = signalFilter.filteredRSSI(at: now)
        let currentAge = signalFilter.lastSampleAge(at: now)

        let roundedFiltered = currentFiltered.map { ($0 * 10).rounded() / 10 }
        if filteredRSSI != roundedFiltered {
            filteredRSSI = roundedFiltered
        }

        let nextMeters = currentFiltered.map {
            (config.distanceModel.meters(forRSSIValue: $0).value * 100).rounded() / 100
        }
        if estimatedMeters != nextMeters {
            estimatedMeters = nextMeters
        }

        if isPanelVisible {
            let roundedAge = currentAge.map { ($0 * 2).rounded() / 2 }
            if lastSampleAge != roundedAge {
                lastSampleAge = roundedAge
            }
        }

        let nearBucketWindow = max(signalFilter.windowSeconds, 8.0)
        let recentNearBuckets = signalFilter.distinctBucketCount(
            since: now - nearBucketWindow,
            at: now,
            minimumRSSI: config.unlockRSSIThreshold
        )
        let fastUnlockRSSI = signalFilter.recentNearRSSI(at: now, maxBuckets: 1, lookbackSeconds: nearBucketWindow)
        let idleSeconds = systemController.userIdleSeconds()
        let preventorName: String? = config.preventLockWhenDisplayAsserted
            ? systemController.activeDisplaySleepPreventorDescription()
            : nil
        let displayAsserted = (preventorName != nil)
        let canAttemptUnlock = config.autoUnlockEnabled && hasStoredPassword && accessibilityTrusted

        let previousPhase = stateMachine.phase
        let input = ProximityTickInput(
            now: now,
            filteredRSSI: currentFiltered,
            unlockCheckRSSI: fastUnlockRSSI,
            lastSampleAge: currentAge,
            recentNearBucketCount: recentNearBuckets,
            isScreenLocked: locked,
            userIdleSeconds: idleSeconds,
            hasDisplaySleepPreventor: displayAsserted,
            isPaused: isPaused,
            hasTargetDevice: config.hasTargetDevice,
            canAttemptUnlock: canAttemptUnlock,
            isBluetoothPoweredOn: bluetoothState == .poweredOn,
            isCalibrating: isCalibrating
        )

        let action = stateMachine.step(input: input)
        if action == .none,
           stateMachine.phase == .armedNear,
           let preventorName,
           let awaySince = stateMachine.awaySince,
           (now - awaySince) >= config.awayConfirmSeconds {
            let reason = "远离已确认，因「\(preventorName)」正在播放视频或开会，已抑制本次自动锁屏"
            if lastSuppressedReason != reason {
                lastSuppressedReason = reason
                appendEvent(reason)
            }
        } else if action == .lockScreen || stateMachine.awaySince == nil {
            lastSuppressedReason = nil
        }
        if phase != stateMachine.phase {
            phase = stateMachine.phase
        }

        if phase != previousPhase {
            appendEvent("状态切换：\(Self.describe(phase: previousPhase)) → \(Self.describe(phase: phase))")
            lastLockedDiagUptime = 0
            rescheduleTickTimerIfNeeded()
        }

        if stateMachine.phase == .lockedAway {
            let diagInterval: TimeInterval = (fastUnlockRSSI != nil) ? 4.0 : 60.0
            if (now - lastLockedDiagUptime) >= diagInterval {
                lastLockedDiagUptime = now
                let rssiText = fastUnlockRSSI.map { String(format: "%.1f dBm", $0) } ?? "无信号"
                let ageText = currentAge.map { String(format: "%.1fs", $0) } ?? "--"
                let thresholdText = String(format: "%.1f dBm", config.unlockRSSIThreshold)
                let dwellText = stateMachine.nearSince.map { String(format: "%.1fs", now - $0) } ?? "0.0s"
                appendEvent(
                    "锁屏监测：nearRSSI=\(rssiText)（解锁线 \(thresholdText)）, age=\(ageText), buckets=\(recentNearBuckets), dwell=\(dwellText), canUnlock=\(canAttemptUnlock) (ax=\(accessibilityTrusted), pwd=\(hasStoredPassword))"
                )
            }
        }

        execute(action: action)
    }

    private func desiredTickInterval() -> TimeInterval {
        if isPanelVisible || isCalibrating {
            return 0.5
        }
        switch phase {
        case .locking, .unlocking:
            return 0.5
        default:
            return 1.0
        }
    }

    private func rescheduleTickTimerIfNeeded() {
        guard isStarted else { return }
        let targetInterval = desiredTickInterval()
        guard tickTimer == nil || currentTickInterval != targetInterval else { return }

        tickTimer?.invalidate()
        currentTickInterval = targetInterval
        let timer = Timer.scheduledTimer(withTimeInterval: targetInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tick()
            }
        }
        timer.tolerance = targetInterval * 0.2
        tickTimer = timer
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
            let keychain = keychainStore
            let system = systemController
            keychainQueue.async { [weak self] in
                let result = keychain.loadPasswordResult()
                switch result {
                case .found(let password):
                    guard !password.isEmpty else {
                        Task { @MainActor [weak self] in
                            self?.hasStoredPassword = false
                            self?.appendEvent("无法自动解锁：钥匙串中保存的登录密码为空")
                        }
                        return
                    }
                    guard system.isScreenLocked() else { return }
                    system.wakeAndTypePassword(password)
                    Task { @MainActor [weak self] in
                        self?.appendEvent("回到桌前确认，正在唤醒并自动解锁")
                    }
                case .notFound:
                    Task { @MainActor [weak self] in
                        self?.hasStoredPassword = false
                        self?.appendEvent("无法自动解锁：钥匙串中未保存登录密码")
                    }
                case .accessDenied(let status):
                    Task { @MainActor [weak self] in
                        self?.appendEvent("无法自动解锁：钥匙串访问被拒绝 (OSStatus: \(status))")
                    }
                }
            }
        }
    }

    private func appendEvent(_ message: String) {
        activityLogger.log(message)
    }

    private func monotonicNow() -> TimeInterval {
        ProcessInfo.processInfo.systemUptime
    }
}
