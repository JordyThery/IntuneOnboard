import Foundation

/// A source of provisioning progress: the XPC client or the demo.
public protocol ProgressProviding: Sendable {
    /// The latest snapshot, or nil if none is available.
    func currentSnapshot() async -> ProgressSnapshot?

    /// Runs failed items again. Returns true if a run started.
    func requestRetry() async -> Bool

    /// Stops the daemon relaunching the window (⌃⌥⌘Q).
    func requestUISuppression() async

    /// Continue anyway over Setup Assistant; the daemon logs the failed items.
    func recordContinueAnyway(failedItemIDs: [String]) async

    /// The window over Setup Assistant shows the result and closes by
    /// itself shortly; the daemon does not launch it again.
    func recordSetupAssistantWindowClosing() async

    /// That window has closed.
    func recordSetupAssistantWindowClosed() async
}

public extension ProgressProviding {
    /// No-op for sources without a daemon.
    func requestUISuppression() async {}

    /// No-op for sources without a daemon.
    func recordContinueAnyway(failedItemIDs: [String]) async {}

    /// No-op for sources without a daemon.
    func recordSetupAssistantWindowClosing() async {}

    /// No-op for sources without a daemon.
    func recordSetupAssistantWindowClosed() async {}
}
