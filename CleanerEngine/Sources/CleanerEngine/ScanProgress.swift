import Foundation

public struct ScanProgress: Sendable {
    /// Items measured so far, and how many there are. `total` is 0 while Dusty is still
    /// looking for them.
    public let completed: Int
    public let total: Int
    /// Space found so far, so a scan has something to show from the first second.
    public let bytesFound: Int64
    public let currentTargetName: String

    public var fraction: Double {
        guard total > 0 else { return 0 }
        return Double(completed) / Double(total)
    }

    public init(completed: Int, total: Int, bytesFound: Int64 = 0, currentTargetName: String) {
        self.completed = completed
        self.total = total
        self.bytesFound = bytesFound
        self.currentTargetName = currentTargetName
    }
}

public typealias ScanProgressHandler = @Sendable (ScanProgress) -> Void
