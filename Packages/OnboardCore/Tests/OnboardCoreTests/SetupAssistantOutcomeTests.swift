import Foundation
import Testing
@testable import OnboardCLI
@testable import OnboardCore

/// The window over Setup Assistant never holds it for good: a finished run
/// either closes the window or, once automatic retries are used up, offers
/// Continue anyway.
@Suite struct SetupAssistantOutcomeTests {
    private func makeStore() -> StateStore {
        StateStore(rootDirectory: FileManager.default.temporaryDirectory
            .appending(path: "setup-assistant-tests-\(UUID().uuidString)"))
    }

    private func configuration(
        dryRun: Bool = false,
        allowContinueOnError: Bool = false
    ) -> Configuration {
        Configuration(
            dryRun: dryRun,
            provisioning: .init(
                allowContinueOnError: allowContinueOnError,
                items: [
                    ProvisioningItem(id: "good", kind: .wait(seconds: 1, message: nil)),
                    ProvisioningItem(id: "bad", kind: .installomator(label: "nope", options: [])),
                ]
            )
        )
    }

    private func failingContext() -> ActionContext {
        ActionContext(
            processRunner: FakeProcessRunner(results: [
                ProcessResult(exitCode: 1, standardOutput: "", standardError: "no", timedOut: false),
            ]),
            installomatorPath: "/fake/i.sh",
            fileExists: { _ in true },
            sleep: { _ in }
        )
    }

    private func snapshot(
        _ state: ProgressSnapshot.EngineState,
        badOutcome: ItemOutcome = .failed,
        retriesExhausted: Bool = false
    ) -> ProgressSnapshot {
        ProgressSnapshot(
            engineState: state,
            items: [
                .init(id: "good", outcome: .success, status: .done),
                .init(id: "bad", outcome: badOutcome, status: badOutcome == .failed ? .failed : .done),
            ],
            startedAt: Date(timeIntervalSince1970: 1_790_000_000),
            retriesExhausted: retriesExhausted
        )
    }

    // MARK: - Dry run

    @Test func aDryRunWithAFailedItemClosesTheWindow() {
        let display = ProvisioningDisplay.make(
            configuration: configuration(dryRun: true),
            snapshot: snapshot(.completedWithErrors)
        )
        #expect(display.failedCount == 1)
        #expect(display.setupAssistantOutcome == .closesAutomatically)
        #expect(display.isSettled)
    }

    @Test func aDryRunWhosePreflightFailedClosesTheWindow() {
        let display = ProvisioningDisplay.make(
            configuration: configuration(dryRun: true),
            snapshot: snapshot(.preflightFailed, badOutcome: .pending)
        )
        #expect(display.setupAssistantOutcome == .closesAutomatically)
    }

    /// A dry run is not limited by automatic attempts, so it never reports
    /// them as used up.
    @Test func aDryRunNeverReportsRetriesExhausted() async throws {
        let store = makeStore()
        defer { try? store.reset() }
        _ = await ProvisioningEngine(
            configuration: configuration(dryRun: true), store: store, context: failingContext()
        ).run()
        let published = try #require(ProgressSnapshot.read(from: store.progressFileURL))
        #expect(!published.retriesExhausted)
    }

    // MARK: - Continue anyway

    /// Each pass is a new daemon start, as when the window polls it. The
    /// window offers Continue anyway only after the third failed attempt.
    @Test func continueAnywayAppearsOnlyAfterTheAutomaticRetries() async throws {
        let store = makeStore()
        defer { try? store.reset() }
        let config = configuration()

        for attempt in 1...ProvisioningEngine.maxAutomaticAttempts {
            _ = await ProvisioningEngine(configuration: config, store: store, context: failingContext()).run()
            let published = try #require(ProgressSnapshot.read(from: store.progressFileURL))
            let display = ProvisioningDisplay.make(configuration: config, snapshot: published)
            #expect(published.engineState == .completedWithErrors)
            if attempt < ProvisioningEngine.maxAutomaticAttempts {
                #expect(!published.retriesExhausted, "attempt \(attempt)")
                #expect(display.setupAssistantOutcome == .inProgress, "attempt \(attempt)")
                #expect(!display.isSettled, "the window keeps polling so the daemon retries")
            } else {
                #expect(published.retriesExhausted)
                #expect(display.setupAssistantOutcome == .offersContinueAnyway)
                #expect(display.canRetry, "Retry failed items sits next to Continue anyway")
                #expect(display.failedItemIDs == ["bad"])
                #expect(display.isSettled)
            }
        }
    }

