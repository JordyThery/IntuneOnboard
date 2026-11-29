import Foundation
import Testing
@testable import OnboardCore

// `#expect` captures its argument immutably, so each mutating call is bound
// to a constant first.
@Suite struct LaunchFailureTrackerTests {
    @Test func logsTheFirstFailureThenEveryNth() {
        var tracker = LaunchFailureTracker(logEvery: 3)
        let logged = (1...6).map { _ in tracker.recordFailure() }
        #expect(logged == [true, false, true, false, false, true])
        #expect(tracker.consecutiveFailures == 6)
    }

    @Test func successReportsAndResetsTheCount() {
        var tracker = LaunchFailureTracker(logEvery: 3)
        let noFailures = tracker.recordSuccess()
        #expect(noFailures == 0)
        _ = tracker.recordFailure()
        _ = tracker.recordFailure()
        let failures = tracker.recordSuccess()
        #expect(failures == 2)
        #expect(tracker.consecutiveFailures == 0)
        // The next failure is a first failure again.
        let loggedAgain = tracker.recordFailure()
        #expect(loggedAgain)
    }

    /// The default spacing matches one line a minute at a two-second poll.
    @Test func defaultSpacingIsThirty() {
        var tracker = LaunchFailureTracker()
        #expect(tracker.logEvery == 30)
        let logged = (1...60).map { _ in tracker.recordFailure() }
        let loggedAt = logged.enumerated().filter(\.element).map { $0.offset + 1 }
        #expect(loggedAt == [1, 30, 60])
    }

    /// A spacing below one would never log again; it is clamped.
    @Test func spacingIsAtLeastOne() {
        var tracker = LaunchFailureTracker(logEvery: 0)
        let logged = (1...2).map { _ in tracker.recordFailure() }
        #expect(logged == [true, true])
    }
}
