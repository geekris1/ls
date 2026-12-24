import Foundation
import ProximityCore
import XCTest

final class ProximityCoreTests: XCTestCase {
    private func makeDefaultConfig() -> ProximityConfig {
        ProximityConfig(
            targetDeviceUUID: "11111111-2222-3333-4444-555555555555",
            targetDeviceName: "My iPhone",
            lockDistanceMeters: 4.0,
            unlockDistanceMeters: 1.0,
            awayConfirmSeconds: 6.0,
            signalLostTimeoutSeconds: 15.0,
            nearConfirmSeconds: 2.0,
            userIdleGuardSeconds: 3.0,
            autoUnlockEnabled: true,
            preventLockWhenDisplayAsserted: true,
            distanceModel: DistanceModel(txPower: -59.0, pathLossExponent: 2.8)
        )
    }

    private func makeInput(
        now: TimeInterval,
        filter: SignalFilter,
        config: ProximityConfig,
        isScreenLocked: Bool,
        userIdleSeconds: TimeInterval = 10.0,
        hasDisplaySleepPreventor: Bool = false,
        isPaused: Bool = false,
        hasTargetDevice: Bool = true,
        canAttemptUnlock: Bool = true,
        isBluetoothPoweredOn: Bool = true,
        isCalibrating: Bool = false
    ) -> ProximityTickInput {
        ProximityTickInput(
            now: now,
            filteredRSSI: filter.filteredRSSI(at: now),
            lastSampleAge: filter.lastSampleAge(at: now),
            recentNearBucketCount: filter.distinctBucketCount(
                since: now - filter.windowSeconds,
                at: now,
                minimumRSSI: config.unlockRSSIThreshold
            ),
            isScreenLocked: isScreenLocked,
            userIdleSeconds: userIdleSeconds,
            hasDisplaySleepPreventor: hasDisplaySleepPreventor,
            isPaused: isPaused,
            hasTargetDevice: hasTargetDevice,
            canAttemptUnlock: canAttemptUnlock,
            isBluetoothPoweredOn: isBluetoothPoweredOn,
            isCalibrating: isCalibrating
        )
    }

    func testRealWaterBreakTraceReplay() {
        let config = makeDefaultConfig()
        var filter = SignalFilter()
        var machine = ProximityStateMachine(config: config, initialPhase: .armedNear)

        let trace: [(t: TimeInterval, rssi: Int, segment: String)] = [
            (0.0, -42, "desk"), (1.0, -37, "desk"), (2.0, -45, "desk"),
            (3.0, -48, "desk"), (4.0, -41, "desk"), (5.0, -46, "desk"),
            (6.0, -39, "desk"), (7.0, -44, "desk"), (8.0, -47, "desk"),
            (9.0, -64, "walkingAway"), (10.0, -69, "walkingAway"),
            (11.0, -73, "walkingAway"), (12.0, -78, "walkingAway"),
            (13.0, -81, "walkingAway"),
            (14.0, -83, "water"), (15.0, -86, "water"), (16.0, -89, "water"),
            (17.0, -90, "water"), (18.0, -88, "water"), (19.0, -85, "water"),
            (20.0, -84, "water"), (21.0, -87, "water"), (22.0, -82, "water"),
            (23.0, -81, "water"),
            (24.0, -79, "walkingBack"), (25.0, -75, "walkingBack"),
            (26.0, -72, "walkingBack"), (27.0, -70, "walkingBack"),
            (28.0, -68, "walkingBack"), (29.0, -66, "walkingBack"),
            (30.0, -65, "walkingBack"),
            (31.0, -60, "seated"), (32.0, -56, "seated"), (33.0, -55, "seated"),
            (34.0, -53, "seated"), (35.0, -57, "seated"), (36.0, -54, "seated"),
            (37.0, -55, "seated"), (38.0, -54, "seated")
        ]

        var isLocked = false
        var unlockPendingAt: TimeInterval?
        var lockEventsBySegment: [String: Int] = [:]
        var unlockEventsBySegment: [String: Int] = [:]

        for point in trace {
            let rssi = try! XCTUnwrap(RSSI(rawValue: point.rssi))
            filter.record(rssi: rssi, at: point.t)

            if let pendingAt = unlockPendingAt, point.t >= pendingAt + 0.5 {
                isLocked = false
                unlockPendingAt = nil
            }

            let action = machine.step(input: makeInput(
                now: point.t,
                filter: filter,
                config: config,
                isScreenLocked: isLocked,
                userIdleSeconds: point.segment == "desk" ? 1.0 : 8.0
            ))

            switch action {
            case .lockScreen:
                lockEventsBySegment[point.segment, default: 0] += 1
                isLocked = true
            case .unlockScreen:
                unlockEventsBySegment[point.segment, default: 0] += 1
                unlockPendingAt = point.t
            case .none:
                break
            }
        }

        XCTAssertEqual(lockEventsBySegment["desk", default: 0], 0)
        XCTAssertEqual(lockEventsBySegment["water", default: 0], 1)
        XCTAssertEqual(lockEventsBySegment.values.reduce(0, +), 1)

        XCTAssertEqual(unlockEventsBySegment["walkingBack", default: 0], 0)
        XCTAssertEqual(unlockEventsBySegment["seated", default: 0], 1)
        XCTAssertEqual(unlockEventsBySegment.values.reduce(0, +), 1)
        XCTAssertEqual(machine.phase, .armedNear)
    }