    /// Continue anyway writes nothing: the marker stays withheld and the
    /// failure is shown at the next login.
    @Test func continueAnywayKeepsTheMarkerWithheldAndShowsTheFailureAtNextLogin() async throws {
        let store = makeStore()
        defer { try? store.reset() }
        let config = configuration()
        for _ in 1...ProvisioningEngine.maxAutomaticAttempts {
            _ = await ProvisioningEngine(configuration: config, store: store, context: failingContext()).run()
        }

        #expect(try store.loadDeviceState()?.completedAt == nil)

        // Setup Assistant runs as _mbsetupuser, so no user has dismissed it.
        let published = try #require(ProgressSnapshot.read(from: store.progressFileURL))
        let news = ProvisioningNews(snapshot: published, dismissedRunAt: nil)
        #expect(news == .unseenFailure)
        #expect(UserSessionGate.shouldPresent(deviceCompleted: false, provisioning: news))
    }

    /// Retry failed items starts the count again, so the buttons go away
    /// until the new attempts are used up.
    @Test func retryingStartsTheAutomaticAttemptsAgain() async throws {
        let store = makeStore()
        defer { try? store.reset() }
        let config = configuration()
        for _ in 1...ProvisioningEngine.maxAutomaticAttempts {
            _ = await ProvisioningEngine(configuration: config, store: store, context: failingContext()).run()
        }
        _ = await ProvisioningEngine(
            configuration: config, store: store, context: failingContext(), clearAttemptCounts: true
        ).run()
        let published = try #require(ProgressSnapshot.read(from: store.progressFileURL))
        #expect(!published.retriesExhausted)
    }

    @Test func aPreflightFailureOffersContinueAnywayOnceItsRetriesAreUsedUp() {
        let retrying = ProvisioningDisplay.make(
            configuration: configuration(),
            snapshot: snapshot(.preflightFailed, badOutcome: .pending)
        )
        #expect(retrying.setupAssistantOutcome == .inProgress)

        let exhausted = ProvisioningDisplay.make(
            configuration: configuration(),
            snapshot: snapshot(.preflightFailed, badOutcome: .pending, retriesExhausted: true)
        )
        #expect(exhausted.setupAssistantOutcome == .offersContinueAnyway)
        // Since 1.4.0 (60) Retry failed items checks preflight again.
        #expect(exhausted.canRetry)
    }

    /// With `allowContinueOnError`, a preflight failure does not close the
    /// window, so it cannot reopen in a loop: the window stays while the
    /// daemon retries, and offers Continue anyway once the limit is reached.
    @Test func allowContinueOnErrorKeepsThePreflightFailureOnScreenUntilItsLimit() {
        let retrying = ProvisioningDisplay.make(
            configuration: configuration(allowContinueOnError: true),
            snapshot: snapshot(.preflightFailed, badOutcome: .pending)
        )
        #expect(retrying.setupAssistantOutcome == .inProgress)

        let exhausted = ProvisioningDisplay.make(
            configuration: configuration(allowContinueOnError: true),
            snapshot: snapshot(.preflightFailed, badOutcome: .pending, retriesExhausted: true)
        )
        #expect(exhausted.setupAssistantOutcome == .offersContinueAnyway)
    }

    // MARK: - The window does not come back (1.4.0-test1, check 3)

