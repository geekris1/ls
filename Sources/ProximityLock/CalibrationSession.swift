import Foundation
import ProximityCore

enum CalibrationResult: Equatable {
    case succeeded(calibratedTxPower: Double, measuredSeatRSSI: Double, sampleCount: Int)
    case failedInsufficientSamples(sampleCount: Int)
}

struct CalibrationSession {
    static let seatedAnchorMeters: Double = 0.5

    let durationSeconds: TimeInterval
    let minimumSamples: Int
    private(set) var startedAt: TimeInterval?
    private(set) var samples: [Double] = []

    init(durationSeconds: TimeInterval = 6.0, minimumSamples: Int = 2) {
        self.durationSeconds = durationSeconds
        self.minimumSamples = minimumSamples
    }

    var isRunning: Bool {
        startedAt != nil
    }

    mutating func start(at now: TimeInterval) {
        startedAt = now
        samples.removeAll()
    }

    mutating func cancel() {
        startedAt = nil
        samples.removeAll()
    }

    mutating func record(rssi: RSSI) {
        guard isRunning else { return }
        samples.append(Double(rssi.rawValue))
    }

    func progress(at now: TimeInterval) -> Double {
        guard let start = startedAt else { return 0.0 }
        let elapsed = max(0.0, now - start)
        return min(1.0, elapsed / durationSeconds)
    }

    func remainingSeconds(at now: TimeInterval) -> TimeInterval {
        guard let start = startedAt else { return 0.0 }
        return max(0.0, durationSeconds - (now - start))
    }

    mutating func finishIfReady(at now: TimeInterval, pathLossExponent: Double) -> CalibrationResult? {
        guard let start = startedAt else { return nil }
        guard (now - start) >= durationSeconds else { return nil }

        let collected = samples
        startedAt = nil
        samples.removeAll()

        guard collected.count >= minimumSamples,
              let calibrated = DistanceModel.calibrated(
                  fromSeatedSamples: collected,
                  pathLossExponent: pathLossExponent,
                  anchorMeters: Self.seatedAnchorMeters
              ) else {
            return .failedInsufficientSamples(sampleCount: collected.count)
        }

        return .succeeded(
            calibratedTxPower: calibrated.model.txPower,
            measuredSeatRSSI: calibrated.measuredSeatRSSI,
            sampleCount: collected.count
        )
    }
}
