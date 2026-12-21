import Foundation

/// Where the daemon records a preflight result.
///
/// A real run counts consecutive failures in `device.json`, and a pass
/// resets the count. A dry run writes no device state: its failures must not
/// count toward a real run's limit, nor keep `existingMacs` from applying.
/// Over Setup Assistant it records its first failure in the session, so a
/// daemon restart reports that failure instead of running preflight again.
///
/// Failures are counted at least `minimumSpacing` apart. The window polls
/// every second and launchd restarts the daemon about every ten seconds,
/// so without spacing all three attempts could be used up in half a minute,
/// for example right after a restart, before the network is up.
public enum PreflightOutcomeRecording {
    /// The shortest time between two counted failures.
    public static let minimumSpacing: TimeInterval = 30

    public struct Changes: Equatable, Sendable {
        /// The device state to save; nil leaves `device.json` alone.
        public var deviceState: DeviceState?
        /// The session to save; nil leaves it alone.
        public var session: SetupAssistantSession?
        /// A failure within `minimumSpacing` of the last counted one: it
        /// does not count toward the limit.
        public var failureNotCounted: Bool

        public init(
            deviceState: DeviceState? = nil,
            session: SetupAssistantSession? = nil,
            failureNotCounted: Bool = false
        ) {
            self.deviceState = deviceState
            self.session = session
            self.failureNotCounted = failureNotCounted
        }
    }

    public static func changes(
        failed: Bool,
        dryRun: Bool,
        consoleIsSetupAssistant: Bool,
        deviceState: DeviceState?,
        session: SetupAssistantSession,
        userRequested: Bool = false,
        unreachableURLs: [String] = [],
        now: Date = .now
    ) -> Changes {
        if dryRun {
            guard failed, consoleIsSetupAssistant, session.dryRunPreflightFailedAt == nil else {
                return Changes()
            }
            var updated = session
            updated.dryRunPreflightFailedAt = now
            return Changes(session: updated)
        }
        var state = deviceState ?? DeviceState()
        guard failed else {
            guard state.preflightFailures != 0 || state.lastPreflightFailureAt != nil
                    || !state.preflightUnreachableURLs.isEmpty
            else { return Changes() }
            state.preflightFailures = 0
            state.lastPreflightFailureAt = nil
            state.preflightUnreachableURLs = []
            return Changes(deviceState: state)
        }
        // Retry failed items is one attempt the user asked for. When it
        // fails, the window shows that result at once, with Retry again,
        // instead of a new round of automatic attempts.
        if userRequested {
            state.preflightFailures = max(state.preflightFailures, ProvisioningEngine.maxAutomaticAttempts)
            state.lastPreflightFailureAt = now
            state.preflightUnreachableURLs = unreachableURLs
            return Changes(deviceState: state)
        }
        if state.preflightFailures > 0, let last = state.lastPreflightFailureAt,
           now.timeIntervalSince(last) < minimumSpacing {
            guard state.preflightUnreachableURLs != unreachableURLs else {
                return Changes(failureNotCounted: true)
            }
            state.preflightUnreachableURLs = unreachableURLs
            return Changes(deviceState: state, failureNotCounted: true)
        }
        state.preflightFailures += 1
        state.lastPreflightFailureAt = now
        state.preflightUnreachableURLs = unreachableURLs
        return Changes(deviceState: state)
    }
}
