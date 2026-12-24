import Foundation

public struct ProximityTickInput: Equatable, Sendable {
    public var now: TimeInterval
    public var filteredRSSI: Double?
    public var unlockCheckRSSI: Double?
    public var lastSampleAge: TimeInterval?
    public var recentNearBucketCount: Int
    public var isScreenLocked: Bool
    public var userIdleSeconds: TimeInterval
    public var hasDisplaySleepPreventor: Bool
    public var isPaused: Bool
    public var hasTargetDevice: Bool
    public var canAttemptUnlock: Bool
    public var isBluetoothPoweredOn: Bool
    public var isCalibrating: Bool

    public init(
        now: TimeInterval,
        filteredRSSI: Double?,
        unlockCheckRSSI: Double? = nil,
        lastSampleAge: TimeInterval?,
        recentNearBucketCount: Int,
        isScreenLocked: Bool,
        userIdleSeconds: TimeInterval,
        hasDisplaySleepPreventor: Bool,
        isPaused: Bool,
        hasTargetDevice: Bool,
        canAttemptUnlock: Bool,
        isBluetoothPoweredOn: Bool = true,
        isCalibrating: Bool = false
    ) {
        self.now = now
        self.filteredRSSI = filteredRSSI
        self.unlockCheckRSSI = unlockCheckRSSI
        self.lastSampleAge = lastSampleAge
        self.recentNearBucketCount = recentNearBucketCount
        self.isScreenLocked = isScreenLocked
        self.userIdleSeconds = userIdleSeconds
        self.hasDisplaySleepPreventor = hasDisplaySleepPreventor
        self.isPaused = isPaused
        self.hasTargetDevice = hasTargetDevice
        self.canAttemptUnlock = canAttemptUnlock
        self.isBluetoothPoweredOn = isBluetoothPoweredOn
        self.isCalibrating = isCalibrating
    }
}

public struct ProximityStateMachine: Equatable, Sendable {
    public static let lockAttemptTimeoutSeconds: TimeInterval = 3.0
    public static let lockFailureBackoffSeconds: TimeInterval = 15.0
    public static let unlockAttemptTimeoutSeconds: TimeInterval = 3.5
    public static let firstFailureCooldownSeconds: TimeInterval = 15.0
    public static let repeatedFailureCooldownSeconds: TimeInterval = 60.0
    public static let minimumDistinctNearBuckets: Int = 2
    public static let maxUnlockSampleAgeSeconds: TimeInterval = 6.0

    public var config: ProximityConfig {
        didSet {
            config.sanitize()
        }
    }

    public private(set) var phase: ProximityPhase
    public private(set) var consecutiveUnlockFailures: Int = 0
    public private(set) var awaySince: TimeInterval?
    public private(set) var nearSince: TimeInterval?
    public private(set) var hasObservedSignalSinceArmed: Bool = false
    public private(set) var lockBackoffUntil: TimeInterval?

    public init(config: ProximityConfig, initialPhase: ProximityPhase = .unpaired) {
        self.config = config.sanitized()
        self.phase = initialPhase
    }

    public mutating func resetTimers() {
        awaySince = nil
        nearSince = nil
        lockBackoffUntil = nil
        hasObservedSignalSinceArmed = false
    }

