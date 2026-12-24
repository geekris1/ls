import Foundation

public struct RSSI: Equatable, Hashable, Comparable, Codable, Sendable {
    public static let validRange: ClosedRange<Int> = -120 ... -1

    public let rawValue: Int

    public init?(rawValue: Int) {
        guard Self.validRange.contains(rawValue) else {
            return nil
        }
        self.rawValue = rawValue
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(Int.self)
        guard let valid = RSSI(rawValue: raw) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "RSSI \(raw) outside valid BLE range \(Self.validRange)"
            )
        }
        self = valid
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public static func < (lhs: RSSI, rhs: RSSI) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

public struct Meters: Equatable, Hashable, Comparable, Codable, Sendable {
    public let value: Double

    public init?(value: Double) {
        guard value.isFinite && value > 0 else {
            return nil
        }
        self.value = value
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(Double.self)
        guard let valid = Meters(value: raw) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Meters must be finite and > 0, got \(raw)"
            )
        }
        self = valid
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(value)
    }

    public static func < (lhs: Meters, rhs: Meters) -> Bool {
        lhs.value < rhs.value
    }
}

public struct DistanceModel: Equatable, Codable, Sendable {
    public static let txPowerRange: ClosedRange<Double> = -95.0 ... -20.0
    public static let pathLossRange: ClosedRange<Double> = 1.5 ... 5.0

    public var txPower: Double
    public var pathLossExponent: Double

    public init(txPower: Double = -59.0, pathLossExponent: Double = 2.8) {
        self.txPower = Self.clamp(txPower, to: Self.txPowerRange)
        self.pathLossExponent = Self.clamp(pathLossExponent, to: Self.pathLossRange)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let txPower = try container.decodeIfPresent(Double.self, forKey: .txPower) ?? -59.0
        let pathLoss = try container.decodeIfPresent(Double.self, forKey: .pathLossExponent) ?? 2.8
        self.init(txPower: txPower, pathLossExponent: pathLoss)
    }

    public mutating func sanitize() {
        txPower = Self.clamp(txPower, to: Self.txPowerRange)
        pathLossExponent = Self.clamp(pathLossExponent, to: Self.pathLossRange)
    }

    public func meters(for rssi: RSSI) -> Meters {
        meters(forRSSIValue: Double(rssi.rawValue))
    }

    public func meters(forRSSIValue rssi: Double) -> Meters {
        let n = Self.clamp(pathLossExponent, to: Self.pathLossRange)
        let exponent = (txPower - rssi) / (10.0 * n)
        let distance = pow(10.0, exponent)
        let clamped = max(0.05, min(distance.isFinite ? distance : 100.0, 100.0))
        return Meters(value: clamped)!
    }

    public func rssiThreshold(for meters: Meters) -> Double {
        let n = Self.clamp(pathLossExponent, to: Self.pathLossRange)
        return txPower - 10.0 * n * log10(meters.value)
    }

    public static func calibrated(
        fromSeatedSamples samples: [Double],
        pathLossExponent: Double = 2.8,
        anchorMeters: Double = 0.5
    ) -> (model: DistanceModel, measuredSeatRSSI: Double)? {
        guard !samples.isEmpty else { return nil }
        let sorted = samples.sorted()
        let conservativeIndex = min(sorted.count - 1, max(0, Int(floor(Double(sorted.count - 1) * 0.35))))
        let measuredSeatRSSI = sorted[conservativeIndex]
        let clampedPathLoss = clamp(pathLossExponent, to: pathLossRange)
        let anchorOffset = 10.0 * clampedPathLoss * log10(max(0.1, anchorMeters))
        let model = DistanceModel(
            txPower: measuredSeatRSSI + anchorOffset,
            pathLossExponent: clampedPathLoss
        )
        return (model, measuredSeatRSSI)
    }

    private static func clamp(_ value: Double, to range: ClosedRange<Double>) -> Double {
        guard value.isFinite else { return range.lowerBound }
        return min(max(value, range.lowerBound), range.upperBound)
    }
}

public struct ProximityConfig: Codable, Equatable, Sendable {
    public static let lockDistanceRange: ClosedRange<Double> = 1.5 ... 10.0
    public static let unlockDistanceRange: ClosedRange<Double> = 0.3 ... 3.0
    public static let minimumHysteresisMeters: Double = 0.5
    public static let awayConfirmRange: ClosedRange<TimeInterval> = 2.0 ... 30.0
    public static let signalLostTimeoutRange: ClosedRange<TimeInterval> = 8.0 ... 60.0
    public static let nearConfirmRange: ClosedRange<TimeInterval> = 0.5 ... 10.0
    public static let userIdleGuardRange: ClosedRange<TimeInterval> = 0.0 ... 30.0

    public var targetDeviceUUID: String?
    public var targetDeviceName: String?
    public var lockDistanceMeters: Double
    public var unlockDistanceMeters: Double
    public var awayConfirmSeconds: TimeInterval
    public var signalLostTimeoutSeconds: TimeInterval
    public var nearConfirmSeconds: TimeInterval
    public var userIdleGuardSeconds: TimeInterval
    public var autoUnlockEnabled: Bool
    public var preventLockWhenDisplayAsserted: Bool
    public var distanceModel: DistanceModel

