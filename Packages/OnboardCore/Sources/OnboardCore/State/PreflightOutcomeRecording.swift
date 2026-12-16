import Foundation

/// Where the daemon records a preflight result.
///
/// A real run counts consecutive failures in `device.json`, and a pass
/// resets the count. A dry run writes no device state: its failures must not
/// count toward a real run's limit, nor keep `existingMacs` from applying.
/// Over Setup Assistant it records its first failure in the session, so a
/// daemon restart reports that failure instead of running preflight again.
public enum PreflightOutcomeRecording {
    public struct Changes: Equatable, Sendable {
        /// The device state to save; nil leaves `device.json` alone.
        public var deviceState: DeviceState?
        /// The session to save; nil leaves it alone.
        public var session: SetupAssistantSession?

        public init(deviceState: DeviceState? = nil, session: SetupAssistantSession? = nil) {
            self.deviceState = deviceState
            self.session = session
        }
    }

    public static func changes(
        failed: Bool,
        dryRun: Bool,
        consoleIsSetupAssistant: Bool,
        deviceState: DeviceState?,
        session: SetupAssistantSession,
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
        let count = failed ? state.preflightFailures + 1 : 0
        guard count != state.preflightFailures else { return Changes() }
        state.preflightFailures = count
        return Changes(deviceState: state)
    }
}
