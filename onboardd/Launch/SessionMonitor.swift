import Foundation
import OnboardCore
import os

/// Polls the console user every two seconds, launches the UI into the Setup
/// Assistant session, and relaunches it if it exits while provisioning runs.
///
/// A launch command that fails (for example `launchctl asuser` refusing the
/// session) is tried again on the next poll, for as long as the run is
/// active. Only a launch that succeeded counts toward the relaunch limit.
@MainActor
final class SessionMonitor {
    private let launcher: any AppLaunching
    private let appExecutablePath: String
    private let isRunActive: @Sendable () async -> Bool
    /// Mirrors launch events into `onboard.log`.
    private let writeFileLog: @Sendable (String) async -> Void

    private var lastLogged: ConsoleUser?
    private var launchedSetupAssistantUI = false
    private var task: Task<Void, Never>?
    /// Caps relaunches, so the window can always be dismissed.
    private var relaunchPolicy = RelaunchPolicy()
    /// Keeps a long stretch of failed launches to one log line a minute.
    private var failureTracker = LaunchFailureTracker()

    init(
        launcher: any AppLaunching,
        appExecutablePath: String = SetupAssistantLauncher.appExecutableURL().path,
        isRunActive: @escaping @Sendable () async -> Bool,
        writeFileLog: @escaping @Sendable (String) async -> Void = { _ in }
    ) {
        self.launcher = launcher
        self.appExecutablePath = appExecutablePath
        self.isRunActive = isRunActive
        self.writeFileLog = writeFileLog
    }

    func start() {
        task = Task {
            while !Task.isCancelled {
                await poll()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func poll() async {
        let user = ConsoleUser.current()

        if user != lastLogged {
            if let user {
                OnboardLog.daemon.notice("console user: \(user.name, privacy: .public) uid=\(user.uid)")
            } else {
                OnboardLog.daemon.notice("console user: none")
            }
            lastLogged = user
        }

        guard let user, user.isSetupAssistant else { return }

        // Also gates the first launch, since each daemon instance starts with
        // `launchedSetupAssistantUI == false`.
        guard await isRunActive() else { return }

        if !launchedSetupAssistantUI {
            if failureTracker.consecutiveFailures == 0 {
                await notice("launching the provisioning UI into the Setup Assistant session (uid \(user.uid))")
            }
            launchedSetupAssistantUI = await attemptLaunch(uid: user.uid)
            return
        }

        guard relaunchPolicy.canRelaunch else { return }
        guard !AppPresence.isAppRunning(uid: user.uid, executablePath: appExecutablePath) else { return }

        if failureTracker.consecutiveFailures == 0 {
            await notice("""
            provisioning UI is gone while the run is active — relaunching \
            (\(relaunchPolicy.relaunchCount + 1)/\(relaunchPolicy.limit))
            """)
        }
        // A failed command started nothing, so there is no loop to cap.
        guard await attemptLaunch(uid: user.uid) else { return }
        relaunchPolicy.recordRelaunch()

        if relaunchPolicy.isExhausted {
            await warning("""
            relaunch limit reached — the provisioning UI will not be restored again \
            this run. Provisioning itself continues; check the log for why the app \
            keeps exiting.
            """)
        }
    }

    /// Runs the launch command and logs the outcome: the first failure, then
    /// one a minute, and the success that ends a run of failures.
    private func attemptLaunch(uid: uid_t) async -> Bool {
        switch launcher.launchApp(uid: uid) {
        case .launched:
            let failures = failureTracker.recordSuccess()
            if failures > 0 {
                await notice("provisioning UI launched after \(failures) failed attempt(s)")
            }
            return true
        case .failed(let reason):
            if failureTracker.recordFailure() {
                await error("""
                could not launch the provisioning UI (attempt \(failureTracker.consecutiveFailures)): \
                \(reason) — retrying every 2 s while the run is active
                """)
            }
            return false
        }
    }

    private func notice(_ message: String) async {
        OnboardLog.launch.notice("\(message, privacy: .public)")
        await writeFileLog(message)
    }

    private func warning(_ message: String) async {
        OnboardLog.launch.warning("\(message, privacy: .public)")
        await writeFileLog(message)
    }

    private func error(_ message: String) async {
        OnboardLog.launch.error("\(message, privacy: .public)")
        await writeFileLog(message)
    }
}