    public init(
        targetDeviceUUID: String? = nil,
        targetDeviceName: String? = nil,
        lockDistanceMeters: Double = 4.0,
        unlockDistanceMeters: Double = 1.0,
        awayConfirmSeconds: TimeInterval = 6.0,
        signalLostTimeoutSeconds: TimeInterval = 15.0,
        nearConfirmSeconds: TimeInterval = 1.0,
        userIdleGuardSeconds: TimeInterval = 3.0,
        autoUnlockEnabled: Bool = true,
        preventLockWhenDisplayAsserted: Bool = false,
        distanceModel: DistanceModel = DistanceModel()
    ) {
        self.targetDeviceUUID = targetDeviceUUID
        self.targetDeviceName = targetDeviceName
        self.lockDistanceMeters = lockDistanceMeters
        self.unlockDistanceMeters = unlockDistanceMeters
        self.awayConfirmSeconds = awayConfirmSeconds
        self.signalLostTimeoutSeconds = signalLostTimeoutSeconds
        self.nearConfirmSeconds = nearConfirmSeconds
        self.userIdleGuardSeconds = userIdleGuardSeconds
        self.autoUnlockEnabled = autoUnlockEnabled
        self.preventLockWhenDisplayAsserted = preventLockWhenDisplayAsserted
        self.distanceModel = distanceModel
        sanitize()
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            targetDeviceUUID: try container.decodeIfPresent(String.self, forKey: .targetDeviceUUID),
            targetDeviceName: try container.decodeIfPresent(String.self, forKey: .targetDeviceName),
            lockDistanceMeters: try container.decodeIfPresent(Double.self, forKey: .lockDistanceMeters) ?? 4.0,
            unlockDistanceMeters: try container.decodeIfPresent(Double.self, forKey: .unlockDistanceMeters) ?? 1.0,
            awayConfirmSeconds: try container.decodeIfPresent(TimeInterval.self, forKey: .awayConfirmSeconds) ?? 6.0,
            signalLostTimeoutSeconds: try container.decodeIfPresent(TimeInterval.self, forKey: .signalLostTimeoutSeconds) ?? 15.0,
            nearConfirmSeconds: try container.decodeIfPresent(TimeInterval.self, forKey: .nearConfirmSeconds) ?? 1.0,
            userIdleGuardSeconds: try container.decodeIfPresent(TimeInterval.self, forKey: .userIdleGuardSeconds) ?? 3.0,
            autoUnlockEnabled: try container.decodeIfPresent(Bool.self, forKey: .autoUnlockEnabled) ?? true,
            preventLockWhenDisplayAsserted: try container.decodeIfPresent(Bool.self, forKey: .preventLockWhenDisplayAsserted) ?? false,
            distanceModel: try container.decodeIfPresent(DistanceModel.self, forKey: .distanceModel) ?? DistanceModel()
        )
    }

    public mutating func sanitize() {
        lockDistanceMeters = Self.clamp(lockDistanceMeters, to: Self.lockDistanceRange)
        let maxUnlock = min(Self.unlockDistanceRange.upperBound, lockDistanceMeters - Self.minimumHysteresisMeters)
        let clampedUnlock = Self.clamp(unlockDistanceMeters, to: Self.unlockDistanceRange)
        unlockDistanceMeters = min(clampedUnlock, maxUnlock)
        awayConfirmSeconds = Self.clamp(awayConfirmSeconds, to: Self.awayConfirmRange)
        signalLostTimeoutSeconds = Self.clamp(signalLostTimeoutSeconds, to: Self.signalLostTimeoutRange)
        nearConfirmSeconds = Self.clamp(nearConfirmSeconds, to: Self.nearConfirmRange)
        userIdleGuardSeconds = Self.clamp(userIdleGuardSeconds, to: Self.userIdleGuardRange)
        distanceModel.sanitize()
    }

    public func sanitized() -> ProximityConfig {
        var copy = self
        copy.sanitize()
        return copy
    }

    public var hasTargetDevice: Bool {
        if let uuid = targetDeviceUUID, !uuid.isEmpty {
            return true
        }
        if let name = targetDeviceName, !name.isEmpty {
            return true
        }
        return false
    }

    public var lockRSSIThreshold: Double {
        distanceModel.rssiThreshold(for: Meters(value: lockDistanceMeters)!)
    }

    public var unlockRSSIThreshold: Double {
        distanceModel.rssiThreshold(for: Meters(value: unlockDistanceMeters)!)
    }

    private static func clamp(_ value: Double, to range: ClosedRange<Double>) -> Double {
        guard value.isFinite else { return range.lowerBound }
        return min(max(value, range.lowerBound), range.upperBound)
    }
}

public enum ProximityPhase: Equatable, Sendable {
    case paused
    case unpaired
    case armedNear
    case locking(attemptStartedAt: TimeInterval)
    case lockedStay
    case lockedAway
    case unlocking(attemptStartedAt: TimeInterval)
    case unlockCooldown(until: TimeInterval)
}

public enum ProximityAction: Equatable, Sendable {
    case none
    case lockScreen
    case unlockScreen
}
