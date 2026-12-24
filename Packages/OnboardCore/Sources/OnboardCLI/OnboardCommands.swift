import ArgumentParser
import Foundation
import OnboardCore

/// `onboardd` subcommands other than `run`, which is in the daemon target.
public enum OnboardCommands {
    public static func run(arguments: [String]) -> Never {
        Root.main(arguments)
        // Unreachable: main() exits. Satisfies the Never return type.
        exit(0)
    }

    struct Root: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "onboardd",
            abstract: "Intune Onboard daemon and management CLI.",
            subcommands: [ValidateConfig.self, Status.self, Reset.self],
            defaultSubcommand: nil
        )
    }
}

// MARK: - validate-config

struct ValidateConfig: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "validate-config",
        abstract: "Load and validate the configuration, printing every problem."
    )

    @Option(name: .customLong("path"), help: "Validate this plist instead of the managed preferences (must be root-owned).")
    var path: String?

    func run() throws {
        do {
            let configuration = try ConfigLoader.load(overridePath: path, fileChecks: .live)
            Self.report(for: configuration).forEach { print($0) }
        } catch let error as ConfigLoadError {
            print(error.description)
            throw ArgumentParser.ExitCode(1)
        }
    }
}

extension ValidateConfig {
    static let validatingDocs =
        "https://github.com/JordyThery/IntuneOnboard/blob/main/Docs/Configuration.md#validating"

    /// The lines printed for a configuration that loaded. Nothing here is an
    /// error: the exit code stays 0.
    static func report(for configuration: Configuration) -> [String] {
        let provisioningCount = configuration.provisioning?.items.count ?? 0
        let onboardingCount = configuration.onboarding?.items.count ?? 0
        var lines = ["OK — schemaVersion \(configuration.schemaVersion), \(provisioningCount) provisioning item(s), \(onboardingCount) onboarding item(s)"]
        lines += configuration.warnings.map { "warning: \($0)" }
        if provisioningCount == 0, onboardingCount == 0 {
            lines.append("warning: nothing is configured — the file has no provisioning and no onboarding items")
        }
        if configuration.isWholeProfile {
            lines.append("warning: this looks like a whole .mobileconfig (it has a top-level PayloadContent); extract the inner \(ServiceIdentity.preferencesDomain) payload and validate that — see \(validatingDocs)")
        }
        return lines
    }
}

// MARK: - status

struct Status: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Summarize both stages (usable as an Intune custom attribute)."
    )

    @Flag(name: .customLong("json"), help: "Emit JSON instead of a single line.")
    var json = false

    func run() throws {
        let store = StateStore()
        let device = try? store.loadDeviceState()
        let onboarding = Self.consoleUserOnboarding()

        let ineligible = EnrollmentCheck.isIneligible(configuration: try? ConfigLoader.load())

        if json {
            try printJSON(device: device, onboarding: onboarding, store: store)
        } else {
            print(Self.singleLine(device: device, onboarding: onboarding, ineligible: ineligible))
        }
    }

    /// The console user's onboarding state; nil when no user is logged in
    /// (for example during Setup Assistant).
    /// Read without following symbolic links and without moving a damaged
    /// file aside: this runs as root inside the user's home folder.
    static func consoleUserOnboarding() -> (user: String, state: UserState?)? {
        guard let console = ConsoleUser.current(), console.isRealUser else { return nil }
        guard let file = UserHomeFile.userState(of: console.name) else { return nil }
        return (console.name, file.read().data.flatMap(StateStore.decodeUserState))
    }

    /// One line, as stored by an Intune custom attribute.
    static func singleLine(
        device: DeviceState?,
        onboarding: (user: String, state: UserState?)?,
        ineligible: Bool = false
    ) -> String {
        // Distinguishes an out-of-scope Mac from one not yet provisioned.
        guard !ineligible else {
            return "provisioning: not applicable (requireADE)"
        }
        return [provisioningPhrase(device), onboardingPhrase(onboarding)]
            .compactMap { $0 }
            .joined(separator: " · ")
    }

    private static func provisioningPhrase(_ device: DeviceState?) -> String {
        guard let device else { return "provisioning: not started" }
        if device.skippedAsExisting { return "provisioning: skipped (existing Mac)" }
        // Left by `reset --device` before the next run starts.
        if device.items.isEmpty, device.lastRunAt == nil, device.completedAt == nil {
            return "provisioning: not started"
        }
        let terminal = device.items.values.filter { $0.outcome.isTerminal }
        let failed = device.items.values.filter { $0.outcome == .failed }
        if device.completedAt != nil {
            return "provisioning: complete (\(terminal.count)/\(device.items.count))"
        }
        if !failed.isEmpty {
            return "provisioning: failed (\(failed.count) failed, \(terminal.count)/\(device.items.count) finished)"
        }
        return "provisioning: in progress (\(terminal.count)/\(device.items.count))"
    }

    private static func onboardingPhrase(_ onboarding: (user: String, state: UserState?)?) -> String? {
        guard let onboarding else { return "onboarding: no console user" }
        guard let state = onboarding.state else {
            return "onboarding: not started (\(onboarding.user))"
        }
        if state.completedAt != nil {
            return "onboarding: complete (\(onboarding.user))"
        }
        let done = state.items.values.filter { $0.outcome.isTerminal }.count
        return "onboarding: in progress (\(onboarding.user), \(done)/\(state.items.count))"
    }

    private func printJSON(
        device: DeviceState?,
        onboarding: (user: String, state: UserState?)?,
        store: StateStore
    ) throws {
        struct Onboarding: Encodable {
            let user: String
            let complete: Bool
            let completedAt: Date?
            let items: [String: ItemRecord]
        }
        struct Snapshot: Encodable {
            let deviceComplete: Bool
            let deviceCompletedAt: Date?
            let lastRunAt: Date?
            /// Set by `reset --device`.
            let deviceResetAt: Date?
            let items: [String: ItemRecord]
            /// Absent when no user is logged in.
            let onboarding: Onboarding?
        }
        let snapshot = Snapshot(
            deviceComplete: device?.completedAt != nil,
            deviceCompletedAt: device?.completedAt,
            lastRunAt: device?.lastRunAt,
            deviceResetAt: device?.resetAt,
            items: device?.items ?? [:],
            onboarding: onboarding.map { reported in
                Onboarding(
                    user: reported.user,
                    complete: reported.state?.completedAt != nil,
                    completedAt: reported.state?.completedAt,
                    items: reported.state?.items ?? [:]
                )
            }
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        print(String(decoding: try encoder.encode(snapshot), as: UTF8.self))
    }
}

