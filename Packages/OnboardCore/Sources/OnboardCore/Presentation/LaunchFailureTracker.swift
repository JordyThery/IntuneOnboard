import Foundation

/// Decides which failed launches of the provisioning window reach the log:
/// the first failure, then one every `logEvery` failures. A long stretch of
/// retries leaves a line a minute instead of one every poll.
public struct LaunchFailureTracker: Sendable, Equatable {
    /// With a two-second poll, one line a minute.
    public static let defaultLogEvery = 30

    public let logEvery: Int
    public private(set) var consecutiveFailures = 0

    public init(logEvery: Int = LaunchFailureTracker.defaultLogEvery) {
        self.logEvery = max(1, logEvery)
    }

    /// Records a failed launch; true when this one should be logged.
    public mutating func recordFailure() -> Bool {
        consecutiveFailures += 1
        return consecutiveFailures == 1 || consecutiveFailures % logEvery == 0
    }

    /// Records a successful launch; returns how many failures preceded it.
    public mutating func recordSuccess() -> Int {
        defer { consecutiveFailures = 0 }
        return consecutiveFailures
    }
}
