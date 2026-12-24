import Foundation

public struct SignalFilter: Equatable, Sendable {
    private struct Bucket: Equatable, Sendable {
        var values: [Int]
        var earliestTimestamp: TimeInterval
        var latestTimestamp: TimeInterval

        var representativeRSSI: Double {
            SignalFilter.median(of: values.map(Double.init))
        }
    }

    public let bucketWidth: TimeInterval
    public let windowSeconds: TimeInterval
    private let retentionSeconds: TimeInterval

    private var buckets: [Int: Bucket] = [:]
    private var lastSampleTimestamp: TimeInterval?
    private var smoothedRSSI: Double?
    private var smoothedBeforeCurrentBucket: Double?
    private var lastSmoothedBucketIndex: Int?
    private var lastTrendDirection: Int = 0

    public init(
        bucketWidth: TimeInterval = 0.5,
        windowSeconds: TimeInterval = 5.0
    ) {
        self.bucketWidth = max(0.1, bucketWidth)
        self.windowSeconds = max(self.bucketWidth, windowSeconds)
        self.retentionSeconds = max(60.0, self.windowSeconds * 2.0)
    }

    public mutating func record(rssi: RSSI, at timestamp: TimeInterval) {
        let index = bucketIndex(for: timestamp)
        let previousSampleTime = lastSampleTimestamp

        if var existing = buckets[index] {
            existing.values.append(rssi.rawValue)
            existing.earliestTimestamp = min(existing.earliestTimestamp, timestamp)
            existing.latestTimestamp = max(existing.latestTimestamp, timestamp)
            buckets[index] = existing
        } else {
            buckets[index] = Bucket(
                values: [rssi.rawValue],
                earliestTimestamp: timestamp,
                latestTimestamp: timestamp
            )
        }

        if let previous = lastSampleTimestamp {
            lastSampleTimestamp = max(previous, timestamp)
        } else {
            lastSampleTimestamp = timestamp
        }

        pruneExpiredBuckets(before: timestamp - retentionSeconds)
        updateSmoothedEstimate(
            at: timestamp,
            bucketIndex: index,
            previousSampleTime: previousSampleTime
        )
    }

    public func filteredRSSI(at timestamp: TimeInterval) -> Double? {
        guard let windowMedian = rawWindowMedian(at: timestamp) else {
            return nil
        }
        return smoothedRSSI ?? windowMedian
    }

    public func recentNearRSSI(at timestamp: TimeInterval, maxBuckets: Int = 2, lookbackSeconds: TimeInterval = 8.0) -> Double? {
        let cutoff = timestamp - lookbackSeconds
        let recent = buckets.values
            .filter { $0.latestTimestamp >= cutoff && $0.earliestTimestamp <= timestamp }
            .sorted { $0.latestTimestamp > $1.latestTimestamp }
            .prefix(max(1, maxBuckets))
            .map { $0.representativeRSSI }
        guard !recent.isEmpty else {
            return nil
        }
        return Self.median(of: Array(recent))
    }

    public func distinctBucketCount(since startTime: TimeInterval, at timestamp: TimeInterval) -> Int {
        distinctBucketCount(since: startTime, at: timestamp, minimumRSSI: nil)
    }

    public func distinctBucketCount(
        since startTime: TimeInterval,
        at timestamp: TimeInterval,
        minimumRSSI: Double?
    ) -> Int {
        guard startTime <= timestamp else {
            return 0
        }
        var count = 0
        for bucket in buckets.values {
            guard bucket.latestTimestamp >= startTime && bucket.earliestTimestamp <= timestamp else {
                continue
            }
            if let minimumRSSI, bucket.representativeRSSI < minimumRSSI {
                continue
            }
            count += 1
        }
        return count
    }

    public func lastSampleAge(at timestamp: TimeInterval) -> TimeInterval? {
        guard let last = lastSampleTimestamp else {
            return nil
        }
        return max(0.0, timestamp - last)
    }

    public mutating func reset() {
        buckets.removeAll()
        lastSampleTimestamp = nil
        smoothedRSSI = nil
        smoothedBeforeCurrentBucket = nil
        lastSmoothedBucketIndex = nil
        lastTrendDirection = 0
    }

    private func rawWindowMedian(at timestamp: TimeInterval) -> Double? {
        let cutoff = timestamp - windowSeconds
        let activeValues = buckets.values.compactMap { bucket -> Double? in
            guard bucket.latestTimestamp >= cutoff && bucket.earliestTimestamp <= timestamp else {
                return nil
            }
            return bucket.representativeRSSI
        }
        guard !activeValues.isEmpty else {
            return nil
        }
        return Self.median(of: activeValues)
    }

    private mutating func updateSmoothedEstimate(
        at timestamp: TimeInterval,
        bucketIndex: Int,
        previousSampleTime: TimeInterval?
    ) {
        guard let median = rawWindowMedian(at: timestamp) else {
            smoothedRSSI = nil
            smoothedBeforeCurrentBucket = nil
            lastSmoothedBucketIndex = nil
            return
        }

        let gapExpired = previousSampleTime.map { (timestamp - $0) > windowSeconds } ?? true
        if gapExpired || smoothedRSSI == nil {
            smoothedRSSI = median
            smoothedBeforeCurrentBucket = median
            lastSmoothedBucketIndex = bucketIndex
            lastTrendDirection = 0
            return
        }

        let base: Double
        let isNewBucket = (lastSmoothedBucketIndex != bucketIndex)
        if isNewBucket {
            base = smoothedRSSI ?? median
            smoothedBeforeCurrentBucket = base
            lastSmoothedBucketIndex = bucketIndex
        } else {
            base = smoothedBeforeCurrentBucket ?? smoothedRSSI ?? median
        }

        let diff = median - base
        let delta = abs(diff)
        let direction = delta < 0.5 ? 0 : (diff > 0 ? 1 : -1)
        let sustainedTrend = direction != 0 && direction == lastTrendDirection
        if isNewBucket && direction != 0 {
            lastTrendDirection = direction
        }

        let alpha: Double
        if delta >= 6.0 {
            alpha = 0.72
        } else if sustainedTrend && delta >= 1.5 {
            alpha = 0.58
        } else if delta <= 3.0 {
            alpha = 0.25
        } else {
            let ratio = (delta - 3.0) / 3.0
            alpha = 0.25 + ratio * (0.72 - 0.25)
        }

        smoothedRSSI = base + alpha * diff
    }

    private func bucketIndex(for timestamp: TimeInterval) -> Int {
        Int(floor(timestamp / bucketWidth))
    }

    private mutating func pruneExpiredBuckets(before cutoff: TimeInterval) {
        buckets = buckets.filter { $0.value.latestTimestamp >= cutoff }
    }

    public static func median(of values: [Double]) -> Double {
        let sorted = values.sorted()
        let count = sorted.count
        precondition(count > 0, "median requires at least one element")
        if count % 2 == 1 {
            return sorted[count / 2]
        }
        return (sorted[count / 2 - 1] + sorted[count / 2]) / 2.0
    }
}