// MARK: - reset

struct Reset: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Delete onboarding state for testing. Requires root for device state."
    )

    @Flag(name: .customLong("device"), help: "Remove the device state and marker, so provisioning runs again.")
    var device = false

    @Option(name: .customLong("user"), help: "Remove the named user's state (repeatable).")
    var users: [String] = []

    func validate() throws {
        guard device || !users.isEmpty else {
            throw ValidationError("Pass --device and/or --user <name>.")
        }
        // Account names never contain these.
        for user in users where user.contains("/") || user.contains("..") {
            throw ValidationError("Not a valid account name: \(user)")
        }
    }

    func run() throws {
        let store = StateStore()
        if device {
            guard getuid() == 0 else {
                print("reset --device must run as root")
                throw ArgumentParser.ExitCode(OnboardCore.ExitCode.notRoot.rawValue)
            }
            // Leaves a state recording the reset, so `existingMacs` cannot
            // mark the Mac complete instead of provisioning it again.
            try store.resetDevice()
            Self.recordInLog(Self.deviceResetLine)
            print(Self.deviceResetMessage)
        }
        for user in users {
            guard let file = Self.userStateFile(for: user) else {
                print("no such account: \(user)")
                continue
            }
            // Removed without following symbolic links in the user's folders.
            switch file.remove() {
            case .done:
                Self.recordInLog(Self.userResetLine(for: user))
                print("user state removed: \(user)")
            case .absent:
                print("no state for user: \(user)")
            case .refused(let reason):
                print("user state for \(user) not removed: \(reason)")
            }
        }
    }

    static let deviceResetLine = "device state reset by onboardd reset --device"

    /// The daemon is not kept running: after its run it quits, and launchd
    /// starts it again only at boot or when the app asks it for something.
    static let startCommand = "sudo launchctl kickstart -k system/\(ServiceIdentity.daemonLabel)"

    static let deviceResetMessage = """
    device state reset — provisioning runs again at the next daemon start
    (the next boot, or when the app asks the daemon for something). To start it now:
      \(startCommand)
    """

    static func userResetLine(for user: String) -> String {
        "user state for \(user) reset by onboardd reset --user"
    }

    static let defaultLogURL = URL(filePath: "/var/log/IntuneOnboard/onboard.log")

    /// Records a reset in `onboard.log` (the sink adds the time) and the
    /// unified log, so a run that starts afterwards has a visible cause.
    /// Without write access to the log, only the unified log gets the line.
    static func recordInLog(_ line: String, logURL: URL = defaultLogURL) {
        OnboardLog.daemon.notice("\(line, privacy: .public)")
        let logging = (try? ConfigLoader.load())?.logging ?? Configuration.Logging()
        RotatingFileSink(
            fileURL: logURL,
            maxFileSizeMB: logging.maxFileSizeMB,
            keepArchives: logging.keepArchives
        ).write(line)
    }

    /// The user's onboarding state in their home directory: the file the app
    /// writes and `status` reads. nil when the account has no home directory.
    static func userStateFile(for user: String) -> UserHomeFile? {
        UserHomeFile.userState(of: user)
    }
}
