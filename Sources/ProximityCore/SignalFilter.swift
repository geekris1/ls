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
    }

    public func filteredRSSI(at timestamp: TimeInterval) -> Double? {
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
