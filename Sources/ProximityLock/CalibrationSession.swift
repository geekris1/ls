import Foundation
import ProximityCore

enum CalibrationResult: Equatable {
    case succeeded(calibratedTxPower: Double, sampleCount: Int)
    case failedInsufficientSamples(sampleCount: Int)
}

struct CalibrationSession {
    let durationSeconds: TimeInterval
    let minimumSamples: Int
    private(set) var startedAt: TimeInterval?
    private(set) var samples: [Double] = []

    init(durationSeconds: TimeInterval = 5.0, minimumSamples: Int = 3) {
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

    mutating func finishIfReady(at now: TimeInterval) -> CalibrationResult? {
        guard let start = startedAt else { return nil }
        guard (now - start) >= durationSeconds else { return nil }

        let collected = samples
        startedAt = nil
        samples.removeAll()

        guard collected.count >= minimumSamples else {
            return .failedInsufficientSamples(sampleCount: collected.count)
        }

        let medianRSSI = SignalFilter.median(of: collected)
        let model = DistanceModel(txPower: medianRSSI)
        return .succeeded(calibratedTxPower: model.txPower, sampleCount: collected.count)
    }
}
