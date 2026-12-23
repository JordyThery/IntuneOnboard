import OnboardCore
import SwiftUI

/// Polls a `ProgressProviding` source every second and publishes the merged
/// display. Polling means a UI that starts late is correct from its first update.
@MainActor
@Observable
public final class ProvisioningViewModel {
    public private(set) var display: ProvisioningDisplay
    /// While the retry request is with the daemon.
    public private(set) var isRetrying = false
    /// From a press of Retry failed items until the result has settled
    /// again: the automatic attempts that follow belong to the same round.
    public private(set) var isRetryRoundActive = false

    /// Retry failed items is disabled, and presses are ignored, while a
    /// round runs: one the user started, or the daemon's own automatic
    /// attempts.
    public var isRetryInProgress: Bool {
        isRetrying || isRetryRoundActive || display.isRetryingAutomatically
    }

    private let source: any ProgressProviding
    private let loadConfiguration: @Sendable () -> Configuration?
    private let deviceInfo: DeviceInfo
    private var configuration: Configuration?
    private var pollTask: Task<Void, Never>?
    private var pollInterval: Duration = .seconds(1)
    /// The last snapshot read and when it last changed, for the watchdog.
    private var lastSnapshot: ProgressSnapshot?
    private var unchangedSince: Date = .now
    private let now: @Sendable () -> Date

    public init(
        source: any ProgressProviding,
        loadConfiguration: @escaping @Sendable () -> Configuration? = { try? ConfigLoader.load() },
        deviceInfo: DeviceInfo = .current(),
        now: @escaping @Sendable () -> Date = { .now }
    ) {
        self.now = now
        self.unchangedSince = now()
        self.source = source
        self.loadConfiguration = loadConfiguration
        self.deviceInfo = deviceInfo
        self.display = ProvisioningDisplay(phase: .connecting)
    }

    /// Consecutive settled readings before polling stops. The first
    /// reading can come from `progress.json` before a newly started daemon
    /// has published, so one is not enough.
    private static let finishedReadingsBeforeStopping = 5

    /// Polls until the run has settled, then stops. Each poll can start the
    /// daemon, which is how a failed run is retried automatically, so a
    /// failure with attempts left keeps polling. Retry restarts it.
    public func start(pollInterval: Duration = .seconds(1)) {
        guard pollTask == nil else { return }
        self.pollInterval = pollInterval
        pollTask = Task { [weak self] in
            var finishedReadings = 0
            while !Task.isCancelled {
                await self?.refresh()
                guard let self else { break }
                finishedReadings = self.display.isSettled ? finishedReadings + 1 : 0
                if finishedReadings >= Self.finishedReadingsBeforeStopping { break }
                try? await Task.sleep(for: pollInterval)
            }
            self?.clearPollTask()
        }
    }

    /// Held while the loop runs, so `start` can restart a stopped loop.
    private func clearPollTask() {
        pollTask = nil
    }

    public func stop() {
        pollTask?.cancel()
        pollTask = nil
    }

    /// Called before ⌃⌥⌘Q quits, so the daemon stops relaunching the window.
    public func prepareForForcedExit() async {
        await source.requestUISuppression()
    }

    /// Continue anyway over Setup Assistant: reports the failed items to
    /// the daemon, which logs them and stops relaunching the window.
    public func recordContinueAnyway() async {
        let failed = display.failedItemIDs
        let none = display.isStalled ? "none (the run had stopped making progress)" : "none (preflight)"
        OnboardLog.app.notice("Continue anyway over Setup Assistant — failed items: \(failed.isEmpty ? none : failed.joined(separator: ", "), privacy: .public)")
        await source.recordContinueAnyway(failedItemIDs: failed)
    }

    /// The window over Setup Assistant shows the result and closes by
    /// itself shortly. Stops polling, since a poll can start the daemon
    /// again, and tells the daemon not to launch the window again during
    /// Setup Assistant. The daemon stays up until `…Closed` arrives.
    public func recordSetupAssistantWindowClosing() async {
        stop()
        await source.recordSetupAssistantWindowClosing()
    }

    /// The window has closed; the daemon logs it and may exit.
    public func recordSetupAssistantWindowClosed() async {
        await source.recordSetupAssistantWindowClosed()
    }

    public func retry() async {
        guard !isRetryInProgress else { return }
        isRetrying = true
        isRetryRoundActive = true
        // The daemon may just be starting and not yet accept a retry; ask
        // again shortly. It rejects requests it is not ready for, so this
        // cannot start two runs.
        var started = await source.requestRetry()
        if !started {
            try? await Task.sleep(for: .milliseconds(750))
            started = await source.requestRetry()
        }
        isRetrying = false
        if !started { isRetryRoundActive = false }
        await refresh()
        // A new run started; resume polling.
        start(pollInterval: pollInterval)
    }

    private func refresh() async {
        // The profile can arrive after the UI starts; retry until it parses.
        if configuration == nil {
            configuration = loadConfiguration()
        }
        let snapshot = await source.currentSnapshot()
        if snapshot != lastSnapshot {
            lastSnapshot = snapshot
            unchangedSince = now()
        }
        let made = ProvisioningDisplay.make(configuration: configuration, snapshot: snapshot, deviceInfo: deviceInfo)
        let stalled = ProvisioningWatchdog.isStalled(made, unchangedSince: unchangedSince, now: now())
        if stalled != display.isStalled, stalled {
            OnboardLog.app.notice("no progress for \(Int(self.now().timeIntervalSince(self.unchangedSince))) s in \(made.phase.rawValue, privacy: .public) — offering Continue anyway")
        }
        display = made.stalled(stalled)
        // The round ends once the daemon will not retry by itself any more.
        if isRetryRoundActive, !isRetrying, display.isSettled {
            isRetryRoundActive = false
        }
    }
}