    func testPocketSinglePacketGlitchDoesNotLock() throws {
        let config = makeDefaultConfig()
        var filter = SignalFilter()
        var machine = ProximityStateMachine(config: config, initialPhase: .armedNear)

        let samples: [(TimeInterval, Int)] = [
            (0.0, -46), (1.0, -48), (2.0, -47),
            (3.0, -81),
            (4.0, -49), (5.0, -47), (6.0, -46),
            (7.0, -48), (8.0, -45), (9.0, -47)
        ]

        for (t, raw) in samples {
            filter.record(rssi: try XCTUnwrap(RSSI(rawValue: raw)), at: t)
            let action = machine.step(input: makeInput(
                now: t,
                filter: filter,
                config: config,
                isScreenLocked: false,
                userIdleSeconds: 10.0
            ))
            XCTAssertEqual(action, .none)
        }

        XCTAssertEqual(machine.phase, .armedNear)
    }

    func testBurstPacketsAtSameTimestampCannotBypassNearOrAwayTimers() throws {
        let config = makeDefaultConfig()

        var awayFilter = SignalFilter()
        var awayMachine = ProximityStateMachine(config: config, initialPhase: .armedNear)
        for _ in 0..<3 {
            awayFilter.record(rssi: try XCTUnwrap(RSSI(rawValue: -86)), at: 10.0)
        }
        XCTAssertEqual(awayFilter.distinctBucketCount(since: 9.0, at: 10.0), 1)
        let awayActionAtBurst = awayMachine.step(input: makeInput(
            now: 10.0,
            filter: awayFilter,
            config: config,
            isScreenLocked: false
        ))
        XCTAssertEqual(awayActionAtBurst, .none)
        XCTAssertEqual(awayMachine.phase, .armedNear)

        var nearFilter = SignalFilter()
        var nearMachine = ProximityStateMachine(config: config, initialPhase: .lockedAway)
        for _ in 0..<3 {
            nearFilter.record(rssi: try XCTUnwrap(RSSI(rawValue: -50)), at: 10.0)
        }
        XCTAssertEqual(
            nearFilter.distinctBucketCount(since: 5.0, at: 12.5, minimumRSSI: config.unlockRSSIThreshold),
            1
        )

        for t in stride(from: 10.0, through: 13.0, by: 0.5) {
            let action = nearMachine.step(input: makeInput(
                now: t,
                filter: nearFilter,
                config: config,
                isScreenLocked: true
            ))
            XCTAssertEqual(action, .none, "Single burst bucket must never unlock at t=\(t)")
        }
        XCTAssertEqual(nearMachine.phase, .lockedAway)

        nearFilter.record(rssi: try XCTUnwrap(RSSI(rawValue: -51)), at: 13.5)
        let unlockAction = nearMachine.step(input: makeInput(
            now: 13.5,
            filter: nearFilter,
            config: config,
            isScreenLocked: true
        ))
        XCTAssertEqual(unlockAction, .unlockScreen)
        XCTAssertEqual(nearMachine.phase, .unlocking(attemptStartedAt: 13.5))
    }

