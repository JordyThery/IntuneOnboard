import Foundation
import OnboardCore

/// The result of a launch command.
enum LaunchOutcome: Equatable, Sendable {
    /// The command finished successfully.
    case launched
    /// The command failed; `reason` is its error output or the spawn error.
    case failed(reason: String)
}

/// Launches the UI into a user session.
@MainActor
protocol AppLaunching {
    /// Runs the launch command and waits for it to finish.
    func launchApp(uid: uid_t) -> LaunchOutcome
}
