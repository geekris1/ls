#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT_DIR}"

if xcrun --sdk macosx --show-sdk-platform-path >/dev/null 2>&1; then
    exec swift test "$@"
fi

echo "CommandLineTools-only environment detected (no Xcode XCTest.framework); running ProximityCoreTests via swiftc harness..."

SDK_PATH="$(xcrun --sdk macosx --show-sdk-path)"
ARCH="$(uname -m)"
WORK_DIR="${ROOT_DIR}/.build/swiftc-tests"
rm -rf "${WORK_DIR}"
mkdir -p "${WORK_DIR}"

swiftc \
    -parse-as-library \
    -emit-module \
    -emit-object \
    -whole-module-optimization \
    -warnings-as-errors \
    -module-name ProximityCore \
    -target "${ARCH}-apple-macosx13.0" \
    -sdk "${SDK_PATH}" \
    -emit-module-path "${WORK_DIR}/ProximityCore.swiftmodule" \
    -o "${WORK_DIR}/ProximityCore.o" \
    "${ROOT_DIR}"/Sources/ProximityCore/*.swift

cat > "${WORK_DIR}/XCTestShim.swift" <<'SWIFT'
import Foundation

public struct TestFailure: Error, CustomStringConvertible {
    public let description: String
}

open class XCTestCase {
    public required init() {}
}

public func XCTAssertEqual<T: Equatable>(
    _ lhs: T,
    _ rhs: T,
    _ message: String = "",
    file: StaticString = #file,
    line: UInt = #line
) {
    if lhs != rhs {
        fputs("FAIL \(file):\(line): \(lhs) != \(rhs) \(message)\n", stderr)
        exit(1)
    }
}

public func XCTAssertEqual(
    _ lhs: Double,
    _ rhs: Double,
    accuracy: Double,
    _ message: String = "",
    file: StaticString = #file,
    line: UInt = #line
) {
    if abs(lhs - rhs) > accuracy {
        fputs("FAIL \(file):\(line): \(lhs) != \(rhs) (accuracy \(accuracy)) \(message)\n", stderr)
        exit(1)
    }
}

public func XCTAssertTrue(
    _ condition: Bool,
    _ message: String = "",
    file: StaticString = #file,
    line: UInt = #line
) {
    if !condition {
        fputs("FAIL \(file):\(line): expected true \(message)\n", stderr)
        exit(1)
    }
}

public func XCTAssertNil<T>(
    _ value: T?,
    _ message: String = "",
    file: StaticString = #file,
    line: UInt = #line
) {
    if let value {
        fputs("FAIL \(file):\(line): expected nil, got \(value) \(message)\n", stderr)
        exit(1)
    }
}

public func XCTAssertLessThanOrEqual<T: Comparable>(
    _ lhs: T,
    _ rhs: T,
    _ message: String = "",
    file: StaticString = #file,
    line: UInt = #line
) {
    if !(lhs <= rhs) {
        fputs("FAIL \(file):\(line): expected \(lhs) <= \(rhs) \(message)\n", stderr)
        exit(1)
    }
}

public func XCTAssertLessThan<T: Comparable>(
    _ lhs: T,
    _ rhs: T,
    _ message: String = "",
    file: StaticString = #file,
    line: UInt = #line
) {
    if !(lhs < rhs) {
        fputs("FAIL \(file):\(line): expected \(lhs) < \(rhs) \(message)\n", stderr)
        exit(1)
    }
}

public func XCTAssertGreaterThan<T: Comparable>(
    _ lhs: T,
    _ rhs: T,
    _ message: String = "",
    file: StaticString = #file,
    line: UInt = #line
) {
    if !(lhs > rhs) {
        fputs("FAIL \(file):\(line): expected \(lhs) > \(rhs) \(message)\n", stderr)
        exit(1)
    }
}

public func XCTUnwrap<T>(
    _ value: T?,
    _ message: String = "",
    file: StaticString = #file,
    line: UInt = #line
) throws -> T {
    guard let unwrapped = value else {
        throw TestFailure(description: "FAIL \(file):\(line): unexpectedly found nil \(message)")
    }
    return unwrapped
}
SWIFT

swiftc \
    -parse-as-library \
    -emit-module \
    -emit-object \
    -whole-module-optimization \
    -warnings-as-errors \
    -module-name XCTest \
    -target "${ARCH}-apple-macosx13.0" \
    -sdk "${SDK_PATH}" \
    -emit-module-path "${WORK_DIR}/XCTest.swiftmodule" \
    -o "${WORK_DIR}/XCTest.o" \
    "${WORK_DIR}/XCTestShim.swift"

cat > "${WORK_DIR}/main.swift" <<'SWIFT'
import Foundation
import XCTest

let suite = ProximityCoreTests()
let tests: [(String, () throws -> Void)] = [
    ("testRealWaterBreakTraceReplay", suite.testRealWaterBreakTraceReplay),
    ("testPocketSinglePacketGlitchDoesNotLock", suite.testPocketSinglePacketGlitchDoesNotLock),
    ("testBurstPacketsAtSameTimestampCannotBypassNearOrAwayTimers", suite.testBurstPacketsAtSameTimestampCannotBypassNearOrAwayTimers),
    ("testManualLockWhileSeatedStaysLockedUntilLeaveAndReturn", suite.testManualLockWhileSeatedStaysLockedUntilLeaveAndReturn),
    ("testActiveUserAndDisplaySleepPreventorSuppressLock", suite.testActiveUserAndDisplaySleepPreventorSuppressLock),
    ("testUnlockFailureEntersCooldownAndNeverLoops", suite.testUnlockFailureEntersCooldownAndNeverLoops),
    ("testSignalLostTimeoutLocksScreen", suite.testSignalLostTimeoutLocksScreen),
    ("testAsyncLockTransitionWaitsForScreenLockedBeforeLockedAway", suite.testAsyncLockTransitionWaitsForScreenLockedBeforeLockedAway),
    ("testStaleNearSignalCannotUnlock", suite.testStaleNearSignalCannotUnlock),
    ("testDomainPrimitivesAndConfigInvariantsAndDistanceRoundtrip", suite.testDomainPrimitivesAndConfigInvariantsAndDistanceRoundtrip),
    ("testBluetoothOffSuppressesLockAndNeverRelocksOnManualUnlock", suite.testBluetoothOffSuppressesLockAndNeverRelocksOnManualUnlock),
    ("testCalibrationModeSuppressesAutoLock", suite.testCalibrationModeSuppressesAutoLock),
    ("testLockFailureAppliesBackoffInsteadOfTightLoop", suite.testLockFailureAppliesBackoffInsteadOfTightLoop),
    ("testCalibrationConservativeAnchorKeepsDeskAndPocketInsideUnlockZone", suite.testCalibrationConservativeAnchorKeepsDeskAndPocketInsideUnlockZone),
    ("testAdaptiveSmoothingDampsStaticJitterWithoutDelayingRealWalk", suite.testAdaptiveSmoothingDampsStaticJitterWithoutDelayingRealWalk),
    ("testFastUnlockDoesNotLagBehindStaleFarPackets", suite.testFastUnlockDoesNotLagBehindStaleFarPackets),
]

var passed = 0
for (name, test) in tests {
    do {
        try test()
        print("Test Case 'ProximityCoreTests.\(name)' passed.")
        passed += 1
    } catch {
        fputs("Test Case 'ProximityCoreTests.\(name)' failed: \(error)\n", stderr)
        exit(1)
    }
}
print("Executed \(passed) tests, with 0 failures.")
SWIFT

swiftc \
    -warnings-as-errors \
    -target "${ARCH}-apple-macosx13.0" \
    -sdk "${SDK_PATH}" \
    -I "${WORK_DIR}" \
    "${WORK_DIR}/ProximityCore.o" \
    "${WORK_DIR}/XCTest.o" \
    "${ROOT_DIR}/Tests/ProximityCoreTests/ProximityCoreTests.swift" \
    "${WORK_DIR}/main.swift" \
    -o "${WORK_DIR}/ProximityCoreTestsRunner"

"${WORK_DIR}/ProximityCoreTestsRunner"
