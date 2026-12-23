import Foundation
import Testing
@testable import OnboardCore
@testable import OnboardUI

/// The window over Setup Assistant reports "closing" when it starts
/// showing the result and "closed" when it goes, so `onboard.log` shows the
/// real close and the daemon stays up in between.
@Suite @MainActor struct WindowClosingReportTests {
    private actor RecordingSource: ProgressProviding {
        private(set) var calls: [String] = []
        let snapshot: ProgressSnapshot

        init(snapshot: ProgressSnapshot) { self.snapshot = snapshot }

        func currentSnapshot() async -> ProgressSnapshot? {
            calls.append("poll")
            return snapshot
        }
        func requestRetry() async -> Bool { false }
        func recordSetupAssistantWindowClosing() async { calls.append("closing") }
        func recordSetupAssistantWindowClosed() async { calls.append("closed") }
    }

    @Test func closingStopsPollingAndClosedFollowsSeparately() async throws {
        let source = RecordingSource(snapshot: ProgressSnapshot(engineState: .completed, items: []))
        let model = ProvisioningViewModel(source: source, loadConfiguration: { nil }, deviceInfo: DeviceInfo(
            computerName: "Mac", modelIdentifier: "Mac15,13", serialNumber: "C02ABC123DEF", osVersion: "macOS 27.0"
        ))
        model.start(pollInterval: .milliseconds(20))
        try await Task.sleep(for: .milliseconds(60))

        await model.recordSetupAssistantWindowClosing()
        let afterClosing = await source.calls
        #expect(afterClosing.last == "closing")

        // The five seconds: no poll may start the daemon again.
        try await Task.sleep(for: .milliseconds(100))
        #expect(await source.calls == afterClosing)

        await model.recordSetupAssistantWindowClosed()
        #expect(await source.calls.suffix(2) == ["closing", "closed"])
    }

    /// The window closes by itself after a success, after any dry-run
    /// result, and after a failure under `allowContinueOnError`.
    @Test func whichResultsCloseTheWindowByThemselves() {
        #expect(ProvisioningDisplay(phase: .completed).setupAssistantOutcome == .closesAutomatically)
        #expect(ProvisioningDisplay(phase: .preflightFailed, dryRun: true).setupAssistantOutcome == .closesAutomatically)
        #expect(ProvisioningDisplay(phase: .completedWithErrors, dryRun: true).setupAssistantOutcome == .closesAutomatically)
        #expect(ProvisioningDisplay(phase: .completedWithErrors, allowContinueOnError: true).setupAssistantOutcome == .closesAutomatically)
        #expect(ProvisioningDisplay(phase: .completedWithErrors, retriesExhausted: true).setupAssistantOutcome == .offersContinueAnyway)
    }

    /// The daemon's hold between the two reports: work that keeps the exit
    /// code, released by "closed".
    @Test func theDaemonStaysUpUntilClosed() async throws {
        let gate = ExitGate(initialExitCode: 30, grace: .milliseconds(30), pollWhileWorking: .milliseconds(5))
        await gate.beginWork() // closing
        async let code = gate.settledExitCode()
        try await Task.sleep(for: .milliseconds(150))
        let released = ContinuousClock.now
        await gate.endWorkKeepingExitCode() // closed
        #expect(await code == 30, "the closing report must not change the exit code")
        #expect(ContinuousClock.now - released >= .milliseconds(30))
    }
}

/// A daemon that stops making progress no longer holds Setup Assistant.
@Suite struct ProvisioningWatchdogTests {
    private let since = Date(timeIntervalSince1970: 1_800_000_000)

    private func running(timeout: Int) -> ProvisioningDisplay {
        ProvisioningDisplay(phase: .running, rows: [
            .init(id: "office", title: "Office", kind: .installomator, outcome: .running, status: .installing, timeout: timeout),
        ])
    }

    @Test func aRunningItemMayTakeItsTimeoutPlusTheMargin() {
        let display = running(timeout: 1800)
        #expect(!ProvisioningWatchdog.isStalled(display, unchangedSince: since, now: since + 1800 + 119))
        #expect(ProvisioningWatchdog.isStalled(display, unchangedSince: since, now: since + 1800 + 121))
    }

    @Test func beforeItemsTheLimitCoversTheProfileWait() {
        for phase in [ProvisioningDisplay.Phase.connecting, .waitingForConfig, .preflight] {
            let display = ProvisioningDisplay(phase: phase)
            #expect(!ProvisioningWatchdog.isStalled(display, unchangedSince: since, now: since + 700))
            #expect(ProvisioningWatchdog.isStalled(display, unchangedSince: since, now: since + 721))
        }
    }

    @Test func aFinishedRunIsNeverStalled() {
        let display = ProvisioningDisplay(phase: .completedWithErrors)
        #expect(!ProvisioningWatchdog.isStalled(display, unchangedSince: since, now: since + 100_000))
    }

    @Test func aStalledRunOffersContinueAnywayOverSetupAssistant() {
        #expect(running(timeout: 60).setupAssistantOutcome == .inProgress)
        #expect(running(timeout: 60).stalled(true).setupAssistantOutcome == .offersContinueAnyway)
    }

    /// The view model measures from the last change in the snapshot.
    @Test @MainActor func theViewModelFlagsAStallAndClearsItOnProgress() async throws {
        final class Clock: @unchecked Sendable {
            private let lock = NSLock()
            private var value = Date(timeIntervalSince1970: 1_800_000_000)
            var now: Date { lock.withLock { value } }
            func advance(_ seconds: TimeInterval) { lock.withLock { value += seconds } }
        }
        actor Source: ProgressProviding {
            var snapshot = ProgressSnapshot(engineState: .preflight, items: [])
            func set(_ new: ProgressSnapshot) { snapshot = new }
            func currentSnapshot() async -> ProgressSnapshot? { snapshot }
            func requestRetry() async -> Bool { false }
        }
        let clock = Clock()
        let source = Source()
        let model = ProvisioningViewModel(
            source: source, loadConfiguration: { nil },
            deviceInfo: DeviceInfo(computerName: "Mac", modelIdentifier: "Mac15,13", serialNumber: "C02ABC123DEF", osVersion: "macOS 27.0"),
            now: { clock.now }
        )
        func until(_ condition: () -> Bool) async {
            for _ in 0..<300 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
        }
        model.start(pollInterval: .milliseconds(10))
        await until { model.display.phase == .preflight }
        #expect(!model.display.isStalled)

        clock.advance(ProvisioningWatchdog.beforeItemsLimit + 1)
        await until { model.display.isStalled }
        #expect(model.display.isStalled)

        await source.set(ProgressSnapshot(engineState: .waitingForConfig, items: []))
        await until { !model.display.isStalled }
        #expect(!model.display.isStalled, "new progress clears the stall")
        model.stop()
    }
}
