import Foundation

/// Remembers how much each target gave back when it was last cleaned, to notice the ones
/// that fill up again within days. Cleaning those buys little, and saying so is more
/// useful than offering the same gigabytes every week.
public struct RefillHistory: Codable, Sendable, Equatable {
    public struct Clean: Codable, Sendable, Equatable {
        public let date: Date
        public let bytes: Int64
    }

    public private(set) var cleans: [String: Clean] = [:]

    public init() {}

    /// Not worth a remark below this.
    static let minimumBytes: Int64 = 500_000_000
    /// Refilling over months is what a cache does.
    static let quickRefillDays = 21.0

    public mutating func record(_ result: DeletionResult, date: Date = Date()) {
        var bytes: [String: Int64] = [:]
        for entry in result.entries where !entry.dryRun {
            if let id = entry.targetID { bytes[id, default: 0] += entry.bytes }
        }
        for (id, amount) in bytes where amount >= Self.minimumBytes {
            cleans[id] = Clean(date: date, bytes: amount)
        }
    }

    /// Days it took this target to get back to at least two thirds of what the last clean
    /// removed. Nil when it did not, or when it took longer than three weeks.
    public func refilledWithinDays(_ result: TargetScanResult, now: Date = Date()) -> Int? {
        guard let clean = cleans[result.target.id] else { return nil }
        let days = now.timeIntervalSince(clean.date) / 86400
        guard days >= 0.5, days <= Self.quickRefillDays, result.totalBytes * 3 >= clean.bytes * 2 else { return nil }
        return max(1, Int(days.rounded(.up)))
    }
}
