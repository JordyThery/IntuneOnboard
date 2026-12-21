import Foundation

/// What the provisioning view shows, merged from the configuration (order,
/// titles, icons) and the daemon's snapshot (outcome and status).
public struct ProvisioningDisplay: Equatable, Sendable {
    /// Run state. `connecting`: no answer from the daemon and no progress file.
    public enum Phase: String, Equatable, Sendable {
        case connecting
        case waitingForConfig
        case preflight
        case running
        case completed
        case completedWithErrors
        case preflightFailed

        public init(engineState: ProgressSnapshot.EngineState) {
            switch engineState {
            case .waitingForConfig: self = .waitingForConfig
            case .preflight: self = .preflight
            case .running: self = .running
            case .completed: self = .completed
            case .completedWithErrors: self = .completedWithErrors
            case .preflightFailed: self = .preflightFailed
            }
        }

        public var isFinished: Bool {
            switch self {
            case .completed, .completedWithErrors, .preflightFailed: true
            case .connecting, .waitingForConfig, .preflight, .running: false
            }
        }
    }

    public struct Row: Equatable, Sendable, Identifiable {
        /// The item's kind, for the built-in title and icon when the profile
        /// sets none. The id is never shown.
        public enum Kind: Equatable, Sendable {
            case installomator
            case script
            case wait
            case awaitPath
            /// Only a snapshot is available, without the configuration;
            /// 1-based position in the run.
            case unknown(position: Int)

            public init(_ kind: ProvisioningItem.Kind) {
                switch kind {
                case .installomator: self = .installomator
                case .script: self = .script
                case .wait: self = .wait
                case .awaitPath: self = .awaitPath
                }
            }
        }

        public let id: String
        /// The configured title; nil when the profile sets none, and the view
        /// shows the kind's built-in title.
        public let title: String?
        public let kind: Kind
        public let subtitle: String?
        public let icon: IconSpec?
        public let outcome: ItemOutcome
        public let status: StatusKind
        /// A script's `status:` text; shown instead of the status label.
        public let statusText: String?
        public let required: Bool
        /// Attempts in the current round.
        public let attempts: Int
        /// The item's `timeout` in seconds, for the stall watchdog.
        public let timeout: Int?

        public init(
            id: String,
            title: String?,
            kind: Kind,
            subtitle: String? = nil,
            icon: IconSpec? = nil,
            outcome: ItemOutcome = .pending,
            status: StatusKind = .waiting,
            statusText: String? = nil,
            required: Bool = true,
            attempts: Int = 0,
            timeout: Int? = nil
        ) {
            self.id = id
            self.title = title
            self.kind = kind
            self.subtitle = subtitle
            self.icon = icon
            self.outcome = outcome
            self.status = status
            self.statusText = statusText
            self.required = required
            self.attempts = attempts
            self.timeout = timeout
        }
    }

    public struct Header: Equatable, Sendable {
        public let organizationName: String?
        public let logo: IconSpec?
        /// `#RRGGBB`.
        public let accentColor: String?
        /// nil uses the built-in text.
        public let title: String?
        public let message: String?
        public let supportText: String?
        public let supportURL: URL?
        /// The help button.
        public let help: Configuration.Help?

        public init(
            organizationName: String? = nil,
            logo: IconSpec? = nil,
            accentColor: String? = nil,
            title: String? = nil,
            message: String? = nil,
            supportText: String? = nil,
            supportURL: URL? = nil,
            help: Configuration.Help? = nil
        ) {
            self.organizationName = organizationName
            self.logo = logo
            self.accentColor = accentColor
            self.title = title
            self.message = message
            self.supportText = supportText
            self.supportURL = supportURL
            self.help = help
        }

        /// `supportURL` as text to read or copy, without "https://": shown,
        /// never opened, so nothing launches a browser over Setup Assistant.
        public var supportAddress: String? {
            guard let supportURL, let host = supportURL.host() else { return nil }
            var address = host + supportURL.path(percentEncoded: false)
            if let query = supportURL.query() { address += "?" + query }
            while address.hasSuffix("/") { address.removeLast() }
            return address
        }
    }

    public let phase: Phase
    public let header: Header
    /// In configuration order, without disabled items.
    public let rows: [Row]
    public let deviceInfo: DeviceInfo?
    /// `allowContinueOnError`.
    public let allowContinueOnError: Bool
    /// `dryRun`; shows a badge.
    public let dryRun: Bool
    public let updatedAt: Date?
    /// Run start, for the elapsed time in "About this Mac".
    public let startedAt: Date?
    /// A failed run that the daemon will not retry automatically.
    public let retriesExhausted: Bool
    /// `requireADE` excludes this Mac; nothing can be retried.
    public let ineligible: Bool
    /// The profile was read. Without one, a retry has nothing to run.
    public let hasConfiguration: Bool
    /// After a preflight failure: the required addresses that could not be
    /// reached.
    public let unreachableURLs: [String]
    /// Nothing has changed for longer than the run can take: see
    /// `ProvisioningWatchdog`. Set by the view model.
    public private(set) var isStalled = false

