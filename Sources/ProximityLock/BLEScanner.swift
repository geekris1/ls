import CoreBluetooth
import Foundation
import ProximityCore

struct DiscoveredDevice: Identifiable, Equatable {
    let id: UUID
    var name: String
    var lastRSSI: Int
    var isApple: Bool
    var lastSeen: Date

    var hasDisplayName: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var displayName: String {
        hasDisplayName ? name : "未命名设备 (\(id.uuidString.prefix(8)))"
    }
}

final class BLEScanner: NSObject, CBCentralManagerDelegate {
    private static let watchdogIntervalSeconds: TimeInterval = 15.0
    private static let watchdogPacketTimeoutSeconds: TimeInterval = 45.0

    private let bleQueue = DispatchQueue(label: "com.proximitylock.ble", qos: .utility)
    private var centralManager: CBCentralManager?
    private var watchdogTimer: DispatchSourceTimer?
    private var devicesByID: [UUID: DiscoveredDevice] = [:]
    private var lastListPublishTime: TimeInterval = 0
    private var lastAnyPacketUptime: TimeInterval = 0
    private var isScanning = false

    private var _targetDeviceUUID: String?
    private var _targetDeviceName: String?
    private var _isDiscoveringDeviceList = false

    var targetDeviceUUID: String? {
        didSet {
            let nextUUID = targetDeviceUUID
            bleQueue.async { [weak self] in
                guard let self else { return }
                self._targetDeviceUUID = nextUUID
                if self._isDiscoveringDeviceList {
                    self.publishSortedDevices()
                }
            }
        }
    }

    var targetDeviceName: String? {
        didSet {
            let nextName = targetDeviceName
            bleQueue.async { [weak self] in
                guard let self else { return }
                self._targetDeviceName = nextName
            }
        }
    }

    var isDiscoveringDeviceList: Bool = false {
        didSet {
            let discovering = isDiscoveringDeviceList
            bleQueue.async { [weak self] in
                guard let self else { return }
                self._isDiscoveringDeviceList = discovering
                if discovering {
                    self.pruneStaleDevices(now: Date())
                    self.publishSortedDevices()
                }
            }
        }
    }

    var onStateChange: ((CBManagerState) -> Void)?
    var onTargetSample: ((RSSI, Date, String?) -> Void)?
    var onDevicesUpdated: (([DiscoveredDevice]) -> Void)?
    var onScanWatchdogRestart: (() -> Void)?

    private(set) var bluetoothState: CBManagerState = .unknown

    func start() {
        bleQueue.async { [weak self] in
            guard let self else { return }
            self.startWatchdogIfNeeded()
            guard self.centralManager == nil else {
                self.beginScanningIfPoweredOn()
                return
            }
            self.centralManager = CBCentralManager(delegate: self, queue: self.bleQueue)
        }
    }

    func stop() {
        bleQueue.async { [weak self] in
            guard let self else { return }
            self.stopWatchdog()
            if self.isScanning {
                self.centralManager?.stopScan()
                self.isScanning = false
            }
        }
    }

    func refreshScan() {
        bleQueue.async { [weak self] in
            guard let self, let manager = self.centralManager, manager.state == .poweredOn else {
                return
            }
            manager.stopScan()
            self.isScanning = false
            self.beginScanningIfPoweredOn()
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        bluetoothState = central.state
        onStateChange?(central.state)
        if central.state == .poweredOn {
            beginScanningIfPoweredOn()
        } else {
            isScanning = false
            devicesByID.removeAll()
            onDevicesUpdated?([])
        }
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSIValue: NSNumber
    ) {
        lastAnyPacketUptime = ProcessInfo.processInfo.systemUptime

        guard let validRSSI = RSSI(rawValue: RSSIValue.intValue) else {
            return
        }

        if !_isDiscoveringDeviceList {
            guard matchesTargetFastPath(peripheral: peripheral, advertisementData: advertisementData) else {
                return
            }
            let now = Date()
            let resolvedName = extractResolvedName(peripheral: peripheral, advertisementData: advertisementData)
            var device = devicesByID[peripheral.identifier] ?? DiscoveredDevice(
                id: peripheral.identifier,
                name: resolvedName ?? "",
                lastRSSI: validRSSI.rawValue,
                isApple: Self.isAppleManufacturerData(
                    advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data
                ),
                lastSeen: now
            )
            if let resolvedName, !resolvedName.isEmpty {
                device.name = resolvedName
            }
            device.lastRSSI = validRSSI.rawValue
            device.lastSeen = now
            devicesByID[peripheral.identifier] = device
            onTargetSample?(validRSSI, now, device.hasDisplayName ? device.name : resolvedName)
            return
        }

        let now = Date()
        let resolvedName = extractResolvedName(peripheral: peripheral, advertisementData: advertisementData)
        let isApple = Self.isAppleManufacturerData(
            advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data
        )

        var device = devicesByID[peripheral.identifier] ?? DiscoveredDevice(
            id: peripheral.identifier,
            name: resolvedName ?? "",
            lastRSSI: validRSSI.rawValue,
            isApple: isApple,
            lastSeen: now
        )
        if let resolvedName, !resolvedName.isEmpty {
            device.name = resolvedName
        }
        device.lastRSSI = validRSSI.rawValue
        device.isApple = device.isApple || isApple
        device.lastSeen = now
        let isNewNamedDevice = devicesByID[peripheral.identifier] == nil && device.hasDisplayName
        devicesByID[peripheral.identifier] = device

        if matchesTarget(peripheral: peripheral, resolvedName: device.name) {
            let bestName = device.hasDisplayName ? device.name : nil
            onTargetSample?(validRSSI, now, bestName)
        }

        let timestamp = now.timeIntervalSinceReferenceDate
        if isNewNamedDevice || (timestamp - lastListPublishTime) >= 0.5 {
            lastListPublishTime = timestamp
            pruneStaleDevices(now: now)
            publishSortedDevices()
        }
    }

    private func beginScanningIfPoweredOn() {
        guard let manager = centralManager, manager.state == .poweredOn, !isScanning else {
            return
        }
        lastAnyPacketUptime = ProcessInfo.processInfo.systemUptime
        manager.scanForPeripherals(
            withServices: nil,
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
        )
        isScanning = true
    }

    private func startWatchdogIfNeeded() {
        guard watchdogTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: bleQueue)
        timer.schedule(
            deadline: .now() + Self.watchdogIntervalSeconds,
            repeating: Self.watchdogIntervalSeconds,
            leeway: .seconds(2)
        )
        timer.setEventHandler { [weak self] in
            self?.checkScanWatchdog()
        }
        watchdogTimer = timer
        timer.resume()
    }