    func testManualLockWhileSeatedStaysLockedUntilLeaveAndReturn() throws {
        let config = makeDefaultConfig()
        var filter = SignalFilter()
        var machine = ProximityStateMachine(config: config, initialPhase: .armedNear)

        filter.record(rssi: try XCTUnwrap(RSSI(rawValue: -48)), at: 0.0)
        _ = machine.step(input: makeInput(now: 0.0, filter: filter, config: config, isScreenLocked: false))
        XCTAssertEqual(machine.phase, .armedNear)

        for t in stride(from: 1.0, through: 10.0, by: 1.0) {
            filter.record(rssi: try XCTUnwrap(RSSI(rawValue: -49)), at: t)
            let action = machine.step(input: makeInput(now: t, filter: filter, config: config, isScreenLocked: true))
            XCTAssertEqual(action, .none)
            XCTAssertEqual(machine.phase, .lockedStay)
        }

        for t in stride(from: 11.0, through: 22.0, by: 1.0) {
            filter.record(rssi: try XCTUnwrap(RSSI(rawValue: -86)), at: t)
            let action = machine.step(input: makeInput(now: t, filter: filter, config: config, isScreenLocked: true))
            XCTAssertEqual(action, .none)
        }
        XCTAssertEqual(machine.phase, .lockedAway)

        var unlocked = false
        for t in stride(from: 23.0, through: 30.0, by: 1.0) {
            filter.record(rssi: try XCTUnwrap(RSSI(rawValue: -50)), at: t)
            let action = machine.step(input: makeInput(now: t, filter: filter, config: config, isScreenLocked: true))
            if action == .unlockScreen {
                unlocked = true
                break
            }
        }
        XCTAssertTrue(unlocked)
    }

    func testActiveUserAndDisplaySleepPreventorSuppressLock() throws {
        let config = makeDefaultConfig()
        var filter = SignalFilter()
        var machine = ProximityStateMachine(config: config, initialPhase: .armedNear)

        for t in stride(from: 0.0, through: 10.0, by: 1.0) {
            filter.record(rssi: try XCTUnwrap(RSSI(rawValue: -86)), at: t)
            let action = machine.step(input: makeInput(
                now: t,
                filter: filter,
                config: config,
                isScreenLocked: false,
                userIdleSeconds: 1.0,
                hasDisplaySleepPreventor: false
            ))
            XCTAssertEqual(action, .none)
            XCTAssertEqual(machine.phase, .armedNear)
        }

        filter.record(rssi: try XCTUnwrap(RSSI(rawValue: -87)), at: 11.0)
        let preventedAction = machine.step(input: makeInput(
            now: 11.0,
            filter: filter,
            config: config,
            isScreenLocked: false,
            userIdleSeconds: 10.0,
            hasDisplaySleepPreventor: true
        ))
        XCTAssertEqual(preventedAction, .none)
        XCTAssertEqual(machine.phase, .armedNear)

        filter.record(rssi: try XCTUnwrap(RSSI(rawValue: -87)), at: 12.0)
        let lockAction = machine.step(input: makeInput(
            now: 12.0,
            filter: filter,
            config: config,
            isScreenLocked: false,
            userIdleSeconds: 11.0,
            hasDisplaySleepPreventor: false
        ))
        XCTAssertEqual(lockAction, .lockScreen)
        XCTAssertEqual(machine.phase, .locking(attemptStartedAt: 12.0))
    }

