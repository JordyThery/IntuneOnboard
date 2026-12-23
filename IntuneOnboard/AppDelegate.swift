import AppKit
import OnboardCore
import OnboardUI
import os

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// The agent launches the app at every login. Exits before any window
    /// appears when there is nothing to show.
    func applicationWillFinishLaunching(_ notification: Notification) {
        guard case .user = LaunchArguments.current.mode else { return }

        guard UserSessionGate.userModeMayRun(accountName: NSUserName()) else {
            OnboardLog.app.notice("user mode started for \(NSUserName(), privacy: .public) — not a user session; exiting")
            exit(EXIT_SUCCESS)
        }

        let configuration = try? ConfigLoader.load()
        let deviceState = (try? StateStore().loadDeviceState()) ?? nil
        // Checked here too: at install the agent can start before the daemon decides.
        // A dry run still shows, as it does on any completed Mac.
        if configuration?.dryRun != true, deviceState?.skippedAsExisting == true || ExistingMac.applies(
            configuration: configuration,
            deviceState: deviceState,
            setupCompletedAt: ExistingMac.setupCompletedAt()
        ) {
            ExistingMac.recordUserSkipped()
            OnboardLog.app.notice("existing Mac (existingMacs) — nothing to show in this user session")
            exit(EXIT_SUCCESS)
        }
        let deviceCompleted = deviceState?.completedAt != nil
        let outstanding = LiveOnboarding.hasOutstandingWork(configuration: configuration)
        guard !UserSessionGate.shouldPresent(
            deviceCompleted: deviceCompleted,
            hasOutstandingUserWork: outstanding,
            provisioning: ProvisioningState.news(configuration: configuration)
        ) else { return }

        if ProvisioningState.news(configuration: configuration) == .ineligible {
            OnboardLog.app.notice("this Mac is out of scope (requireADE) — nothing to show in this user session")
        } else {
            OnboardLog.app.notice("provisioning is finished — nothing to show in this user session")
        }
        exit(EXIT_SUCCESS)
    }

    /// Quit is refused in kiosk mode and under `allowQuit: false`, unless
    /// requested through `AppTermination`. A logout, restart or shutdown
    /// always goes through (over Setup Assistant: restart and shutdown), so
    /// the window never holds up the Mac. Onboarding progress is already
    /// saved, and the guide returns at the next login.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !AppTermination.isAuthorized else { return .terminateNow }
        let mode = LaunchArguments.current.mode
        let reason = Self.currentQuitReason()
        if mode.isKiosk {
            if reason.endsSession(overSetupAssistant: true) {
                OnboardLog.app.notice("\(String(describing: reason), privacy: .public) requested — letting the window over Setup Assistant close")
                return .terminateNow
            }
            OnboardLog.app.notice("termination refused in \(mode.description, privacy: .public) mode")
            return .terminateCancel
        }
        if case .user = mode, (try? ConfigLoader.load())?.onboarding?.allowQuit == false {
            if reason.endsSession(overSetupAssistant: false) {
                OnboardLog.app.notice("\(String(describing: reason), privacy: .public) requested — quitting although allowQuit is false; the guide returns at the next login")
                return .terminateNow
            }
            OnboardLog.app.notice("termination refused: the onboarding profile sets allowQuit false")
            return .terminateCancel
        }
        return .terminateNow
    }

    /// The reason in the quit Apple event being handled, if any.
    private static func currentQuitReason() -> QuitReason {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventClass == AEEventClass(kCoreEventClass),
              event.eventID == AEEventID(kAEQuitApplication)
        else { return .quit }
        let keyword = AEKeyword(kAEQuitReason)
        let descriptor = event.paramDescriptor(forKeyword: keyword)
            ?? event.attributeDescriptor(forKeyword: keyword)
        return QuitReason(quitReasonCode: descriptor?.enumCodeValue ?? descriptor?.typeCodeValue)
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }
}

/// The only way the app quits itself.
@MainActor
enum AppTermination {
    private(set) static var isAuthorized = false

    static func requestExit(reason: String) {
        isAuthorized = true
        OnboardLog.app.notice("exiting: \(reason, privacy: .public)")
        NSApp.terminate(nil)
    }
}
