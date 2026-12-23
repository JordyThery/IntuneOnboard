import Foundation
import Testing
@testable import OnboardCore

/// Preflight that has used its automatic attempts can be retried, and
/// failures only count when they are at least 30 seconds apart.
@Suite struct PreflightRetryTests {
    private func display(
        phase: ProvisioningDisplay.Phase = .preflightFailed,
        exhausted: Bool = true,
        ineligible: Bool = false,
        dryRun: Bool = false,
        hasConfiguration: Bool = true
    ) -> ProvisioningDisplay {
        ProvisioningDisplay(
            phase: phase,
            dryRun: dryRun,
            retriesExhausted: exhausted,
            ineligible: ineligible,
            hasConfiguration: hasConfiguration
        )
    }

    @Test func retryIsOfferedOnceAutomaticPreflightAttemptsAreUsedUp() {
        let exhausted = display()
        #expect(exhausted.canRetry)
        #expect(exhausted.setupAssistantOutcome == .offersContinueAnyway, "over Setup Assistant, next to Continue anyway")
        #expect(!exhausted.isRetryingAutomatically)
    }

    @Test func retryIsNotOfferedWhenItCannotChangeTheResult() {
        #expect(!display(ineligible: true).canRetry, "requireADE excludes this Mac")
        #expect(!display(dryRun: true).canRetry, "a dry run has no limit to reset")
        #expect(!display(hasConfiguration: false).canRetry, "no profile: nothing to run")
        #expect(!display(exhausted: false).canRetry, "the daemon still retries by itself")
    }

    @Test func aPreflightFailureWithAttemptsLeftIsRetriedAutomatically() {
        let pending = display(exhausted: false)
        #expect(pending.isRetryingAutomatically)
        #expect(pending.setupAssistantOutcome == .inProgress)
        #expect(!display(exhausted: false, ineligible: true).isRetryingAutomatically)
    }

    @Test func itemFailuresStillDecideRetryForAFinishedRun() {
        let noFailures = ProvisioningDisplay(phase: .completedWithErrors, retriesExhausted: true)
        #expect(!noFailures.canRetry)
        let failed = ProvisioningDisplay(
            phase: .completedWithErrors,
            rows: [.init(id: "a", title: "A", kind: .script, outcome: .failed, status: .failed)],
            retriesExhausted: true
        )
        #expect(failed.canRetry)
    }

    // MARK: - Spacing

    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func record(failedAt offset: TimeInterval, after state: DeviceState?) -> PreflightOutcomeRecording.Changes {
        PreflightOutcomeRecording.changes(
            failed: true, dryRun: false, consoleIsSetupAssistant: true,
            deviceState: state, session: SetupAssistantSession(),
            now: start.addingTimeInterval(offset)
        )
    }

    @Test func failuresLessThanThirtySecondsApartCountOnce() throws {
        let first = try #require(record(failedAt: 0, after: nil).deviceState)
        #expect(first.preflightFailures == 1)
        #expect(first.lastPreflightFailureAt == start)

        // launchd restarts the daemon about every ten seconds.
        for offset in [10.0, 20.0, 29.0] {
            let soon = record(failedAt: offset, after: first)
            #expect(soon.deviceState == nil, "not counted at \(offset) s")
            #expect(soon.failureNotCounted)
        }

        let second = try #require(record(failedAt: 30, after: first).deviceState)
        #expect(second.preflightFailures == 2)
        let third = try #require(record(failedAt: 61, after: second).deviceState)
        #expect(third.preflightFailures == ProvisioningEngine.maxAutomaticAttempts)
    }

    @Test func aPassClearsTheCountAndTheTime() throws {
        let failed = DeviceState(preflightFailures: 2, lastPreflightFailureAt: start)
        let passed = try #require(PreflightOutcomeRecording.changes(
            failed: false, dryRun: false, consoleIsSetupAssistant: false,
            deviceState: failed, session: SetupAssistantSession(), now: start
        ).deviceState)
        #expect(passed.preflightFailures == 0)
        #expect(passed.lastPreflightFailureAt == nil)
    }

    /// Files written before 1.4.0 (60) have no failure time; their next
    /// failure counts.
    @Test func olderStateWithoutATimeCountsTheNextFailure() throws {
        let older = DeviceState(preflightFailures: 1)
        let next = try #require(record(failedAt: 1, after: older).deviceState)
        #expect(next.preflightFailures == 2)
    }

    @Test func theFailureTimeSurvivesSaving() throws {
        let store = StateStore(rootDirectory: FileManager.default.temporaryDirectory
            .appending(path: "preflight-spacing-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: store.rootDirectory) }
        try store.saveDeviceState(DeviceState(preflightFailures: 1, lastPreflightFailureAt: start))
        #expect(try store.loadDeviceState()?.lastPreflightFailureAt == start)
    }
}