    /// A copy with the watchdog's verdict.
    public func stalled(_ stalled: Bool) -> ProvisioningDisplay {
        var copy = self
        copy.isStalled = stalled
        return copy
    }

    public init(
        phase: Phase,
        header: Header = Header(),
        rows: [Row] = [],
        deviceInfo: DeviceInfo? = nil,
        allowContinueOnError: Bool = false,
        dryRun: Bool = false,
        updatedAt: Date? = nil,
        startedAt: Date? = nil,
        retriesExhausted: Bool = false,
        ineligible: Bool = false,
        hasConfiguration: Bool = true,
        unreachableURLs: [String] = []
    ) {
        self.phase = phase
        self.header = header
        self.rows = rows
        self.deviceInfo = deviceInfo
        self.allowContinueOnError = allowContinueOnError
        self.dryRun = dryRun
        self.updatedAt = updatedAt
        self.startedAt = startedAt
        self.retriesExhausted = retriesExhausted
        self.ineligible = ineligible
        self.hasConfiguration = hasConfiguration
        self.unreachableURLs = unreachableURLs
    }

    /// Why setup cannot start, as host names: shown under the headline
    /// after a preflight failure. Empty otherwise.
    public var unreachableHosts: [String] {
        guard phase == .preflightFailed else { return [] }
        return unreachableURLs.map { URL(string: $0)?.host() ?? $0 }
    }

    // MARK: - Derived

    public var totalCount: Int { rows.count }

    public var completedCount: Int {
        rows.filter { $0.outcome == .success || $0.outcome == .skipped }.count
    }

    public var failedCount: Int {
        rows.filter { $0.outcome == .failed }.count
    }

    /// Fraction of items finished; before items exist, based on the phase.
    public var fractionComplete: Double {
        guard totalCount > 0 else { return phase == .completed ? 1 : 0 }
        return Double(completedCount) / Double(totalCount)
    }

    /// The item currently running.
    public var currentRow: Row? {
        rows.first { $0.outcome == .running }
    }

    /// Offered when a finished run has failed items, or when preflight
    /// has used its automatic attempts. Not on an ineligible Mac, in a dry
    /// run, or without a profile: a retry could not change the result.
    public var canRetry: Bool {
        if phase == .completedWithErrors { return failedCount > 0 }
        return canRetryPreflight
    }

    /// Preflight failed three times; Retry failed items checks again.
    public var canRetryPreflight: Bool {
        phase == .preflightFailed && retriesExhausted && !ineligible && !dryRun && hasConfiguration
    }

    /// Whether the result is final: a new daemon start would not change it
    /// without Retry failed items. The window stops polling once it is.
    public var isSettled: Bool {
        guard phase.isFinished else { return false }
        return phase == .completed || dryRun || retriesExhausted
    }

    /// What the window over Setup Assistant does with the result. Setup
    /// Assistant is never held for good: every finished run either closes
    /// the window or, once automatic retries are used up, offers Continue
    /// anyway.
    public enum SetupAssistantOutcome: Equatable, Sendable {
        /// Running, or retrying automatically: keep showing progress.
        case inProgress
        /// Show the result, then close.
        case closesAutomatically
        /// Show the result with Retry failed items and Continue anyway.
        case offersContinueAnyway
    }

    public var setupAssistantOutcome: SetupAssistantOutcome {
        // A stalled run never holds Setup Assistant for good.
        guard phase.isFinished else { return isStalled ? .offersContinueAnyway : .inProgress }
        if phase == .completed { return .closesAutomatically }
        // A dry run never holds Setup Assistant.
        if dryRun { return .closesAutomatically }
        if phase == .completedWithErrors, allowContinueOnError { return .closesAutomatically }
        return retriesExhausted ? .offersContinueAnyway : .inProgress
    }

    /// A failed run that the daemon is still retrying by itself: the next
    /// daemon start runs the failed items again. Retry failed items is
    /// not offered until this round has settled.
    public var isRetryingAutomatically: Bool {
        if phase == .preflightFailed { return !ineligible && hasConfiguration && !isSettled }
        return phase == .completedWithErrors && failedCount > 0 && !isSettled
    }