    @Test func aClosedWindowIsNotLaunchedAgainAfterADaemonRestart() throws {
        let store = makeStore()
        #expect(((try store.loadSetupAssistantSession()) ?? SetupAssistantSession()).mayLaunchWindow)

        try store.saveSetupAssistantSession(SetupAssistantSession(windowClosedAt: Date(timeIntervalSince1970: 1_790_000_000)))
        // A new daemon reads the file.
        let reread = try #require(try StateStore(rootDirectory: store.rootDirectory).loadSetupAssistantSession())
        #expect(!reread.mayLaunchWindow)
    }

    @Test func resetDeviceForgetsTheSetupAssistantSession() throws {
        let store = makeStore()
        try store.saveSetupAssistantSession(SetupAssistantSession(windowClosedAt: .now, dryRunPreflightFailedAt: .now))
        try store.resetDevice()
        #expect(try store.loadSetupAssistantSession() == nil)
    }

    /// `reset --device` removes the state and progress but keeps the
    /// downloaded wallpapers, which users' desktop pictures may point at.
    @Test func resetDeviceKeepsDownloadedWallpapers() throws {
        let store = makeStore()
        defer { try? store.reset() }
        try store.saveDeviceState(DeviceState(completedAt: .now))
        try Data("{}".utf8).write(to: store.progressFileURL)
        let wallpaper = store.rootDirectory.appending(path: "wallpaper/0123abcd-desk.jpg")
        try FileManager.default.createDirectory(at: wallpaper.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("jpeg".utf8).write(to: wallpaper)

        try store.resetDevice(at: Date(timeIntervalSince1970: 1_790_000_000))

        #expect(FileManager.default.fileExists(atPath: wallpaper.path))
        #expect(!FileManager.default.fileExists(atPath: store.progressFileURL.path))
        let state = try #require(try store.loadDeviceState())
        #expect(state.resetAt == Date(timeIntervalSince1970: 1_790_000_000))
        #expect(state.completedAt == nil)
    }

    /// Once the wait for a configuration has run out over Setup Assistant,
    /// a daemon started by the window's next poll reports that at once
    /// instead of waiting ten more minutes. At login it waits again.
    @Test func anExpiredConfigWaitIsNotRepeatedDuringSetupAssistant() throws {
        #expect(!SetupAssistantSession().skipsConfigWait(consoleIsSetupAssistant: true))
        let expired = SetupAssistantSession(configWaitExpiredAt: .now)
        #expect(expired.skipsConfigWait(consoleIsSetupAssistant: true))
        #expect(!expired.skipsConfigWait(consoleIsSetupAssistant: false))

        // Stored across daemon starts; a file from test4 still decodes.
        let store = makeStore()
        defer { try? store.reset() }
        try store.saveSetupAssistantSession(expired)
        #expect(try store.loadSetupAssistantSession()?.configWaitExpiredAt != nil)
        try Data(#"{"windowClosedAt":"2026-12-21T10:00:00Z"}"#.utf8).write(to: store.setupAssistantSessionURL)
        let old = try #require(try store.loadSetupAssistantSession())
        #expect(old.configWaitExpiredAt == nil)
        #expect(old.windowClosedAt != nil)
    }

    /// The first failure is recorded; later daemon starts over Setup
    /// Assistant report it instead of running preflight again. At login a
    /// dry run checks again.
    @Test func aDryRunPreflightFailureIsNotRetriedDuringSetupAssistant() {
        let failedAt = Date(timeIntervalSince1970: 1_790_000_000)
        let first = PreflightOutcomeRecording.changes(
            failed: true, dryRun: true, consoleIsSetupAssistant: true,
            deviceState: nil, session: SetupAssistantSession(), now: failedAt
        )
        #expect(first.deviceState == nil, "a dry run writes no device state")
        let session = try? #require(first.session)
        #expect(session?.dryRunPreflightFailedAt == failedAt)

        let recorded = session ?? SetupAssistantSession()
        #expect(recorded.skipsDryRunPreflight(dryRun: true, consoleIsSetupAssistant: true))
        #expect(!recorded.skipsDryRunPreflight(dryRun: true, consoleIsSetupAssistant: false), "at login it checks again")
        #expect(!recorded.skipsDryRunPreflight(dryRun: false, consoleIsSetupAssistant: true), "a real run has its own limit")
        #expect(!SetupAssistantSession().skipsDryRunPreflight(dryRun: true, consoleIsSetupAssistant: true))

        // The first failure's time is kept.
        let again = PreflightOutcomeRecording.changes(
            failed: true, dryRun: true, consoleIsSetupAssistant: true,
            deviceState: nil, session: recorded, now: failedAt.addingTimeInterval(10)
        )
        #expect(again == PreflightOutcomeRecording.Changes())
    }

    /// Dry-run failures used to be counted in `device.json`, where they
    /// counted toward a later real run's limit.
    @Test func dryRunPreflightFailuresNeverReachTheDeviceState() {
        for consoleIsSetupAssistant in [false, true] {
            for failed in [false, true] {
                let changes = PreflightOutcomeRecording.changes(
                    failed: failed, dryRun: true, consoleIsSetupAssistant: consoleIsSetupAssistant,
                    deviceState: DeviceState(preflightFailures: 2), session: SetupAssistantSession()
                )
                #expect(changes.deviceState == nil)
            }
        }
    }

    @Test func aRealRunStillCountsItsPreflightFailures() {
        let failed = PreflightOutcomeRecording.changes(
            failed: true, dryRun: false, consoleIsSetupAssistant: true,
            deviceState: DeviceState(preflightFailures: 1), session: SetupAssistantSession()
        )
        #expect(failed.deviceState?.preflightFailures == 2)
        #expect(failed.session == nil)

        let passed = PreflightOutcomeRecording.changes(
            failed: false, dryRun: false, consoleIsSetupAssistant: false,
            deviceState: DeviceState(preflightFailures: 2), session: SetupAssistantSession()
        )
        #expect(passed.deviceState?.preflightFailures == 0)

        let unchanged = PreflightOutcomeRecording.changes(
            failed: false, dryRun: false, consoleIsSetupAssistant: false,
            deviceState: DeviceState(), session: SetupAssistantSession()
        )
        #expect(unchanged == PreflightOutcomeRecording.Changes())
    }

    // MARK: - Unchanged

    @Test func allowContinueOnErrorClosesTheWindowAsBefore() {
        for exhausted in [false, true] {
            let display = ProvisioningDisplay.make(
                configuration: configuration(allowContinueOnError: true),
                snapshot: snapshot(.completedWithErrors, retriesExhausted: exhausted)
            )
            #expect(display.setupAssistantOutcome == .closesAutomatically)
        }
    }

    @Test func successClosesAndRunningKeepsShowing() {
        let done = ProvisioningDisplay.make(
            configuration: configuration(),
            snapshot: snapshot(.completed, badOutcome: .success)
        )
        #expect(done.setupAssistantOutcome == .closesAutomatically)
        #expect(done.isSettled)

        for state in [ProgressSnapshot.EngineState.waitingForConfig, .preflight, .running] {
            let display = ProvisioningDisplay.make(
                configuration: configuration(),
                snapshot: snapshot(state, badOutcome: .running, retriesExhausted: true)
            )
            #expect(display.setupAssistantOutcome == .inProgress)
        }
        #expect(ProvisioningDisplay(phase: .connecting).setupAssistantOutcome == .inProgress)
    }

    /// Progress files written by older versions have no flag.
    @Test func aProgressFileWithoutTheFlagDecodes() throws {
        let json = #"{"engineState":"completedWithErrors","items":[],"updatedAt":"2026-12-01T10:00:00Z"}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(ProgressSnapshot.self, from: Data(json.utf8))
        #expect(!decoded.retriesExhausted)
    }
}

/// `reset --device` always provisions again, including on a Mac that
/// `existingMacs` would classify as existing.
@Suite struct ResetDeviceTests {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)

    private func makeStore() -> StateStore {
        StateStore(rootDirectory: FileManager.default.temporaryDirectory
            .appending(path: "reset-tests-\(UUID().uuidString)"))
    }

    private var skipOldMacs: Configuration {
        Configuration(
            existingMacs: .init(skip: true, setupOlderThanHours: 24),
            provisioning: .init(items: [ProvisioningItem(id: "a", kind: .wait(seconds: 1, message: nil))])
        )
    }

    private func hoursAgo(_ hours: Double) -> Date {
        now.addingTimeInterval(-hours * 3600)
    }

    @Test func aResetOldMacWithExistingMacsSkipRunsProvisioning() async throws {
        let store = makeStore()
        defer { try? store.reset() }
        // A Mac that existingMacs had marked complete.
        try store.saveDeviceState(DeviceState(completedAt: hoursAgo(500), skippedAsExisting: true))
        ProgressSnapshot(engineState: .completed, items: []).write(to: store.progressFileURL)

        try store.resetDevice(at: now)

        let state = try #require(try store.loadDeviceState())
        #expect(state.resetAt == now)
        #expect(state.completedAt == nil)
        #expect(!state.skippedAsExisting)
        #expect(state.items.isEmpty)
        #expect(ProgressSnapshot.read(from: store.progressFileURL) == nil)
        #expect(!ExistingMac.applies(
            configuration: skipOldMacs, deviceState: state, setupCompletedAt: hoursAgo(1000), now: now
        ))