    func testUnlockFailureEntersCooldownAndNeverLoops() throws {
        let config = makeDefaultConfig()
        var filter = SignalFilter()
        var machine = ProximityStateMachine(config: config, initialPhase: .lockedAway)

        var firstUnlockTime: TimeInterval?
        for t in stride(from: 0.0, through: 5.0, by: 0.5) {
            filter.record(rssi: try XCTUnwrap(RSSI(rawValue: -50)), at: t)
            let action = machine.step(input: makeInput(now: t, filter: filter, config: config, isScreenLocked: true))
            if action == .unlockScreen {
                firstUnlockTime = t
                break
            }
        }
        let attemptStart = try XCTUnwrap(firstUnlockTime)
        XCTAssertEqual(machine.phase, .unlocking(attemptStartedAt: attemptStart))

        let timeoutTime = attemptStart + ProximityStateMachine.unlockAttemptTimeoutSeconds
        filter.record(rssi: try XCTUnwrap(RSSI(rawValue: -50)), at: timeoutTime)
        let afterTimeout = machine.step(input: makeInput(
            now: timeoutTime,
            filter: filter,
            config: config,
            isScreenLocked: true
        ))
        XCTAssertEqual(afterTimeout, .none)
        XCTAssertEqual(
            machine.phase,
            .unlockCooldown(until: timeoutTime + ProximityStateMachine.firstFailureCooldownSeconds)
        )

        for t in stride(from: timeoutTime + 1.0, through: timeoutTime + 40.0, by: 2.0) {
            filter.record(rssi: try XCTUnwrap(RSSI(rawValue: -50)), at: t)
            let action = machine.step(input: makeInput(now: t, filter: filter, config: config, isScreenLocked: true))
            XCTAssertEqual(action, .none)
        }
        XCTAssertEqual(machine.consecutiveUnlockFailures, 1)

        let leaveStart = timeoutTime + 42.0
        for step in 0...10 {
            let t = leaveStart + Double(step)
            filter.record(rssi: try XCTUnwrap(RSSI(rawValue: -88)), at: t)
            _ = machine.step(input: makeInput(now: t, filter: filter, config: config, isScreenLocked: true))
        }
        XCTAssertEqual(machine.phase, .lockedAway)

        var secondAttemptStart: TimeInterval?
        let returnStart = leaveStart + 12.0
        for step in 0...12 {
            let t = returnStart + Double(step) * 0.5
            filter.record(rssi: try XCTUnwrap(RSSI(rawValue: -50)), at: t)
            let action = machine.step(input: makeInput(now: t, filter: filter, config: config, isScreenLocked: true))
            if action == .unlockScreen {
                secondAttemptStart = t
                break
            }
        }
        let secondStart = try XCTUnwrap(secondAttemptStart)
        let secondTimeout = secondStart + ProximityStateMachine.unlockAttemptTimeoutSeconds
        filter.record(rssi: try XCTUnwrap(RSSI(rawValue: -50)), at: secondTimeout)
        _ = machine.step(input: makeInput(now: secondTimeout, filter: filter, config: config, isScreenLocked: true))
        XCTAssertEqual(machine.consecutiveUnlockFailures, 2)
        XCTAssertEqual(
            machine.phase,
            .unlockCooldown(until: secondTimeout + ProximityStateMachine.repeatedFailureCooldownSeconds)
        )

        let manualUnlockAction = machine.step(input: makeInput(
            now: secondTimeout + 1.0,
            filter: filter,
            config: config,
            isScreenLocked: false
        ))
        XCTAssertEqual(manualUnlockAction, .none)
        XCTAssertEqual(machine.phase, .armedNear)
        XCTAssertEqual(machine.consecutiveUnlockFailures, 0)
    }

    func testSignalLostTimeoutLocksScreen() throws {
        let config = makeDefaultConfig()
        var filter = SignalFilter()
        var machine = ProximityStateMachine(config: config, initialPhase: .armedNear)

        filter.record(rssi: try XCTUnwrap(RSSI(rawValue: -50)), at: 0.0)
        XCTAssertEqual(
            machine.step(input: makeInput(now: 0.0, filter: filter, config: config, isScreenLocked: false)),
            .none
        )

        XCTAssertEqual(
            machine.step(input: makeInput(now: 14.0, filter: filter, config: config, isScreenLocked: false)),
            .none
        )
        XCTAssertEqual(machine.phase, .armedNear)

        XCTAssertEqual(
            machine.step(input: makeInput(now: 15.0, filter: filter, config: config, isScreenLocked: false)),
            .lockScreen
        )
        XCTAssertEqual(machine.phase, .locking(attemptStartedAt: 15.0))
    }

    func testAsyncLockTransitionWaitsForScreenLockedBeforeLockedAway() throws {
        let config = makeDefaultConfig()
        var filter = SignalFilter()
        var machine = ProximityStateMachine(config: config, initialPhase: .armedNear)

        for t in stride(from: 0.0, through: 6.0, by: 1.0) {
            filter.record(rssi: try XCTUnwrap(RSSI(rawValue: -86)), at: t)
            let action = machine.step(input: makeInput(now: t, filter: filter, config: config, isScreenLocked: false))
            if t < 6.0 {
                XCTAssertEqual(action, .none)
            } else {
                XCTAssertEqual(action, .lockScreen)
            }
        }
        XCTAssertEqual(machine.phase, .locking(attemptStartedAt: 6.0))

        XCTAssertEqual(
            machine.step(input: makeInput(now: 6.5, filter: filter, config: config, isScreenLocked: false)),
            .none
        )
        XCTAssertEqual(machine.phase, .locking(attemptStartedAt: 6.0))

        XCTAssertEqual(
            machine.step(input: makeInput(now: 7.0, filter: filter, config: config, isScreenLocked: true)),
            .none
        )
        XCTAssertEqual(machine.phase, .lockedAway)

        var timeoutMachine = ProximityStateMachine(config: config, initialPhase: .locking(attemptStartedAt: 10.0))
        XCTAssertEqual(
            timeoutMachine.step(input: makeInput(now: 13.0, filter: filter, config: config, isScreenLocked: false)),
            .none
        )
        XCTAssertEqual(timeoutMachine.phase, .armedNear)
    }

