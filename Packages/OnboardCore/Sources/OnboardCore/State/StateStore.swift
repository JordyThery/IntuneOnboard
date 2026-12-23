import Foundation

/// Provisioning state for the Mac, saved by the daemon.
public struct DeviceState: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var items: [String: ItemRecord]
    /// The completion marker; never cleared.
    public var completedAt: Date?
    public var lastRunAt: Date?
    /// Consecutive preflight failures; reset when preflight passes. Limited
    /// like item attempts.
    public var preflightFailures: Int
    /// When the last counted preflight failure happened. A failure less than
    /// `PreflightOutcomeRecording.minimumSpacing` later is not counted.
    public var lastPreflightFailureAt: Date?
    /// The required addresses the last failed preflight could not reach,
    /// shown in the window. Empty after a pass.
    public var preflightUnreachableURLs: [String]
    /// Marked finished by `existingMacs` without running provisioning.
    public var skippedAsExisting: Bool
    /// When `reset --device` cleared this state. Its presence keeps
    /// `existingMacs` from classifying the Mac, so the next run provisions.
    public var resetAt: Date?

    public init(
        schemaVersion: Int = 1,
        items: [String: ItemRecord] = [:],
        completedAt: Date? = nil,
        lastRunAt: Date? = nil,
        preflightFailures: Int = 0,
        skippedAsExisting: Bool = false,
        resetAt: Date? = nil,
        lastPreflightFailureAt: Date? = nil,
        preflightUnreachableURLs: [String] = []
    ) {
        self.schemaVersion = schemaVersion
        self.items = items
        self.completedAt = completedAt
        self.lastRunAt = lastRunAt
        self.preflightFailures = preflightFailures
        self.skippedAsExisting = skippedAsExisting
        self.resetAt = resetAt
        self.lastPreflightFailureAt = lastPreflightFailureAt
        self.preflightUnreachableURLs = preflightUnreachableURLs
    }

    /// Tolerates keys missing from older files, so the completion marker
    /// is never lost.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        items = try container.decodeIfPresent([String: ItemRecord].self, forKey: .items) ?? [:]
        completedAt = try container.decodeIfPresent(Date.self, forKey: .completedAt)
        lastRunAt = try container.decodeIfPresent(Date.self, forKey: .lastRunAt)
        preflightFailures = try container.decodeIfPresent(Int.self, forKey: .preflightFailures) ?? 0
        skippedAsExisting = try container.decodeIfPresent(Bool.self, forKey: .skippedAsExisting) ?? false
        resetAt = try container.decodeIfPresent(Date.self, forKey: .resetAt)
        lastPreflightFailureAt = try container.decodeIfPresent(Date.self, forKey: .lastPreflightFailureAt)
        preflightUnreachableURLs = try container.decodeIfPresent([String].self, forKey: .preflightUnreachableURLs) ?? []
    }
}

/// Onboarding state for one user.
public struct UserState: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var items: [String: ItemRecord]
    public var completedAt: Date?
    /// SHA-256 of the applied wallpaper.
    public var appliedWallpaperSHA256: String?
    /// Start time (`DeviceState.lastRunAt`) of the failed provisioning run
    /// this user dismissed. The failure is shown again only for a later run.
    public var dismissedProvisioningRunAt: Date?
    /// Optional steps the user moved past without finishing them. They
    /// count as gone through for the completion marker.
    public var skippedStepIDs: [String]

    public init(
        schemaVersion: Int = 1,
        items: [String: ItemRecord] = [:],
        completedAt: Date? = nil,
        appliedWallpaperSHA256: String? = nil,
        dismissedProvisioningRunAt: Date? = nil,
        skippedStepIDs: [String] = []
    ) {
        self.schemaVersion = schemaVersion
        self.items = items
        self.completedAt = completedAt
        self.appliedWallpaperSHA256 = appliedWallpaperSHA256
        self.dismissedProvisioningRunAt = dismissedProvisioningRunAt
        self.skippedStepIDs = skippedStepIDs
    }

    /// Tolerates keys missing from older files.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        items = try container.decodeIfPresent([String: ItemRecord].self, forKey: .items) ?? [:]
        completedAt = try container.decodeIfPresent(Date.self, forKey: .completedAt)
        appliedWallpaperSHA256 = try container.decodeIfPresent(String.self, forKey: .appliedWallpaperSHA256)
        dismissedProvisioningRunAt = try container.decodeIfPresent(Date.self, forKey: .dismissedProvisioningRunAt)
        skippedStepIDs = try container.decodeIfPresent([String].self, forKey: .skippedStepIDs) ?? []
    }
}

