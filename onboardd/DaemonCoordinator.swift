import Foundation
import OnboardCore
import os

/// Runs provisioning: wait for configuration, preflight, engine, marker.
/// Serves progress to the XPC service and accepts retry requests.
actor DaemonCoordinator {
    enum Phase {
        case idle
        case waitingForConfig
        case preflight
        case running
        case finished(ProvisioningEngine.Result)
    }

    private var phase: Phase = .idle
    private var configuration: Configuration?
    private var snapshot: ProgressSnapshot?
    private var uiSuppressed = false
    /// The last result was a preflight failure, so Retry failed items runs
    /// preflight and device naming again before the items.
    private var lastRunFailedPreflight = false
    /// `requireADE` excludes this Mac; Retry is refused.
    private var lastRunIneligible = false
    /// `device.json` could not be read: nothing runs and Retry is refused.
    private var deviceStateUnreadable = false
    /// Preflight failed in this daemon start. The window over Setup
    /// Assistant is still launched to show it, as before 1.4.0 (60), when
    /// the phase stayed at preflight.
    private var showsPreflightFailure = false
    /// The required addresses the last preflight in this daemon start could
    /// not reach; published so the window can say why.
    private var preflightUnreachable: [String] = []
    private let store = StateStore()

    /// Built at init so logging works immediately, and rebuilt once the
    /// profile arrives if its `logging` settings differ.
    private var fileLog: RotatingFileSink
    private var installomatorLog: RotatingFileSink
    private var sinkSettings: (maxFileSizeMB: Int, keepArchives: Int)

    init() {
        let logging = (try? ConfigLoader.load())?.logging ?? Configuration.Logging()
        sinkSettings = (logging.maxFileSizeMB, logging.keepArchives)
        fileLog = RotatingFileSink(
            fileURL: URL(filePath: "/var/log/IntuneOnboard/onboard.log"),
            maxFileSizeMB: logging.maxFileSizeMB,
            keepArchives: logging.keepArchives
        )
        installomatorLog = RotatingFileSink(
            fileURL: URL(filePath: "/var/log/IntuneOnboard/onboard-installomator.log"),
            maxFileSizeMB: logging.maxFileSizeMB,
            keepArchives: logging.keepArchives
        )
    }

    private func rebuildSinks(logging: Configuration.Logging) {
        guard (logging.maxFileSizeMB, logging.keepArchives) != sinkSettings else { return }
        sinkSettings = (logging.maxFileSizeMB, logging.keepArchives)
        fileLog = RotatingFileSink(
            fileURL: URL(filePath: "/var/log/IntuneOnboard/onboard.log"),
            maxFileSizeMB: logging.maxFileSizeMB,
            keepArchives: logging.keepArchives
        )
        installomatorLog = RotatingFileSink(
            fileURL: URL(filePath: "/var/log/IntuneOnboard/onboard-installomator.log"),
            maxFileSizeMB: logging.maxFileSizeMB,
            keepArchives: logging.keepArchives
        )
    }

    // MARK: - Main run

    /// Keeps the process alive while a retry started over XPC is running.
    private let exitGate = ExitGate(initialExitCode: ExitCode.success.rawValue)

    /// Runs provisioning; returns the exit code.
    func run() async -> Int32 {
        let exitCode = await performRun()
        await exitGate.record(exitCode: exitCode)
        return exitCode
    }

    /// The exit code, once no retry is in progress.
    func settledExitCode() async -> Int32 {
        await exitGate.settledExitCode()
    }

    /// Holds the exit while an onboarding root operation (wallpaper
    /// download, demotion) runs. On a finished Mac the daemon would
    /// otherwise exit five seconds after the call started it.
    func whileRootOperationRuns<T: Sendable>(_ work: @Sendable () async -> T) async -> T {
        await exitGate.whileWorking(work)
    }

    private func performRun() async -> Int32 {
        log("onboardd run starting")

        // Whether this Mac finished is unknown when device.json is damaged:
        // provisioning again could undo a finished Mac, and existingMacs
        // could mark a half-provisioned one complete. Stop instead.
        if store.checkDeviceState() == .unreadable {
            // Only shown: nothing is provisioned, and Retry is refused.
            configuration = try? ConfigLoader.load()
            deviceStateUnreadable = true
            log("device.json could not be read (kept as \(store.corruptDeviceStateURL.lastPathComponent)) — not provisioning. Restore the file, or run 'onboardd reset --device' to provision this Mac again.")
            phase = .finished(ProvisioningEngine.Result(markerWritten: false, failedRequiredIDs: []))
            publish(state: .preflightFailed, retriesExhausted: true)
            return ExitCode.completedWithErrors.rawValue
        }

        // A completed Mac stops here, before publishing "waiting", because
        // launchd starts the daemon again on every XPC connection.
        if isDeviceComplete() {
            // Checks the script files: a dry run goes on from here, and Retry
            // failed items runs provisioning with this configuration.
            configuration = try? ConfigLoader.load(fileChecks: .live)
            // A dry run still runs on a completed Mac; it persists nothing.
            if configuration?.dryRun != true {
                log("device marker present — nothing to do")
                if configuration != nil {
                    publish(state: .completed)
                }
                return ExitCode.success.rawValue
            }
            log("device marker present but dryRun is set — dry-running anyway")
        }

        // Nothing left to retry automatically: report the last result without
        // re-running preflight or device naming.
        // Checks the script files: this decides whether the wait below is
        // skipped and whether the last result stands, and Retry failed items
        // runs provisioning with this configuration.
        if configuration == nil { configuration = try? ConfigLoader.load(fileChecks: .live) }
        // A dry run whose preflight already failed over Setup Assistant
        // reports that result again instead of retrying, so a window that
        // starts the daemon does not get a new failure (and window) each time.
        if let configuration, setupAssistantSession().skipsDryRunPreflight(
            dryRun: configuration.dryRun,
            consoleIsSetupAssistant: ConsoleUser.current()?.isSetupAssistant == true
        ) {
            log("dry run: preflight already failed during Setup Assistant — not retrying it automatically until a user logs in")
            phase = .finished(ProvisioningEngine.Result(markerWritten: false, failedRequiredIDs: [], dryRun: true))
            let ineligible = configuration.requireADE
                ? !(await Preflight().isADEEnrolled())
                : false
            publish(state: .preflightFailed, ineligible: ineligible)
            return (ineligible ? ExitCode.notADE : .networkPreflightFailed).rawValue
        }
        if let configuration, configuration.dryRun != true {
            if let settled = settledResult(configuration) {
                log("nothing left to attempt automatically — last result stands; Retry failed items to start over")
                phase = .finished(settled)
                publish(state: .completedWithErrors, retriesExhausted: true)
                return settled.exitCode.rawValue
            }
            let failures = (try? store.loadDeviceState())?.preflightFailures ?? 0
            if failures >= ProvisioningEngine.maxAutomaticAttempts {
                preflightUnreachable = (try? store.loadDeviceState())?.preflightUnreachableURLs ?? []
                log("preflight has failed \(failures) times; not retrying automatically — Retry failed items to start over")
                phase = .finished(ProvisioningEngine.Result(markerWritten: false, failedRequiredIDs: []))
                let ineligible = configuration.requireADE
                    ? !(await Preflight().isADEEnrolled())
                    : false
                lastRunFailedPreflight = true
                lastRunIneligible = ineligible
                publish(state: .preflightFailed, ineligible: ineligible, retriesExhausted: true)
                return (ineligible ? ExitCode.notADE : .networkPreflightFailed).rawValue
            }
        }

        // 1. Configuration. The next XPC connection starts another attempt
        // after a timeout; during Setup Assistant only until the wait has
        // run out once, so the window keeps showing Continue anyway.
        let consoleIsSetupAssistant = ConsoleUser.current()?.isSetupAssistant == true
        if configuration == nil, setupAssistantSession().skipsConfigWait(consoleIsSetupAssistant: consoleIsSetupAssistant) {
            log("no configuration, and the wait for it already ran out during Setup Assistant — not waiting again until a user logs in")
            publish(state: .preflightFailed, retriesExhausted: true)
            return ExitCode.completedWithErrors.rawValue
        }
        phase = .waitingForConfig
        publish(state: .waitingForConfig)
        guard let configuration = await waitForConfiguration() else {
            log("no configuration after wait timeout; giving up")
            if ConsoleUser.current()?.isSetupAssistant == true {
                var session = setupAssistantSession()
                if session.configWaitExpiredAt == nil { session.configWaitExpiredAt = .now }
                saveSetupAssistantSession(session)
            }
            // Terminal state, so the UI stops showing "waiting". Nothing is
            // retried automatically, so the window can be dismissed.
            publish(state: .preflightFailed, retriesExhausted: true)
            return ExitCode.completedWithErrors.rawValue
        }
        self.configuration = configuration
        rebuildSinks(logging: configuration.logging)
        for warning in configuration.warnings {
            log("configuration: \(warning)")
        }

        // A Mac set up before the rollout is marked finished instead (`existingMacs`).
        if ExistingMac.applies(
            configuration: configuration,
            deviceState: (try? store.loadDeviceState()) ?? nil,
            setupCompletedAt: ExistingMac.setupCompletedAt()
        ) {
            do {
                try store.saveDeviceState(DeviceState(completedAt: .now, skippedAsExisting: true))
            } catch {
                log("existing Mac: could not write the device marker: \(error.localizedDescription)")
                publish(state: .preflightFailed)
                return ExitCode.completedWithErrors.rawValue
            }
            log("existing Mac (Setup Assistant finished before the rollout) — marked complete without provisioning")
            phase = .finished(ProvisioningEngine.Result(markerWritten: true, failedRequiredIDs: []))
            publish(state: .completed)
            return ExitCode.success.rawValue
        }

        return await runFromPreflight(configuration: configuration)
    }

    /// Preflight, device naming and the items. Used by a daemon start and
    /// by Retry failed items after a preflight failure (`userRequested`).
    private func runFromPreflight(configuration: Configuration, userRequested: Bool = false) async -> Int32 {
        // 2. Preflight.
        phase = .preflight
        showsPreflightFailure = false
        preflightUnreachable = []
        publish(state: .preflight)
        do {
            try await Preflight().run(configuration: configuration)
            recordPreflightOutcome(failed: false, configuration: configuration)
            lastRunFailedPreflight = false
            lastRunIneligible = false
        } catch let error as PreflightError {
            log("preflight failed: \(error.description)")
            if case .requiredEndpointsUnreachable(let urls) = error {
                preflightUnreachable = urls
            }
            recordPreflightOutcome(failed: true, configuration: configuration, userRequested: userRequested)
            finishWithPreflightFailure(configuration: configuration, ineligible: error == .notADE)
            return error.exitCode.rawValue
        } catch {
            log("preflight failed: \(error.localizedDescription)")
            recordPreflightOutcome(failed: true, configuration: configuration, userRequested: userRequested)
            finishWithPreflightFailure(configuration: configuration, ineligible: false)
            return ExitCode.completedWithErrors.rawValue
        }

        // 3. Device name, before the items so scripts see it. Not fatal.
        await applyComputerName(configuration: configuration)

        // 4. Items, with sleep prevented.
        let assertion = PowerAssertion()
        defer { assertion.release() }
        let result = await runEngine(configuration: configuration)
        phase = .finished(result)

        if result.dryRun {
            log("dry run finished — nothing executed, device marker not written; remove dryRun to provision for real")
        } else {
            log(result.markerWritten
                ? "provisioning complete, device marker written"
                : "provisioning finished with failures: \(result.failedRequiredIDs.joined(separator: ", "))")
        }
        return result.exitCode.rawValue
    }

    /// A settled preflight failure: Retry failed items can start again
    /// from preflight. An ineligible Mac must also skip onboarding.
    private func finishWithPreflightFailure(configuration: Configuration, ineligible: Bool) {
        phase = .finished(ProvisioningEngine.Result(
            markerWritten: false,
            failedRequiredIDs: [],
            dryRun: configuration.dryRun
        ))
        lastRunFailedPreflight = true
        lastRunIneligible = ineligible
        showsPreflightFailure = true
        publish(
            state: .preflightFailed,
            ineligible: ineligible,
            retriesExhausted: preflightRetriesExhausted(configuration)
        )
    }

    private func applyComputerName(configuration: Configuration) async {
        guard let template = configuration.provisioning?.deviceNameTemplate else { return }
        switch await DeviceNamer().apply(template: template, dryRun: configuration.dryRun) {
        case .named(let computerName, let localHostName):
            log("computer named \"\(computerName)\" (LocalHostName \(localHostName)) from template \(template.raw)")
        case .dryRun(let computerName):
            log("dry run — would name this Mac \"\(computerName)\" from template \(template.raw); not applied")
        case .valueUnavailable:
            log("deviceNameTemplate \(template.raw): a token has no value on this device — name left unchanged")
        case .failed(let message):
            log("deviceNameTemplate failed: \(message)")
        }
    }

    private func runEngine(
        configuration: Configuration,
        clearAttemptCounts: Bool = false
    ) async -> ProvisioningEngine.Result {
        phase = .running
        let appBundle = SetupAssistantLauncher.appBundleURL()
        let installomatorSink = installomatorLog
        let runSink = fileLog
        var context = ActionContext()
        context.logSink = { line in runSink.write(line) }
        context.installomatorPath = appBundle
            .appending(path: "Contents/Resources/Installomator/Installomator.sh").path
        context.installomatorDefaultOptions = configuration.installomator.defaultOptions
        context.installomatorLogSink = { line in installomatorSink.write(line) }

        let engine = ProvisioningEngine(
            configuration: configuration,
            store: store,
            context: context,
            clearAttemptCounts: clearAttemptCounts,
            onProgress: { [weak self] snapshot in
                Task { await self?.updateSnapshot(snapshot) }
            }
        )
        return await engine.run()
    }

    /// Not configurable: it bounds the wait for the configuration itself.
    private static let configWaitSeconds = 600

    private func waitForConfiguration() async -> Configuration? {
        let deadline = ContinuousClock.now + .seconds(Self.configWaitSeconds)
        // Polled every five seconds: a problem is logged once, until it
        // changes. Each line is its own log entry, so onboard.log keeps one
        // entry per line.
        var lastProblem: [String]?
        func logProblem(_ lines: [String]) {
            guard lines != lastProblem else { return }
            lastProblem = lines
            lines.forEach { log($0) }
        }
        while ContinuousClock.now < deadline {
            do {
                // Decides whether provisioning may run: script files are checked.
                return try ConfigLoader.load(fileChecks: .live)
            } catch let error as ConfigLoadError {
                switch error {
                case .fileNotFound:
                    break
                case .invalid(let errors):
                    logProblem(
                        ["configuration invalid (\(errors.count) error(s)); still polling for a fixed profile"]
                            + errors.map { "configuration error: \($0.description)" }
                    )
                default:
                    logProblem(["configuration unreadable: \(error.description)"])
                }
            } catch {
                logProblem(["configuration load error: \(error.localizedDescription)"])
            }
            try? await Task.sleep(for: .seconds(5))
        }
        return nil
    }

    // MARK: - XPC surface

    private func isDeviceComplete() -> Bool {
        (try? store.loadDeviceState())?.completedAt != nil
    }

    /// Counts a real run's consecutive preflight failures; a pass resets the
    /// count. See `PreflightOutcomeRecording` for dry runs.
    private func recordPreflightOutcome(failed: Bool, configuration: Configuration, userRequested: Bool = false) {
        let changes = PreflightOutcomeRecording.changes(
            failed: failed,
            dryRun: configuration.dryRun,
            consoleIsSetupAssistant: ConsoleUser.current()?.isSetupAssistant == true,
            deviceState: (try? store.loadDeviceState()) ?? nil,
            session: setupAssistantSession(),
            userRequested: userRequested,
            unreachableURLs: preflightUnreachable
        )
        if failed, userRequested, !configuration.dryRun {
            log("preflight checked again at the user's request and failed — not retrying automatically; Retry failed items tries again")
        }
        if let state = changes.deviceState {
            try? store.saveDeviceState(state)
        }
        if let session = changes.session {
            saveSetupAssistantSession(session)
        }
        if changes.failureNotCounted {
            log("preflight failed again less than \(Int(PreflightOutcomeRecording.minimumSpacing)) s after the last counted failure — not counted toward the limit of \(ProvisioningEngine.maxAutomaticAttempts)")
        }
    }

    /// Whether the next daemon start would skip preflight. Never in a dry
    /// run, which ignores the limit.
    private func preflightRetriesExhausted(_ configuration: Configuration) -> Bool {
        guard !configuration.dryRun else { return false }
        let failures = (try? store.loadDeviceState())?.preflightFailures ?? 0
        return failures >= ProvisioningEngine.maxAutomaticAttempts
    }

    /// The previous result, when no automatic attempt remains; nil otherwise.
    private func settledResult(_ configuration: Configuration) -> ProvisioningEngine.Result? {
        let items = configuration.provisioning?.items ?? []
        guard !items.isEmpty, let records = (try? store.loadDeviceState())?.items else { return nil }
        guard !ProvisioningEngine.hasAutomaticWorkRemaining(items: items, records: records) else {
            return nil
        }
        let failed = items.filter(\.required).map(\.id).filter { records[$0]?.outcome == .failed }
        return ProvisioningEngine.Result(markerWritten: false, failedRequiredIDs: failed)
    }

    /// Whether the session monitor should keep the window up. Never once
    /// this Setup Assistant's window has closed, even after a daemon restart.
    func isRunActive() -> Bool {
        guard !uiSuppressed else { return false }
        guard setupAssistantSession().mayLaunchWindow else { return false }
        // Not decided yet. A daemon started only to answer the app (for
        // example Continue anyway) must not relaunch the window before it
        // has read the settled result.
        if case .idle = phase { return false }
        // Checked separately: a completed Mac returns before `phase` changes.
        guard !isDeviceComplete() else { return false }
        if case .finished = phase { return showsPreflightFailure }
        return true
    }

    /// A session-monitor line for `onboard.log`; the monitor writes the
    /// unified log itself.
    func writeLaunchLog(_ message: String) {
        fileLog.write(message)
    }

    /// ⌃⌥⌘Q: stop relaunching the window. Provisioning continues.
    func suppressUIRelaunch() {
        guard !uiSuppressed else { return }
        uiSuppressed = true
        log("UI relaunch suppressed by the administrator escape hatch; provisioning continues")
        saveWindowClosed()
    }

    /// Continue anyway over Setup Assistant: the user closed the window on
    /// a failed run. The completion marker stays withheld; the failure is
    /// shown again at the next login.
    func recordContinueAnyway(failedItemIDs: [String]) {
        uiSuppressed = true
        let items = failedItemIDs.isEmpty ? "none (preflight)" : failedItemIDs.joined(separator: ", ")
        log("Continue anyway pressed over Setup Assistant — failed items: \(items); device marker withheld, the failure is shown again at the next login")
        saveWindowClosed()
    }

    /// The longest the daemon waits for "closed" after "closing". The app
    /// shows the result for five seconds.
    private static let closingHoldLimit: Duration = .seconds(20)
    /// Set while the daemon waits for the window to report "closed".
    private var closingHold: UUID?

    /// The window over Setup Assistant shows the result and closes by
    /// itself in five seconds. Saved now, so a later daemon start during
    /// Setup Assistant does not open it again. The daemon stays up until
    /// the window reports that it has closed, or for at most 20 seconds,
    /// so that report reaches this daemon and does not start a new one.
    func recordSetupAssistantWindowClosing() async {
        guard ConsoleUser.current()?.isSetupAssistant == true else { return }
        saveWindowClosing()
        guard closingHold == nil else { return }
        log("the window over Setup Assistant shows the result and closes in 5 s; it is not shown again during Setup Assistant")
        let hold = UUID()
        closingHold = hold
        await exitGate.beginWork()
        Task { [weak self] in
            try? await Task.sleep(for: Self.closingHoldLimit)
            await self?.releaseClosingHold(hold, timedOut: true)
        }
    }

    /// The window over Setup Assistant has closed after showing the result.
    func recordSetupAssistantWindowClosed() async {
        guard ConsoleUser.current()?.isSetupAssistant == true else { return }
        saveWindowClosed()
        log("the window over Setup Assistant closed after showing the result")
        if let hold = closingHold {
            await releaseClosingHold(hold, timedOut: false)
        }
    }

    private func releaseClosingHold(_ hold: UUID, timedOut: Bool) async {
        guard closingHold == hold else { return }
        closingHold = nil
        if timedOut {
            log("the window over Setup Assistant did not report that it closed within \(Int(Self.closingHoldLimit.components.seconds)) s")
        }
        await exitGate.endWorkKeepingExitCode()
    }

    /// Continue anyway, ⌃⌥⌘Q and the closed report: the window is not
    /// launched again during this Setup Assistant. Ignored outside it.
    private func saveWindowClosed() {
        guard ConsoleUser.current()?.isSetupAssistant == true else { return }
        var session = setupAssistantSession()
        guard session.windowClosedAt == nil else { return }
        session.recordClosed()
        saveSetupAssistantSession(session)
    }

    /// The closing report: the window is not launched again, and its
    /// close time is saved when it reports "closed".
    private func saveWindowClosing() {
        guard ConsoleUser.current()?.isSetupAssistant == true else { return }
        var session = setupAssistantSession()
        guard session.windowClosingAt == nil else { return }
        session.recordClosing()
        saveSetupAssistantSession(session)
    }

    func latestSnapshot() -> ProgressSnapshot? {
        if let snapshot { return snapshot }
        return ProgressSnapshot.read(from: store.progressFileURL)
    }

    /// Runs failed and unfinished items again, resetting both attempt limits.
    /// After a preflight failure, starts again from preflight and device
    /// naming, so a Mac that fails `requireADE` or the network check is
    /// never provisioned by a retry.
    func requestRetry() async -> Bool {
        guard case .finished(let result) = phase, !result.markerWritten,
              !deviceStateUnreadable, let configuration else { return false }
        if lastRunFailedPreflight {
            guard !lastRunIneligible, !configuration.dryRun else { return false }
        }
        // Claimed before the first suspension: the actor is re-entrant, and
        // a second request must not pass the guard above as well.
        phase = .running
        recordPreflightOutcome(failed: false, configuration: configuration)
        await exitGate.beginWork()
        let exitCode: Int32
        if lastRunFailedPreflight {
            log("retry requested over XPC — checking preflight again")
            exitCode = await runFromPreflight(configuration: configuration, userRequested: true)
        } else {
            log("retry requested over XPC")
            let result2 = await runEngine(configuration: configuration, clearAttemptCounts: true)
            phase = .finished(result2)
            exitCode = result2.exitCode.rawValue
        }
        await exitGate.endWork(exitCode: exitCode)
        return true
    }

    // MARK: - Internals

    private func setupAssistantSession() -> SetupAssistantSession {
        ((try? store.loadSetupAssistantSession()) ?? nil) ?? SetupAssistantSession()
    }

    private func saveSetupAssistantSession(_ session: SetupAssistantSession) {
        do {
            try store.saveSetupAssistantSession(session)
        } catch {
            log("could not save the Setup Assistant state: \(error.localizedDescription)")
        }
    }

    private func updateSnapshot(_ new: ProgressSnapshot) {
        snapshot = new
    }

    /// Publishes a state change with the item records already on disk.
    private func publish(
        state: ProgressSnapshot.EngineState,
        ineligible: Bool = false,
        retriesExhausted: Bool = false
    ) {
        let deviceState = try? store.loadDeviceState()
        let snapshot = ProgressSnapshot.make(
            engineState: state,
            itemIDs: (configuration?.provisioning?.items ?? []).map(\.id),
            records: deviceState?.items ?? [:],
            startedAt: deviceState?.lastRunAt,
            ineligible: ineligible,
            retriesExhausted: retriesExhausted,
            unreachableURLs: state == .preflightFailed ? preflightUnreachable : []
        )
        self.snapshot = snapshot
        snapshot.write(to: store.progressFileURL)
    }

    private func log(_ message: String) {
        OnboardLog.daemon.notice("\(message, privacy: .public)")
        fileLog.write(message)
    }
}