    /// The attempt running now, or the next automatic one while the daemon
    /// is between attempts. nil when nothing is being retried.
    public var attemptInProgress: Int? {
        if let running = rows.filter({ $0.outcome == .running }).map(\.attempts).max(), running > 0 {
            return running
        }
        guard isRetryingAutomatically else { return nil }
        return rows
            .filter { $0.outcome == .failed && $0.attempts < ProvisioningEngine.maxAutomaticAttempts }
            .map { $0.attempts + 1 }
            .min()
    }

    /// Ids of the failed items, for the log.
    public var failedItemIDs: [String] {
        rows.filter { $0.outcome == .failed }.map(\.id)
    }

    // MARK: - Merge

    /// Merges configuration and snapshot; either may be absent. Without a
    /// snapshot items are pending. Titles left out of the profile, or a missing
    /// configuration, leave `title` nil; ids are never used as titles.
    public static func make(
        configuration: Configuration?,
        snapshot: ProgressSnapshot?,
        deviceInfo: DeviceInfo? = nil,
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> ProvisioningDisplay {
        let provisioning = configuration?.provisioning
        let organization = configuration?.organization

        let header = Header(
            organizationName: organization?.name,
            logo: organization?.logo,
            accentColor: organization?.accentColor,
            title: provisioning?.title?.resolved(preferredLanguages: preferredLanguages),
            message: provisioning?.message?.resolved(preferredLanguages: preferredLanguages),
            supportText: organization?.supportText?.resolved(preferredLanguages: preferredLanguages),
            supportURL: organization?.supportURL,
            help: organization?.help
        )

        let states = Dictionary(
            (snapshot?.items ?? []).map { ($0.id, $0) },
            uniquingKeysWith: { _, last in last }
        )

        let rows: [Row]
        if let items = provisioning?.items, !items.isEmpty {
            rows = items.filter(\.enabled).map { item in
                let state = states[item.id]
                return Row(
                    id: item.id,
                    title: nonEmpty(item.title?.resolved(preferredLanguages: preferredLanguages)),
                    kind: Row.Kind(item.kind),
                    subtitle: nonEmpty(item.subtitle?.resolved(preferredLanguages: preferredLanguages)),
                    icon: item.icon,
                    outcome: state?.outcome ?? .pending,
                    status: state?.status ?? .waiting,
                    statusText: state?.statusText,
                    required: item.required,
                    attempts: state?.attempts ?? 0,
                    timeout: item.timeout
                )
            }
        } else {
            rows = (snapshot?.items ?? []).enumerated().map { index, state in
                Row(
                    id: state.id,
                    title: nil,
                    kind: .unknown(position: index + 1),
                    outcome: state.outcome,
                    status: state.status,
                    statusText: state.statusText,
                    attempts: state.attempts
                )
            }
        }

        return ProvisioningDisplay(
            phase: snapshot.map { Phase(engineState: $0.engineState) } ?? .connecting,
            header: header,
            rows: rows,
            deviceInfo: (provisioning?.showDeviceInfo ?? false) ? deviceInfo : nil,
            allowContinueOnError: provisioning?.allowContinueOnError ?? false,
            dryRun: configuration?.dryRun ?? false,
            updatedAt: snapshot?.updatedAt,
            startedAt: snapshot?.startedAt,
            retriesExhausted: snapshot?.retriesExhausted ?? false,
            ineligible: snapshot?.ineligible ?? false,
            hasConfiguration: configuration != nil,
            unreachableURLs: snapshot?.unreachableURLs ?? []
        )
    }

    /// Blank text counts as not set.
    private static func nonEmpty(_ text: String?) -> String? {
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return text
    }
}

/// Notices a daemon that has stopped making progress, so the window over
/// Setup Assistant can offer Continue anyway instead of staying forever.
///
/// Stalled means the progress has not changed for longer than the running
/// item may take (its `timeout`) plus a margin, or, before any item runs,
/// longer than the daemon waits for its profile (ten minutes) plus that
/// margin. Finished runs are never stalled.
public enum ProvisioningWatchdog {
    /// Added to every limit.
    public static let margin: TimeInterval = 120
    /// Before items run: connecting, waiting for the profile, preflight.
    public static let beforeItemsLimit: TimeInterval = 600 + margin

    /// How long the progress may stay unchanged in this state; nil when
    /// the run is finished.
    public static func limit(for display: ProvisioningDisplay) -> TimeInterval? {
        guard !display.phase.isFinished else { return nil }
        if display.phase == .running, let timeout = display.currentRow?.timeout {
            return TimeInterval(timeout) + margin
        }
        return beforeItemsLimit
    }

    public static func isStalled(
        _ display: ProvisioningDisplay,
        unchangedSince: Date,
        now: Date = .now
    ) -> Bool {
        guard let limit = limit(for: display) else { return false }
        return now.timeIntervalSince(unchangedSince) > limit
    }
}