/// What happened over Setup Assistant, kept across daemon restarts. A
/// separate file, because a dry run never writes `device.json`. Removed by
/// `reset --device` with the rest of the device state.
public struct SetupAssistantSession: Codable, Equatable, Sendable {
    /// The window was shown and has closed: on its own, with Continue
    /// anyway, or with ⌃⌥⌘Q. It is not launched again during Setup Assistant.
    public var windowClosedAt: Date?
    /// The window reported that it shows the result and closes in five
    /// seconds. From then on it is not launched again during Setup
    /// Assistant; `windowClosedAt` follows once it has closed.
    public var windowClosingAt: Date?
    /// A dry run's preflight failed during Setup Assistant. It is not run
    /// again automatically until a user has logged in.
    public var dryRunPreflightFailedAt: Date?
    /// The ten-minute wait for a configuration ran out during Setup
    /// Assistant. A later daemon start there reports that at once instead
    /// of waiting again, so Continue anyway stays on screen.
    public var configWaitExpiredAt: Date?

    public init(
        windowClosedAt: Date? = nil,
        dryRunPreflightFailedAt: Date? = nil,
        windowClosingAt: Date? = nil,
        configWaitExpiredAt: Date? = nil
    ) {
        self.windowClosedAt = windowClosedAt
        self.dryRunPreflightFailedAt = dryRunPreflightFailedAt
        self.windowClosingAt = windowClosingAt
        self.configWaitExpiredAt = configWaitExpiredAt
    }

    /// Whether a daemon start without a configuration reports the expired
    /// wait instead of waiting again. Only during Setup Assistant: at login
    /// the daemon waits again.
    public func skipsConfigWait(consoleIsSetupAssistant: Bool) -> Bool {
        consoleIsSetupAssistant && configWaitExpiredAt != nil
    }

    /// Whether the daemon may launch the window into Setup Assistant.
    public var mayLaunchWindow: Bool {
        windowClosedAt == nil && windowClosingAt == nil
    }

    /// "Closing" was reported: the time is kept, and `windowClosedAt` is
    /// left for the actual close.
    public mutating func recordClosing(at date: Date = .now) {
        if windowClosingAt == nil { windowClosingAt = date }
    }

    /// The window has closed (or was dismissed with Continue anyway or
    /// ⌃⌥⌘Q). The first close counts.
    public mutating func recordClosed(at date: Date = .now) {
        if windowClosedAt == nil { windowClosedAt = date }
    }

    /// Whether a new daemon start reports the dry run's earlier preflight
    /// failure instead of running preflight again. Only during Setup
    /// Assistant: at login a dry run checks again.
    public func skipsDryRunPreflight(dryRun: Bool, consoleIsSetupAssistant: Bool) -> Bool {
        dryRun && consoleIsSetupAssistant && dryRunPreflightFailedAt != nil
    }
}

/// Reads and writes state files atomically.
///
///     /Library/Application Support/IntuneOnboard/
///         state/device.json
///         progress.json              (world-readable)
///     ~/Library/Application Support/IntuneOnboard/
///         state/user.json
public struct StateStore: Sendable {
    public let rootDirectory: URL

    public static let deviceDefaultDirectory = URL(filePath: "/Library/Application Support/IntuneOnboard")

    public init(rootDirectory: URL = StateStore.deviceDefaultDirectory) {
        self.rootDirectory = rootDirectory
    }

