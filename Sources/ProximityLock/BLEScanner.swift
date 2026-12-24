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
    private var centralManager: CBCentralManager?
    private var devicesByID: [UUID: DiscoveredDevice] = [:]
    private var lastListPublishTime: TimeInterval = 0
    private var isScanning = false

    var targetDeviceUUID: String?
    var targetDeviceName: String?

    var onStateChange: ((CBManagerState) -> Void)?
    var onTargetSample: ((RSSI, Date, String?) -> Void)?
    var onDevicesUpdated: (([DiscoveredDevice]) -> Void)?

    private(set) var bluetoothState: CBManagerState = .unknown

    func start() {
        guard centralManager == nil else {
            beginScanningIfPoweredOn()
            return
        }
        centralManager = CBCentralManager(delegate: self, queue: .main)
    }

    func stop() {
        if isScanning {
            centralManager?.stopScan()
            isScanning = false
        }
    }

    func refreshScan() {
        guard let manager = centralManager, manager.state == .poweredOn else {
            return
        }
        manager.stopScan()
        isScanning = false
        beginScanningIfPoweredOn()
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        bluetoothState = central.state
        onStateChange?(central.state)
        if central.state == .poweredOn {
            beginScanningIfPoweredOn()
        } else {
            isScanning = false
        }
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSIValue: NSNumber
    ) {
        guard let validRSSI = RSSI(rawValue: RSSIValue.intValue) else {
            return
        }

        let now = Date()
        let advertisedName = (advertisementData[CBAdvertisementDataLocalNameKey] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let peripheralName = peripheral.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = [peripheralName, advertisedName]
            .compactMap { $0 }
            .first(where: { !$0.isEmpty })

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
        manager.scanForPeripherals(
            withServices: nil,
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
        )
        isScanning = true
    }

    private func matchesTarget(peripheral: CBPeripheral, resolvedName: String) -> Bool {
        if let uuid = targetDeviceUUID, !uuid.isEmpty {
            return peripheral.identifier.uuidString.caseInsensitiveCompare(uuid) == .orderedSame
        }
        if let targetName = targetDeviceName, !targetName.isEmpty, !resolvedName.isEmpty {
            return resolvedName.caseInsensitiveCompare(targetName) == .orderedSame
        }
        return false
    }

    private func pruneStaleDevices(now: Date) {
        let targetUUID = targetDeviceUUID?.lowercased()
        devicesByID = devicesByID.filter { id, device in
            if let targetUUID, id.uuidString.lowercased() == targetUUID {
                return true
            }
            return now.timeIntervalSince(device.lastSeen) <= 30.0
        }
    }

    private func publishSortedDevices() {
        let targetUUID = targetDeviceUUID?.lowercased()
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