    public mutating func step(input: ProximityTickInput) -> ProximityAction {
        if input.isPaused {
            transition(to: .paused)
            return .none
        }

        if !input.hasTargetDevice {
            transition(to: .unpaired)
            return .none
        }

        if !input.isBluetoothPoweredOn {
            awaySince = nil
            nearSince = nil
            return .none
        }

        switch phase {
        case .paused, .unpaired:
            if input.isScreenLocked {
                if isCurrentlyAway(input: input) {
                    transition(to: .lockedAway)
                } else {
                    transition(to: .lockedStay)
                }
            } else {
                transition(to: .armedNear, resetArmedObservation: true)
            }
            return .none

        case .armedNear:
            if input.isScreenLocked {
                transition(to: .lockedStay)
                return .none
            }

            if input.isCalibrating {
                awaySince = nil
                return .none
            }

            if !hasObservedSignalSinceArmed,
               input.filteredRSSI != nil,
               (input.lastSampleAge ?? .infinity) < config.signalLostTimeoutSeconds {
                hasObservedSignalSinceArmed = true
            }

            guard updateAwayConfirmed(input: input, requireObservedSignal: true) else {
                return .none
            }

            if let backoffUntil = lockBackoffUntil {
                if input.now < backoffUntil {
                    return .none
                }
                lockBackoffUntil = nil
            }

            if input.userIdleSeconds < config.userIdleGuardSeconds {
                return .none
            }

            if config.preventLockWhenDisplayAsserted && input.hasDisplaySleepPreventor {
                return .none
            }

            transition(to: .locking(attemptStartedAt: input.now))
            return .lockScreen

        case .locking(let attemptStartedAt):
            if input.isScreenLocked {
                transition(to: .lockedAway)
                return .none
            }
            if input.now - attemptStartedAt >= Self.lockAttemptTimeoutSeconds {
                transition(to: .armedNear, resetArmedObservation: false)
                lockBackoffUntil = input.now + Self.lockFailureBackoffSeconds
            }
            return .none

        case .lockedStay:
            if !input.isScreenLocked {
                consecutiveUnlockFailures = 0
                transition(to: .armedNear, resetArmedObservation: true)
                return .none
            }

            if updateAwayConfirmed(input: input, requireObservedSignal: false) {
                transition(to: .lockedAway)
            }
            return .none

        case .lockedAway:
            if !input.isScreenLocked {
                consecutiveUnlockFailures = 0
                transition(to: .armedNear, resetArmedObservation: true)
                return .none
            }

            let nearSignal = input.unlockCheckRSSI ?? input.filteredRSSI
            guard input.canAttemptUnlock,
                  let rssi = nearSignal,
                  let age = input.lastSampleAge,
                  age <= Self.maxUnlockSampleAgeSeconds,
                  rssi >= config.unlockRSSIThreshold else {
                nearSince = nil
                return .none
            }

            if nearSince == nil {
                nearSince = input.now
            }

            let dwell = input.now - (nearSince ?? input.now)
            if dwell >= config.nearConfirmSeconds,
               input.recentNearBucketCount >= Self.minimumDistinctNearBuckets {
                transition(to: .unlocking(attemptStartedAt: input.now))
                return .unlockScreen
            }
            return .none

        case .unlocking(let attemptStartedAt):
            if !input.isScreenLocked {
                consecutiveUnlockFailures = 0
                transition(to: .armedNear, resetArmedObservation: true)
                return .none
            }

            if input.now - attemptStartedAt >= Self.unlockAttemptTimeoutSeconds {
                consecutiveUnlockFailures += 1
                let cooldown = consecutiveUnlockFailures >= 2
                    ? Self.repeatedFailureCooldownSeconds
                    : Self.firstFailureCooldownSeconds
                transition(to: .unlockCooldown(until: input.now + cooldown))
            }
            return .none

        case .unlockCooldown(let until):
            if !input.isScreenLocked {
                consecutiveUnlockFailures = 0
                transition(to: .armedNear, resetArmedObservation: true)
                return .none
            }

            let awayConfirmed = updateAwayConfirmed(input: input, requireObservedSignal: false)
            if input.now >= until && awayConfirmed {
                transition(to: .lockedAway)
            }
            return .none
        }
    }

    private mutating func transition(to nextPhase: ProximityPhase, resetArmedObservation: Bool = false) {
        phase = nextPhase
        awaySince = nil
        nearSince = nil
        lockBackoffUntil = nil
        if resetArmedObservation {
            hasObservedSignalSinceArmed = false
        }
    }

    private func isCurrentlyAway(input: ProximityTickInput) -> Bool {
        if let age = input.lastSampleAge, age >= config.signalLostTimeoutSeconds {
            return true
        }
        if let rssi = input.filteredRSSI, rssi < config.lockRSSIThreshold {
            return true
        }
        return false
    }

    private mutating func updateAwayConfirmed(input: ProximityTickInput, requireObservedSignal: Bool) -> Bool {
        if requireObservedSignal && !hasObservedSignalSinceArmed {
            awaySince = nil
            return false
        }

        if let age = input.lastSampleAge, age >= config.signalLostTimeoutSeconds {
            return true
        }

        switch input.filteredRSSI {
        case .some(let rssi):
            if rssi < config.lockRSSIThreshold {
                if awaySince == nil {
                    awaySince = input.now
                }
            } else {
                awaySince = nil
                return false
            }
        case .none:
            break
        }

        guard let start = awaySince else {
            return false
        }
        return (input.now - start) >= config.awayConfirmSeconds
    }
}