    public static func forCurrentUser() -> StateStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return StateStore(rootDirectory: base.appending(path: "IntuneOnboard"))
    }

    /// The store in a named user's home directory, for callers running as
    /// root. nil when the account has no home directory.
    public static func forUser(named name: String) -> StateStore? {
        guard let home = NSHomeDirectoryForUser(name) else { return nil }
        return StateStore(
            rootDirectory: URL(filePath: home)
                .appending(path: "Library/Application Support/IntuneOnboard")
        )
    }

    public var stateDirectory: URL { rootDirectory.appending(path: "state") }
    public var progressFileURL: URL { rootDirectory.appending(path: "progress.json") }
    public var deviceStateURL: URL { stateDirectory.appending(path: "device.json") }
    public var setupAssistantSessionURL: URL { stateDirectory.appending(path: "setup-assistant.json") }

    public func userStateURL() -> URL {
        stateDirectory.appending(path: "user.json")
    }

    // MARK: - Load / save

    public func loadDeviceState() throws -> DeviceState? {
        try load(DeviceState.self, from: deviceStateURL)
    }

    /// What the daemon knows about this Mac before it decides anything.
    public enum DeviceStateCheck: Equatable, Sendable {
        /// No device state: a Mac never provisioned (or reset).
        case absent
        case readable(DeviceState)
        /// `device.json` does not decode, now or at an earlier start (the
        /// moved-aside `device.json.corrupt` is still there). Whether the
        /// Mac finished is unknown, so nothing may run or be classified
        /// until an administrator restores the file or runs `reset --device`.
        case unreadable
    }

    public var corruptDeviceStateURL: URL {
        stateDirectory.appending(path: "device.json.corrupt")
    }

    public func checkDeviceState() -> DeviceStateCheck {
        do {
            if let state = try loadDeviceState() { return .readable(state) }
        } catch {
            return .unreadable
        }
        return FileManager.default.fileExists(atPath: corruptDeviceStateURL.path) ? .unreadable : .absent
    }

    public func saveDeviceState(_ state: DeviceState) throws {
        try save(state, to: deviceStateURL)
    }

    public func loadSetupAssistantSession() throws -> SetupAssistantSession? {
        try load(SetupAssistantSession.self, from: setupAssistantSessionURL)
    }

    public func saveSetupAssistantSession(_ session: SetupAssistantSession) throws {
        try save(session, to: setupAssistantSessionURL)
    }

    public func loadUserState() throws -> UserState? {
        try load(UserState.self, from: userStateURL())
    }

    /// Decodes a user state read elsewhere (`UserHomeFile`), without
    /// moving a damaged file aside. nil when it does not decode.
    public static func decodeUserState(_ data: Data) -> UserState? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(UserState.self, from: data)
    }

    public func saveUserState(_ state: UserState) throws {
        try save(state, to: userStateURL())
    }

    public func reset() throws {
        if FileManager.default.fileExists(atPath: rootDirectory.path) {
            try FileManager.default.removeItem(at: rootDirectory)
        }
    }

    /// `reset --device`: removes the device state and progress, then leaves
    /// a state that records the reset and has no completion marker. A Mac
    /// with any device state is never classified by `existingMacs`, so the
    /// next run provisions again. Other folders under the root, such as the
    /// downloaded wallpapers a user's desktop picture may point at, stay.
    public func resetDevice(at date: Date = .now) throws {
        let fileManager = FileManager.default
        for url in [stateDirectory, progressFileURL] where fileManager.fileExists(atPath: url.path) {
            try fileManager.removeItem(at: url)
        }
        try saveDeviceState(DeviceState(resetAt: date))
    }

    // MARK: - Implementation

    private func load<T: Decodable>(_ type: T.Type, from url: URL) throws -> T? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(type, from: data)
        } catch {
            // Move the unreadable file aside and log it, rather than letting
            // callers treat it as absent: for device.json that would discard
            // the completion marker.
            let quarantined = url.deletingLastPathComponent()
                .appending(path: url.lastPathComponent + ".corrupt")
            try? FileManager.default.removeItem(at: quarantined)
            try? FileManager.default.moveItem(at: url, to: quarantined)
            OnboardLog.daemon.error("""
            \(url.lastPathComponent, privacy: .public) exists but does not decode \
            (\(error.localizedDescription, privacy: .public)) — moved aside as \
            \(quarantined.lastPathComponent, privacy: .public)
            """)
            throw error
        }
    }

    private func save<T: Encodable>(_ value: T, to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(value)

        let temporary = url.deletingLastPathComponent()
            .appending(path: ".\(url.lastPathComponent).tmp-\(UUID().uuidString)")
        try data.write(to: temporary, options: .atomic)
        _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
    }
}