    func testStaleNearSignalCannotUnlock() throws {
        let config = makeDefaultConfig()
        var filter = SignalFilter()
        var machine = ProximityStateMachine(config: config, initialPhase: .lockedAway)

        filter.record(rssi: try XCTUnwrap(RSSI(rawValue: -50)), at: 0.0)
        filter.record(rssi: try XCTUnwrap(RSSI(rawValue: -51)), at: 0.6)

        XCTAssertEqual(
            machine.step(input: makeInput(now: 0.6, filter: filter, config: config, isScreenLocked: true)),
            .none
        )
        XCTAssertEqual(
            machine.step(input: makeInput(now: 7.0, filter: filter, config: config, isScreenLocked: true)),
            .none
        )
        XCTAssertEqual(machine.phase, .lockedAway)
    }

    func testDomainPrimitivesAndConfigInvariantsAndDistanceRoundtrip() throws {
        XCTAssertNil(RSSI(rawValue: 127))
        XCTAssertNil(RSSI(rawValue: 0))
        XCTAssertNil(RSSI(rawValue: -121))
        XCTAssertEqual(RSSI(rawValue: -59)?.rawValue, -59)

        XCTAssertNil(Meters(value: 0.0))
        XCTAssertNil(Meters(value: -2.0))
        XCTAssertNil(Meters(value: .nan))
        XCTAssertEqual(Meters(value: 4.0)?.value, 4.0)

        let model = DistanceModel(txPower: -59.0, pathLossExponent: 2.8)
        for distance in [0.5, 1.0, 2.5, 4.0, 8.0] {
            let meters = try XCTUnwrap(Meters(value: distance))
            let threshold = model.rssiThreshold(for: meters)
            let roundtrip = model.meters(forRSSIValue: threshold)
            XCTAssertEqual(roundtrip.value, distance, accuracy: 0.0001)
        }

        let outOfRange = ProximityConfig(
            lockDistanceMeters: 1.0,
            unlockDistanceMeters: 2.5,
            awayConfirmSeconds: 0.5,
            signalLostTimeoutSeconds: 100,
            nearConfirmSeconds: 0.2,
            userIdleGuardSeconds: -5.0
        )
        XCTAssertEqual(outOfRange.lockDistanceMeters, 1.5, accuracy: 0.0001)
        XCTAssertEqual(outOfRange.unlockDistanceMeters, 1.0, accuracy: 0.0001)
        XCTAssertLessThanOrEqual(outOfRange.unlockDistanceMeters, outOfRange.lockDistanceMeters - 0.5)
        XCTAssertEqual(outOfRange.awayConfirmSeconds, 2.0, accuracy: 0.0001)
        XCTAssertEqual(outOfRange.signalLostTimeoutSeconds, 60.0, accuracy: 0.0001)
        XCTAssertEqual(outOfRange.nearConfirmSeconds, 0.5, accuracy: 0.0001)
        XCTAssertEqual(outOfRange.userIdleGuardSeconds, 0.0, accuracy: 0.0001)

        let rawJSON = """
        {
            "lockDistanceMeters": 1.6,
            "unlockDistanceMeters": 1.5,
            "awayConfirmSeconds": 1.0
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(ProximityConfig.self, from: rawJSON)
        XCTAssertEqual(decoded.lockDistanceMeters, 1.6, accuracy: 0.0001)
        XCTAssertEqual(decoded.unlockDistanceMeters, 1.1, accuracy: 0.0001)
        XCTAssertEqual(decoded.awayConfirmSeconds, 2.0, accuracy: 0.0001)
    }

    func testBluetoothOffSuppressesLockAndNeverRelocksOnManualUnlock() throws {
        let config = makeDefaultConfig()
        var filter = SignalFilter()
        var machine = ProximityStateMachine(config: config, initialPhase: .armedNear)

        // Observe seated signal first, then turn Mac Bluetooth off: must never lock even past signalLostTimeout.
        filter.record(rssi: try XCTUnwrap(RSSI(rawValue: -48)), at: 0.0)
        XCTAssertEqual(
            machine.step(input: makeInput(now: 0.0, filter: filter, config: config, isScreenLocked: false)),
            .none
        )
        for t in stride(from: 1.0, through: 30.0, by: 1.0) {
            let action = machine.step(input: makeInput(
                now: t,
                filter: filter,
                config: config,
                isScreenLocked: false,
                isBluetoothPoweredOn: false
            ))
            XCTAssertEqual(action, .none, "Bluetooth off must never trigger lock at t=\(t)")
            XCTAssertEqual(machine.phase, .armedNear)
        }

        // Manual unlock while phone is absent (no fresh samples) must NOT re-lock 3s or 30s later.
        var relockFilter = SignalFilter()
        var relockMachine = ProximityStateMachine(config: config, initialPhase: .lockedAway)
        XCTAssertEqual(
            relockMachine.step(input: makeInput(now: 100.0, filter: relockFilter, config: config, isScreenLocked: false)),
            .none
        )
        XCTAssertEqual(relockMachine.phase, .armedNear)

        // Even with stale signalLost age or nil samples, stay unlocked until phone is actually observed in this session.
        for t in stride(from: 101.0, through: 130.0, by: 1.0) {
            let staleInput = ProximityTickInput(
                now: t,
                filteredRSSI: nil,
                lastSampleAge: 25.0,
                recentNearBucketCount: 0,
                isScreenLocked: false,
                userIdleSeconds: 10.0,
                hasDisplaySleepPreventor: false,
                isPaused: false,
                hasTargetDevice: true,
                canAttemptUnlock: true,
                isBluetoothPoweredOn: true,
                isCalibrating: false
            )
            XCTAssertEqual(relockMachine.step(input: staleInput), .none, "Must not relock before observing phone at t=\(t)")
            XCTAssertEqual(relockMachine.phase, .armedNear)
        }

        // Once phone returns and is observed, then leaves, auto-lock works normally.
        relockFilter.record(rssi: try XCTUnwrap(RSSI(rawValue: -50)), at: 135.0)
        XCTAssertEqual(
            relockMachine.step(input: makeInput(now: 135.0, filter: relockFilter, config: config, isScreenLocked: false)),
            .none
        )
        XCTAssertTrue(relockMachine.hasObservedSignalSinceArmed)

        var lockedAfterReturnAndLeave = false
        for t in stride(from: 136.0, through: 155.0, by: 1.0) {
            relockFilter.record(rssi: try XCTUnwrap(RSSI(rawValue: -86)), at: t)
            let action = relockMachine.step(input: makeInput(
                now: t,
                filter: relockFilter,
                config: config,
                isScreenLocked: false
            ))
            if action == .lockScreen {
                lockedAfterReturnAndLeave = true
                break
            }
        }
        XCTAssertTrue(lockedAfterReturnAndLeave)
    }

    func testCalibrationModeSuppressesAutoLock() throws {
        let config = makeDefaultConfig()
        var filter = SignalFilter()
        var machine = ProximityStateMachine(config: config, initialPhase: .armedNear)

        filter.record(rssi: try XCTUnwrap(RSSI(rawValue: -50)), at: 0.0)
        _ = machine.step(input: makeInput(now: 0.0, filter: filter, config: config, isScreenLocked: false))

        // Away packets during calibration must never lock.
        for t in stride(from: 1.0, through: 12.0, by: 1.0) {
            filter.record(rssi: try XCTUnwrap(RSSI(rawValue: -88)), at: t)
            let action = machine.step(input: makeInput(
                now: t,
                filter: filter,
                config: config,
                isScreenLocked: false,
                isCalibrating: true
            ))
            XCTAssertEqual(action, .none, "Must not lock while calibrating at t=\(t)")
            XCTAssertEqual(machine.phase, .armedNear)
        }

        // Signal loss timeout during calibration must also never lock.
        let lostDuringCalibration = machine.step(input: makeInput(
            now: 30.0,
            filter: filter,
            config: config,
            isScreenLocked: false,
            isCalibrating: true
        ))
        XCTAssertEqual(lostDuringCalibration, .none)
        XCTAssertEqual(machine.phase, .armedNear)
    }

    func testLockFailureAppliesBackoffInsteadOfTightLoop() throws {
        let config = makeDefaultConfig()
        var filter = SignalFilter()
        var machine = ProximityStateMachine(config: config, initialPhase: .armedNear)

        // Trigger initial lock at t = 6.0.
        for t in stride(from: 0.0, through: 6.0, by: 1.0) {
            filter.record(rssi: try XCTUnwrap(RSSI(rawValue: -86)), at: t)
            let action = machine.step(input: makeInput(now: t, filter: filter, config: config, isScreenLocked: false))
            if t == 6.0 {
                XCTAssertEqual(action, .lockScreen)
            } else {
                XCTAssertEqual(action, .none)
            }
        }
        XCTAssertEqual(machine.phase, .locking(attemptStartedAt: 6.0))

        // Lock attempt times out at t = 9.0 without screen locking -> enters 15s backoff until t = 24.0.
        filter.record(rssi: try XCTUnwrap(RSSI(rawValue: -86)), at: 9.0)
        XCTAssertEqual(
            machine.step(input: makeInput(now: 9.0, filter: filter, config: config, isScreenLocked: false)),
            .none
        )
        XCTAssertEqual(machine.phase, .armedNear)

        // Must NOT retry lock during [9.5, 23.5].
        for t in stride(from: 9.5, through: 23.5, by: 0.5) {
            filter.record(rssi: try XCTUnwrap(RSSI(rawValue: -86)), at: t)
            let action = machine.step(input: makeInput(now: t, filter: filter, config: config, isScreenLocked: false))
            XCTAssertEqual(action, .none, "Must stay in lock failure backoff at t=\(t)")
            XCTAssertEqual(machine.phase, .armedNear)
        }

        // At t = 24.0 (backoff elapsed while still away), retries lock once.
        filter.record(rssi: try XCTUnwrap(RSSI(rawValue: -86)), at: 24.0)
        let retryAction = machine.step(input: makeInput(now: 24.0, filter: filter, config: config, isScreenLocked: false))
        XCTAssertEqual(retryAction, .lockScreen)
        XCTAssertEqual(machine.phase, .locking(attemptStartedAt: 24.0))
    }

    func testCalibrationConservativeAnchorKeepsDeskAndPocketInsideUnlockZone() throws {
        // Pocket samples around -39 dBm; 35th percentile index for 5 samples = floor(4 * 0.35) = 1 -> -39.0 dBm.
        let pocketSamples: [Double] = [-37.0, -38.0, -39.0, -39.0, -40.0]
        let calibrated = try XCTUnwrap(
            DistanceModel.calibrated(
                fromSeatedSamples: pocketSamples,
                pathLossExponent: 2.8,
                anchorMeters: 0.5
            )
        )

        XCTAssertEqual(calibrated.measuredSeatRSSI, -39.0, accuracy: 0.0001)
        let expectedTxPower = -39.0 + 10.0 * 2.8 * log10(0.5)
        XCTAssertEqual(calibrated.model.txPower, expectedTxPower, accuracy: 0.0001)

        // Pocket signal (-39 dBm) lands right at the 0.5m anchor.
        let pocketMeters = calibrated.model.meters(forRSSIValue: -39.0).value
        XCTAssertEqual(pocketMeters, 0.5, accuracy: 0.01)

        // Desk signal (-46 dBm) stays comfortably inside the default 1.0m unlock zone.
        let deskMeters = calibrated.model.meters(forRSSIValue: -46.0).value
        XCTAssertLessThan(deskMeters, 1.0)

        // Away signal (-81 dBm) clearly exceeds the default 4.0m lock zone.
        let awayMeters = calibrated.model.meters(forRSSIValue: -81.0).value
        XCTAssertGreaterThan(awayMeters, 4.0)
    }

    func testAdaptiveSmoothingDampsStaticJitterWithoutDelayingRealWalk() throws {
        var filter = SignalFilter()
        let jitterSamples: [(TimeInterval, Int)] = [
            (0.0, -44), (1.0, -47), (2.0, -42), (3.0, -46),
            (4.0, -43), (5.0, -47), (6.0, -42), (7.0, -45)
        ]

        var steadyOutputs: [Double] = []
        for (t, raw) in jitterSamples {
            filter.record(rssi: try XCTUnwrap(RSSI(rawValue: raw)), at: t)
            if t >= 3.0, let value = filter.filteredRSSI(at: t) {
                steadyOutputs.append(value)
            }
        }
        let spread = (steadyOutputs.max() ?? 0) - (steadyOutputs.min() ?? 0)
        XCTAssertLessThanOrEqual(spread, 1.5, "Static +/-3 dBm jitter should be damped to <= 1.5 dBm spread, got \(spread)")

        filter.record(rssi: try XCTUnwrap(RSSI(rawValue: -84)), at: 9.0)
        filter.record(rssi: try XCTUnwrap(RSSI(rawValue: -86)), at: 10.0)
        filter.record(rssi: try XCTUnwrap(RSSI(rawValue: -88)), at: 11.0)
        filter.record(rssi: try XCTUnwrap(RSSI(rawValue: -88)), at: 12.0)
        let afterWalk = try XCTUnwrap(filter.filteredRSSI(at: 12.0))
        XCTAssertLessThanOrEqual(afterWalk, -80.0, "Real walk-away should quickly track below -80 dBm, got \(afterWalk)")
    }

    func testFastUnlockDoesNotLagBehindStaleFarPackets() throws {
        var config = makeDefaultConfig()
        config.distanceModel.txPower = -63.4
        config.unlockDistanceMeters = 1.0
        config.nearConfirmSeconds = 1.0

        var filter = SignalFilter()
        var machine = ProximityStateMachine(config: config, initialPhase: .lockedAway)

        for (t, rssi) in [(0.0, -81), (3.0, -76), (6.0, -74)] {
            filter.record(rssi: try XCTUnwrap(RSSI(rawValue: rssi)), at: t)
            let action = machine.step(input: ProximityTickInput(
                now: t,
                filteredRSSI: filter.filteredRSSI(at: t),
                unlockCheckRSSI: filter.recentNearRSSI(at: t, maxBuckets: 1, lookbackSeconds: 8.0),
                lastSampleAge: filter.lastSampleAge(at: t),
                recentNearBucketCount: filter.distinctBucketCount(since: t - 8.0, at: t, minimumRSSI: config.unlockRSSIThreshold),
                isScreenLocked: true,
                userIdleSeconds: 10.0,
                hasDisplaySleepPreventor: false,
                isPaused: false,
                hasTargetDevice: true,
                canAttemptUnlock: true
            ))
            XCTAssertEqual(action, .none)
        }

        // First near packet at desk (t = 8.0) starts dwell immediately via recentNearRSSI despite stale -76/-74 packets
        filter.record(rssi: try XCTUnwrap(RSSI(rawValue: -58)), at: 8.0)
        let firstNear = machine.step(input: ProximityTickInput(
            now: 8.0,
            filteredRSSI: filter.filteredRSSI(at: 8.0),
            unlockCheckRSSI: filter.recentNearRSSI(at: 8.0, maxBuckets: 1, lookbackSeconds: 8.0),
            lastSampleAge: filter.lastSampleAge(at: 8.0),
            recentNearBucketCount: filter.distinctBucketCount(since: 0.0, at: 8.0, minimumRSSI: config.unlockRSSIThreshold),
            isScreenLocked: true,
            userIdleSeconds: 10.0,
            hasDisplaySleepPreventor: false,
            isPaused: false,
            hasTargetDevice: true,
            canAttemptUnlock: true
        ))
        XCTAssertEqual(firstNear, .none)

        // Second distinct near packet at t = 9.5 (only 1.5s after sitting down) must trigger unlock immediately!
        filter.record(rssi: try XCTUnwrap(RSSI(rawValue: -59)), at: 9.5)
        let secondNear = machine.step(input: ProximityTickInput(
            now: 9.5,
            filteredRSSI: filter.filteredRSSI(at: 9.5),
            unlockCheckRSSI: filter.recentNearRSSI(at: 9.5, maxBuckets: 1, lookbackSeconds: 8.0),
            lastSampleAge: filter.lastSampleAge(at: 9.5),
            recentNearBucketCount: filter.distinctBucketCount(since: 1.5, at: 9.5, minimumRSSI: config.unlockRSSIThreshold),
            isScreenLocked: true,
            userIdleSeconds: 10.0,
            hasDisplaySleepPreventor: false,
            isPaused: false,
            hasTargetDevice: true,
            canAttemptUnlock: true
        ))
        XCTAssertEqual(secondNear, .unlockScreen)
    }
}
