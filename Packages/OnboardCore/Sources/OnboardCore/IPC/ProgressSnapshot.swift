import Foundation

/// Provisioning progress, served over XPC and written to `progress.json`
/// (root-owned, world-readable) for UIs that start while the daemon is not
/// running.
public struct ProgressSnapshot: Codable, Equatable, Sendable {
    public enum EngineState: String, Codable, Sendable {
        case waitingForConfig
        case preflight
        case running
        case completed
        case completedWithErrors
        case preflightFailed
    }

    public struct Item: Codable, Equatable, Sendable {
        public let id: String
        public let outcome: ItemOutcome
        public let status: StatusKind
        /// Counts, e.g. Dock "added" and "skipped".
        public let detail: [String: Int]
        /// Text from a script's `status:` line.
        public let statusText: String?
        /// Attempts in the current round; 0 before the first. Retry failed
        /// items starts a new round at 1.
        public let attempts: Int

        public init(
            id: String,
            outcome: ItemOutcome,
            status: StatusKind,
            detail: [String: Int] = [:],
            statusText: String? = nil,
            attempts: Int = 0
        ) {
            self.id = id
            self.outcome = outcome
            self.status = status
            self.detail = detail
            self.statusText = statusText
            self.attempts = attempts
        }

        /// Tolerates a missing `attempts` key.
        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(String.self, forKey: .id)
            outcome = try container.decode(ItemOutcome.self, forKey: .outcome)
            status = try container.decode(StatusKind.self, forKey: .status)
            detail = try container.decodeIfPresent([String: Int].self, forKey: .detail) ?? [:]
            statusText = try container.decodeIfPresent(String.self, forKey: .statusText)
            attempts = try container.decodeIfPresent(Int.self, forKey: .attempts) ?? 0
        }
    }

    public let engineState: EngineState
    /// In configuration order.
    public let items: [Item]
    public let updatedAt: Date
    /// When the run started. Absent in older files.
    public let startedAt: Date?
    /// `requireADE` is set and the Mac was not enrolled through ADE. Separate
    /// from `engineState`: unlike other preflight failures, it also rules out
    /// onboarding.
    public let ineligible: Bool
    /// A failed run with no automatic attempt left: only Retry failed items
    /// changes the result. Over Setup Assistant this is when the window
    /// offers Continue anyway.
    public let retriesExhausted: Bool
    /// The required addresses the last preflight could not reach, so the
    /// window can say why setup cannot start. Empty otherwise, and in
    /// files from older versions.
    public let unreachableURLs: [String]

    public init(
        engineState: EngineState,
        items: [Item],
        updatedAt: Date = .now,
        startedAt: Date? = nil,
        ineligible: Bool = false,
        retriesExhausted: Bool = false,
        unreachableURLs: [String] = []
    ) {
        self.engineState = engineState
        self.items = items
        self.updatedAt = updatedAt
        self.startedAt = startedAt
        self.ineligible = ineligible
        self.retriesExhausted = retriesExhausted
        self.unreachableURLs = unreachableURLs
    }

    /// Tolerates missing `ineligible` and `retriesExhausted` keys.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        engineState = try container.decode(EngineState.self, forKey: .engineState)
        items = try container.decodeIfPresent([Item].self, forKey: .items) ?? []
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        startedAt = try container.decodeIfPresent(Date.self, forKey: .startedAt)
        ineligible = try container.decodeIfPresent(Bool.self, forKey: .ineligible) ?? false
        retriesExhausted = try container.decodeIfPresent(Bool.self, forKey: .retriesExhausted) ?? false
        unreachableURLs = try container.decodeIfPresent([String].self, forKey: .unreachableURLs) ?? []
    }

    /// A snapshot for `itemIDs`, in order, with the existing records.
    public static func make(
        engineState: EngineState,
        itemIDs: [String],
        records: [String: ItemRecord],
        statusTexts: [String: String] = [:],
        updatedAt: Date = .now,
        startedAt: Date? = nil,
        ineligible: Bool = false,
        retriesExhausted: Bool = false,
        unreachableURLs: [String] = []
    ) -> ProgressSnapshot {
        ProgressSnapshot(
            engineState: engineState,
            items: itemIDs.map { id in
                let record = records[id]
                return Item(
                    id: id,
                    outcome: record?.outcome ?? .pending,
                    status: record?.status ?? .waiting,
                    detail: record?.detail ?? [:],
                    statusText: statusTexts[id],
                    attempts: record?.attempts ?? 0
                )
            },
            updatedAt: updatedAt,
            startedAt: startedAt,
            ineligible: ineligible,
            retriesExhausted: retriesExhausted,
            unreachableURLs: unreachableURLs
        )
    }

    public var completedCount: Int {
        items.filter { $0.outcome == .success || $0.outcome == .skipped }.count
    }

    public var failedCount: Int {
        items.filter { $0.outcome == .failed }.count
    }

    // MARK: - File mirror

    public func write(to url: URL) {
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(self)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: url, options: .atomic)
            // World-readable, for the user-session UI.
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        } catch {
            OnboardLog.daemon.error("progress.json write failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    public static func read(from url: URL) -> ProgressSnapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(ProgressSnapshot.self, from: data)
    }
}