    private func stopWatchdog() {
        watchdogTimer?.cancel()
        watchdogTimer = nil
    }

    private func checkScanWatchdog() {
        guard bluetoothState == .poweredOn, isScanning, let manager = centralManager else {
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastAnyPacketUptime >= Self.watchdogPacketTimeoutSeconds else {
            return
        }
        manager.stopScan()
        isScanning = false
        beginScanningIfPoweredOn()
        onScanWatchdogRestart?()
    }

    private func extractResolvedName(peripheral: CBPeripheral, advertisementData: [String: Any]) -> String? {
        let peripheralName = peripheral.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let peripheralName, !peripheralName.isEmpty {
            return peripheralName
        }
        let advertisedName = (advertisementData[CBAdvertisementDataLocalNameKey] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let advertisedName, !advertisedName.isEmpty {
            return advertisedName
        }
        return nil
    }

    private func matchesTargetFastPath(peripheral: CBPeripheral, advertisementData: [String: Any]) -> Bool {
        if let uuid = _targetDeviceUUID, !uuid.isEmpty {
            return peripheral.identifier.uuidString.caseInsensitiveCompare(uuid) == .orderedSame
        }
        if let targetName = _targetDeviceName, !targetName.isEmpty {
            guard let resolvedName = extractResolvedName(peripheral: peripheral, advertisementData: advertisementData) else {
                return false
            }
            return resolvedName.caseInsensitiveCompare(targetName) == .orderedSame
        }
        return false
    }

    private func matchesTarget(peripheral: CBPeripheral, resolvedName: String) -> Bool {
        if let uuid = _targetDeviceUUID, !uuid.isEmpty {
            return peripheral.identifier.uuidString.caseInsensitiveCompare(uuid) == .orderedSame
        }
        if let targetName = _targetDeviceName, !targetName.isEmpty, !resolvedName.isEmpty {
            return resolvedName.caseInsensitiveCompare(targetName) == .orderedSame
        }
        return false
    }

    private func pruneStaleDevices(now: Date) {
        let targetUUID = _targetDeviceUUID?.lowercased()
        devicesByID = devicesByID.filter { id, device in
            if let targetUUID, id.uuidString.lowercased() == targetUUID {
                return true
            }
            return now.timeIntervalSince(device.lastSeen) <= 30.0
        }
    }

    private func publishSortedDevices() {
        let targetUUID = _targetDeviceUUID?.lowercased()
        let sorted = devicesByID.values
            .filter { device in
                if let targetUUID, device.id.uuidString.lowercased() == targetUUID {
                    return true
                }
                return device.hasDisplayName
            }
            .sorted { lhs, rhs in
                let lhsTarget = lhs.id.uuidString.lowercased() == targetUUID
                let rhsTarget = rhs.id.uuidString.lowercased() == targetUUID
                if lhsTarget != rhsTarget { return lhsTarget }
                if lhs.isApple != rhs.isApple { return lhs.isApple }
                if lhs.lastRSSI != rhs.lastRSSI { return lhs.lastRSSI > rhs.lastRSSI }
                return lhs.displayName < rhs.displayName
            }
        onDevicesUpdated?(sorted)
    }

    private static func isAppleManufacturerData(_ data: Data?) -> Bool {
        guard let data, data.count >= 2 else {
            return false
        }
        return data[0] == 0x4C && data[1] == 0x00
    }
}