        // The run provisions, and keeps the reset on record.
        let result = await ProvisioningEngine(
            configuration: skipOldMacs, store: store,
            context: ActionContext(fileExists: { _ in true }, sleep: { _ in })
        ).run()
        #expect(result.markerWritten)
        let after = try #require(try store.loadDeviceState())
        #expect(after.resetAt == now)
        #expect(after.items["a"]?.outcome == .success)
    }

    /// Never reclassified later, even if the run is still pending days on.
    @Test func aResetMacIsNeverReclassifiedAsExisting() throws {
        let store = makeStore()
        defer { try? store.reset() }
        try store.resetDevice(at: now)
        let state = try #require(try store.loadDeviceState())
        for later: Double in [0, 24, 24 * 30, 24 * 400] {
            #expect(!ExistingMac.applies(
                configuration: skipOldMacs, deviceState: state,
                setupCompletedAt: hoursAgo(1000), now: now.addingTimeInterval(later * 3600)
            ))
        }
    }

    @Test func aNewMacAndANeverRunOldMacBehaveAsBefore() {
        #expect(!ExistingMac.applies(
            configuration: skipOldMacs, deviceState: nil, setupCompletedAt: hoursAgo(2), now: now
        ))
        #expect(!ExistingMac.applies(
            configuration: skipOldMacs, deviceState: nil, setupCompletedAt: nil, now: now
        ))
        #expect(ExistingMac.applies(
            configuration: skipOldMacs, deviceState: nil, setupCompletedAt: hoursAgo(48), now: now
        ))
    }

    @Test func theResetStateSurvivesARoundTripAndOlderFilesDecode() throws {
        let store = makeStore()
        defer { try? store.reset() }
        try store.resetDevice(at: now)
        #expect(try store.loadDeviceState()?.resetAt == now)

        let older = #"{"schemaVersion":1,"items":{}}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        #expect(try decoder.decode(DeviceState.self, from: Data(older.utf8)).resetAt == nil)
    }

    /// The custom attribute reads the reset state as not started, then as
    /// usual once the run begins.
    @Test func statusReadsTheResetState() {
        let reset = DeviceState(resetAt: now)
        #expect(Status.singleLine(device: reset, onboarding: nil)
                == "provisioning: not started · onboarding: no console user")

        var running = reset
        running.lastRunAt = now
        running.items = ["a": ItemRecord(outcome: .running, status: .running, attempts: 1)]
        #expect(Status.singleLine(device: running, onboarding: nil)
                == "provisioning: in progress (0/1) · onboarding: no console user")

        var done = running
        done.items = ["a": ItemRecord(outcome: .success, status: .done, attempts: 1)]
        done.completedAt = now
        #expect(Status.singleLine(device: done, onboarding: nil)
                == "provisioning: complete (1/1) · onboarding: no console user")
    }
}
