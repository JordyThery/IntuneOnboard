import Foundation
import Testing
@testable import OnboardCore
@testable import OnboardUI

/// Retry failed items at login: disabled while a round runs, presses during
/// a round are ignored, and the button shows the attempt in progress.
@Suite @MainActor struct RetryRoundTests {
    /// Serves scripted snapshots and counts retry requests. A retry moves
    /// the script to its next phase, like a daemon starting a new round.
    private actor ScriptedSource: ProgressProviding {
        private var current: ProgressSnapshot
        private var afterRetry: ProgressSnapshot?
        private(set) var retryRequests = 0
        private let retryDelay: Duration

        init(_ initial: ProgressSnapshot, afterRetry: ProgressSnapshot? = nil, retryDelay: Duration = .zero) {
            current = initial
            self.afterRetry = afterRetry
            self.retryDelay = retryDelay
        }

        func currentSnapshot() async -> ProgressSnapshot? { current }

        func requestRetry() async -> Bool {
            retryRequests += 1
            try? await Task.sleep(for: retryDelay)
            if let afterRetry { current = afterRetry }
            return true
        }

        func set(_ snapshot: ProgressSnapshot) { current = snapshot }
    }

    private static func failed(attempts: Int, exhausted: Bool) -> ProgressSnapshot {
        ProgressSnapshot(
            engineState: .completedWithErrors,
            items: [
                .init(id: "good", outcome: .success, status: .done, attempts: 1),
                .init(id: "bad", outcome: .failed, status: .failed, attempts: attempts),
            ],
            retriesExhausted: exhausted
        )
    }

    private nonisolated static let configuration = Configuration(provisioning: .init(items: [
        ProvisioningItem(id: "good", kind: .wait(seconds: 1, message: nil)),
        ProvisioningItem(id: "bad", kind: .installomator(label: "nope", options: [])),
    ]))

    private func model(_ source: ScriptedSource) async -> ProvisioningViewModel {
        let model = ProvisioningViewModel(
            source: source,
            loadConfiguration: { Self.configuration },
            deviceInfo: DeviceInfo(computerName: "Mac", modelIdentifier: "Mac15,13", serialNumber: "C02ABC123DEF", osVersion: "26")
        )
        model.start(pollInterval: .milliseconds(10))
        for _ in 0..<100 where model.display.phase == .connecting {
            try? await Task.sleep(for: .milliseconds(10))
        }
        return model
    }

    // MARK: - Display

    @Test func aFailureWithAttemptsLeftIsBeingRetriedAutomatically() {
        let display = ProvisioningDisplay.make(
            configuration: Self.configuration,
            snapshot: Self.failed(attempts: 1, exhausted: false)
        )
        #expect(display.isRetryingAutomatically)
        #expect(display.attemptInProgress == 2, "between attempts, the next one is shown")
    }

    @Test func aSettledFailureIsNotBeingRetried() {
        let display = ProvisioningDisplay.make(
            configuration: Self.configuration,
            snapshot: Self.failed(attempts: 3, exhausted: true)
        )
        #expect(!display.isRetryingAutomatically)
        #expect(display.attemptInProgress == nil)
    }

    @Test func aRunningItemShowsItsOwnAttempt() {
        let display = ProvisioningDisplay.make(
            configuration: Self.configuration,
            snapshot: ProgressSnapshot(engineState: .running, items: [
                .init(id: "good", outcome: .success, status: .done, attempts: 1),
                .init(id: "bad", outcome: .running, status: .installing, attempts: 1),
            ])
        )
        #expect(display.attemptInProgress == 1)
    }

    @Test func aDryRunIsNeverBeingRetried() {
        let display = ProvisioningDisplay.make(
            configuration: Configuration(dryRun: true, provisioning: Self.configuration.provisioning),
            snapshot: Self.failed(attempts: 1, exhausted: false)
        )
        #expect(!display.isRetryingAutomatically)
    }

    // MARK: - Snapshot

    @Test func theAttemptCountTravelsWithTheSnapshot() throws {
        let snapshot = ProgressSnapshot.make(
            engineState: .completedWithErrors,
            itemIDs: ["bad"],
            records: ["bad": ItemRecord(outcome: .failed, status: .failed, attempts: 2)]
        )
        #expect(snapshot.items[0].attempts == 2)

        let data = try #require(OnboardServiceCoding.encode(snapshot))
        #expect(OnboardServiceCoding.decode(data)?.items[0].attempts == 2)
    }

    @Test func anOlderProgressFileWithoutAttemptsDecodes() throws {
        let json = #"{"engineState":"running","updatedAt":"2026-12-16T10:00:00Z","items":[{"id":"a","outcome":"running","status":"installing","detail":{}}]}"#
        let decoded = try #require(OnboardServiceCoding.decode(Data(json.utf8)))
        #expect(decoded.items[0].attempts == 0)
    }

    // MARK: - View model

    @Test func pressesWhileTheDaemonRetriesByItselfAreIgnored() async {
        let source = ScriptedSource(Self.failed(attempts: 1, exhausted: false))
        let model = await model(source)
        #expect(model.isRetryInProgress)

        await model.retry()
        #expect(await source.retryRequests == 0)
        model.stop()
    }

    /// A failure that returns within milliseconds: the round still lasts
    /// until the automatic attempts are used up, and repeated presses
    /// start nothing.
    @Test func aRoundStaysActiveUntilItSettles() async {
        let source = ScriptedSource(
            Self.failed(attempts: 3, exhausted: true),
            afterRetry: Self.failed(attempts: 1, exhausted: false)
        )
        let model = await model(source)
        #expect(!model.isRetryInProgress, "a settled failure can be retried")

        await model.retry()
        #expect(await source.retryRequests == 1)
        #expect(model.isRetryRoundActive)
        #expect(model.isRetryInProgress)
        #expect(model.display.attemptInProgress == 2)

        // Presses during the round.
        for _ in 0..<5 { await model.retry() }
        #expect(await source.retryRequests == 1)

        // The daemon's automatic attempts use up the round.
        await source.set(Self.failed(attempts: 3, exhausted: true))
        for _ in 0..<200 where model.isRetryRoundActive {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(!model.isRetryRoundActive)
        #expect(!model.isRetryInProgress)
        model.stop()
    }

    /// Two presses in quick succession, while the first request is still
    /// with the daemon, start one round.
    @Test func aSecondPressDuringTheRequestIsIgnored() async {
        let source = ScriptedSource(
            Self.failed(attempts: 3, exhausted: true),
            afterRetry: Self.failed(attempts: 1, exhausted: false),
            retryDelay: .milliseconds(100)
        )
        let model = await model(source)
        async let first: Void = model.retry()
        async let second: Void = model.retry()
        _ = await (first, second)
        #expect(await source.retryRequests == 1)
        model.stop()
    }
}
