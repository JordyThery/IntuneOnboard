import Foundation
import Testing
@testable import OnboardCore
@testable import OnboardUI

// Findings from the 1.4.0-test3 hardware test: a demotion reported as failed
// although it worked, a card that disagreed with user.json, Continue while
// the Dock waited, and the preflight Retry at login.

private func makeStore() -> StateStore {
    StateStore(rootDirectory: URL(filePath: NSTemporaryDirectory())
        .appending(path: "test3-\(UUID().uuidString)"))
}

/// Admin membership that the scripted demotion can change.
private final class AdminFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = true
    var isAdmin: Bool { lock.withLock { value } }
    func set(_ new: Bool) { lock.withLock { value = new } }

    var probes: OnboardingProbes {
        OnboardingProbes(
            currentUserName: { "alex" },
            fileExists: { _ in false },
            currentWallpaperPath: { nil },
            currentDefaultApp: { _ in nil },
            isMemberOfAdminGroup: { [self] _ in isAdmin }
        )
    }
}

/// Records each action; each one takes `delay`, and can change the system.
private final class SlowActions: OnboardingActing, @unchecked Sendable {
    private let lock = NSLock()
    private var log: [String] = []
    private var results: [String: ItemRecord] = [:]
    private var effects: [String: @Sendable () -> Void] = [:]
    let delay: Duration

    init(delay: Duration = .milliseconds(100)) { self.delay = delay }

    var performed: [String] { lock.withLock { log } }

    func stub(_ id: String, _ record: ItemRecord, then effect: (@Sendable () -> Void)? = nil) {
        lock.withLock {
            results[id] = record
            effects[id] = effect
        }
    }

    func perform(_ item: OnboardingItem, choice: StepChoice?) async -> ItemRecord {
        lock.withLock { log.append(item.id) }
        // Not cancellable on purpose: like the daemon, the work goes on.
        let start = ContinuousClock.now
        while ContinuousClock.now - start < delay {
            try? await Task.sleep(for: .milliseconds(10))
        }
        let (record, effect) = lock.withLock {
            (results[item.id] ?? ItemRecord(outcome: .success, status: .done), effects[item.id])
        }
        effect?()
        return record
    }
}

/// The text in one language.
private func resolve(_ resource: LocalizedStringResource, locale: Locale) -> String {
    var localized = resource
    localized.locale = locale
    return String(localized: localized)
}

@MainActor
private func until(_ condition: () -> Bool) async {
    for _ in 0..<300 where !condition() {
        try? await Task.sleep(for: .milliseconds(10))
    }
}

// MARK: - Issue 1: a cancellation is not a timeout

@Suite struct RootOperationReplyTests {
    /// test3: the step's view task was cancelled when the spinner replaced
    /// the controls, and the time limit ended at once. The reply that came
    /// later must still be used.
    @Test func cancellingTheCallerDoesNotEndTheWait() async {
        let caller = Task { () -> String? in
            await OnboardServiceClient.reply(within: .seconds(5)) { (finish: @escaping @Sendable (String?) -> Void) in
                Task {
                    try? await Task.sleep(for: .milliseconds(150))
                    finish("demoted")
                }
            }
        }
        try? await Task.sleep(for: .milliseconds(20))
        caller.cancel()
        #expect(await caller.value == "demoted")
    }

    @Test func noReplyWithinTheLimitIsNil() async {
        let started = ContinuousClock.now
        let value: String? = await OnboardServiceClient.reply(within: .milliseconds(100)) { _ in }
        #expect(value == nil)
        #expect(ContinuousClock.now - started >= .milliseconds(100))
    }

    @Test func aReplyEndsTheWaitBeforeTheLimit() async {
        let started = ContinuousClock.now
        let value: String? = await OnboardServiceClient.reply(within: .seconds(30)) { finish in finish("ok") }
        #expect(value == "ok")
        #expect(ContinuousClock.now - started < .seconds(5))
    }

    /// Unknown outcome: the daemon is asked again, and "notNeeded" means
    /// the first request demoted the user.
    @Test func anUnknownOutcomeIsCheckedAgainAndNotNeededCountsAsDemoted() async throws {
        var askedAgain = false
        let demoted = try await OnboardServiceClient.resolveDemotion(first: nil) {
            askedAgain = true
            return RootOperationReply(ok: true, value: "notNeeded")
        }
        #expect(askedAgain)
        #expect(demoted)
    }

    @Test func aKnownOutcomeIsNotAskedAgain() async throws {
        var askedAgain = false
        let demoted = try await OnboardServiceClient.resolveDemotion(first: RootOperationReply(ok: true, value: "notNeeded")) {
            askedAgain = true
            return nil
        }
        #expect(!askedAgain)
        #expect(!demoted, "an account that was already standard was not demoted now")
    }

    @Test func noAnswerTwiceIsANoAnswerError() async {
        await #expect(throws: OnboardServiceClient.RootOperationError.noAnswer) {
            _ = try await OnboardServiceClient.resolveDemotion(first: nil) { nil }
        }
    }

    @Test func aRealFailureKeepsTheDaemonsReason() async {
        await #expect(throws: OnboardServiceClient.RootOperationError(message: "dseditgroup exited 64")) {
            _ = try await OnboardServiceClient.resolveDemotion(
                first: RootOperationReply(ok: false, message: "dseditgroup exited 64")
            ) { nil }
        }
    }
}

// MARK: - Issue 2: localized text for "no answer"

@Suite struct ServiceNoAnswerTextTests {
    private struct SilentRoot: OnboardingRootServicing {
        func fetchWallpaper(itemID: String, sourceIndex: Int) async throws -> String {
            throw OnboardServiceClient.RootOperationError.noAnswer
        }
        func demoteConsoleUser(itemID: String) async throws -> Bool {
            throw OnboardServiceClient.RootOperationError.noAnswer
        }
    }

    private func context(fileExists: @escaping @Sendable (String) -> Bool = { _ in false }) -> OnboardingActionContext {
        OnboardingActionContext(
            desktopprPath: "/H/desktoppr", dockutilPath: "/H/dockutil", utilutiPath: "/H/utiluti",
            rootService: SilentRoot(),
            fileExists: fileExists,
            openTarget: { _ in true }
        )
    }

    @Test func noAnswerToADemotionIsStoredAsTimedOut() async {
        let item = OnboardingItem(id: "demote", kind: .demoteUser(exclude: []))
        let record = await OnboardingActionRunner(context: context()).perform(item, choice: nil)
        #expect(record.outcome == .failed)
        #expect(record.status == .timedOut)
    }

    @Test func theCardShowsALocalizedSentenceInsteadOfTheEnglishReason() {
        let step = StepState(
            item: OnboardingItem(id: "demote", kind: .demoteUser(exclude: [])),
            status: .suggested,
            record: ItemRecord(outcome: .failed, status: .timedOut, message: OnboardServiceClient.RootOperationError.noAnswer.message)
        )
        let text = OnboardingStrings.failure(for: step)
        #expect(text?.key == OnboardingStrings.serviceDidNotAnswer.key)
        let swedish = resolve(OnboardingStrings.serviceDidNotAnswer, locale: Locale(identifier: "sv"))
        #expect(!swedish.contains("did not answer"))
        #expect(swedish.contains("svarade inte"))
    }

    @Test func otherFailuresKeepTheReasonSentence() {
        let step = StepState(
            item: OnboardingItem(id: "demote", kind: .demoteUser(exclude: [])),
            status: .suggested,
            record: ItemRecord(outcome: .failed, status: .failed, message: "dseditgroup exited 64")
        )
        #expect(OnboardingStrings.failure(for: step)?.key == OnboardingStrings.failure(message: "x").key)
    }

    /// A wallpaper download with no answer: the file decides.
    @Test func aWallpaperWhoseFileArrivedDespiteNoAnswerIsApplied() async {
        let url = URL(string: "https://example.com/wall.jpg")!
        let destination = WallpaperLocation.destination(for: .remote(url)).path
        let item = OnboardingItem(id: "wall", kind: .wallpaper(.init(sources: [.remote(url)])))
        let missing = await OnboardingActionRunner(context: context()).perform(item, choice: .wallpaper(sourceIndex: 0))
        #expect(missing.outcome == .failed)
        #expect(missing.status == .timedOut)

        var arrived = context(fileExists: { $0 == destination })
        arrived.runner = ZeroRunner()
        let applied = await OnboardingActionRunner(context: arrived).perform(item, choice: .wallpaper(sourceIndex: 0))
        #expect(applied.outcome == .success)
    }

    private struct ZeroRunner: ProcessRunning {
        func run(executable: String, arguments: [String], environment: [String: String]?,
                 timeout: Duration, lineHandler: (@Sendable (String) -> Void)?) async throws -> ProcessResult {
            ProcessResult(exitCode: 0, standardOutput: "", standardError: "", timedOut: false)
        }
    }
}

// MARK: - Issues 1 and 3: the step's task belongs to the view model

@Suite @MainActor struct ModelOwnedStepTests {
    private func makeModel(items: [OnboardingItem], actions: SlowActions, admin: AdminFlag) async -> OnboardingViewModel {
        let engine = OnboardingEngine(items: items, store: makeStore(), probes: admin.probes, actions: actions)
        let model = OnboardingViewModel(engine: engine)
        model.start(pollInterval: .seconds(3600))
        await until { model.selectedID != nil }
        return model
    }

    /// The automatic demotion starts when its step opens, also when
    /// Continue opens it, and its result is kept whatever the views do.
    @Test func anAutomaticDemotionStartsWhenContinueOpensItAndFinishes() async {
        let actions = SlowActions()
        let admin = AdminFlag()
        actions.stub("demote", ItemRecord(outcome: .success, status: .done)) { admin.set(false) }
        let model = await makeModel(items: [
            OnboardingItem(id: "dock", kind: .dock(.init(strategies: [.add], items: [])), required: false),
            OnboardingItem(id: "demote", kind: .demoteUser(exclude: []), required: true),
        ], actions: actions, admin: admin)

        model.advance() // skips the Dock and opens the demotion
        #expect(model.workingStepID == "demote", "opening the step starts it")
        await until { !model.isWorking }
        #expect(actions.performed == ["demote"])
        let step = model.steps.first { $0.id == "demote" }
        #expect(step?.status == .completed)
        #expect(step?.record?.outcome == .success)
        model.stop()
    }

    /// A step opened while another runs says so and starts afterwards,
    /// exactly once, instead of a silent "request ignored".
    @Test func aDemotionOpenedWhileAnotherStepRunsStartsAfterIt() async {
        let actions = SlowActions(delay: .milliseconds(200))
        let admin = AdminFlag()
        actions.stub("demote", ItemRecord(outcome: .success, status: .done)) { admin.set(false) }
        let model = await makeModel(items: [
            OnboardingItem(id: "dock", kind: .dock(.init(strategies: [.add], items: [])), required: false),
            OnboardingItem(id: "demote", kind: .demoteUser(exclude: []), required: true),
        ], actions: actions, admin: admin)

        #expect(model.start(stepID: "dock", choice: .dock(.add)))
        model.select("demote")
        #expect(model.workingStep?.id == "dock", "the demotion card names the running step")
        await until { actions.performed.count == 2 && !model.isWorking }
        #expect(actions.performed == ["dock", "demote"])
        model.stop()
    }

    /// test5: a finished card doesn't say it waits for the running step
    /// (no Don't Wait there); an unfinished card still does.
    @Test func onlyUnfinishedCardsNameTheRunningStep() async {
        let actions = SlowActions(delay: .milliseconds(300))
        let admin = AdminFlag()
        actions.stub("demote", ItemRecord(outcome: .success, status: .done)) { admin.set(false) }
        let model = await makeModel(items: [
            OnboardingItem(id: "demote", kind: .demoteUser(exclude: []), required: true),
            OnboardingItem(id: "dock", kind: .dock(.init(strategies: [.add], items: [])), required: false),
            OnboardingItem(id: "welcome", kind: .message, required: false),
        ], actions: actions, admin: admin)

        model.select("demote")
        await until { !model.isWorking && model.steps.first { $0.id == "demote" }?.status == .completed }
        #expect(model.start(stepID: "dock", choice: .dock(.add)))
        model.select("demote")
        let step = { (id: String) in model.steps.first { $0.id == id }! }
        #expect(model.stepWaitedOn(by: step("demote")) == nil, "the finished demotion has nothing to wait for")
        #expect(model.stepWaitedOn(by: step("dock")) == nil, "the running step doesn't wait for itself")
        #expect(model.stepWaitedOn(by: step("welcome"))?.id == "dock")
        await until { !model.isWorking }
        model.stop()
    }
}

// MARK: - Issue 3: one state for the card, the count, user.json and the marker

@Suite struct MeasuredStateWinsTests {
    private func engine(items: [OnboardingItem], store: StateStore, admin: AdminFlag) -> OnboardingEngine {
        OnboardingEngine(items: items, store: store, probes: admin.probes, actions: SlowActions(delay: .zero))
    }

    /// test3: user.json said failed, the card showed a check. The measured
    /// state wins for the demotion, and the guide can complete.
    @Test func aFailedDemotionOfAStandardAccountIsRecordedAsDone() async throws {
        let store = makeStore()
        try store.saveUserState(UserState(items: [
            "demote": ItemRecord(outcome: .failed, status: .timedOut, message: "no answer"),
        ]))
        let admin = AdminFlag()
        admin.set(false)
        let steps = await engine(items: [OnboardingItem(id: "demote", kind: .demoteUser(exclude: []), required: true)],
                                 store: store, admin: admin).refresh()
        #expect(steps[0].status == .completed)
        #expect(steps[0].record?.outcome == .success)
        let saved = try #require(try store.loadUserState())
        #expect(saved.items["demote"]?.outcome == .success)
        #expect(saved.completedAt != nil, "the completion marker is written")
    }

    @Test func aFailedDemotionOfAnAdministratorStaysFailed() async throws {
        let store = makeStore()
        try store.saveUserState(UserState(items: [
            "demote": ItemRecord(outcome: .failed, status: .failed, message: "dseditgroup exited 64"),
        ]))
        let steps = await engine(items: [OnboardingItem(id: "demote", kind: .demoteUser(exclude: []), required: true)],
                                 store: store, admin: AdminFlag()).refresh()
        #expect(steps[0].status == .suggested)
        #expect(steps[0].record?.outcome == .failed)
    }

    /// A real failure never quietly becomes done: only step types whose
    /// result is measured.
    @Test func onlyReliablyMeasuredStepTypesMayReplaceAFailure() {
        func item(_ kind: OnboardingItem.Kind, validatePath: String? = nil) -> OnboardingItem {
            OnboardingItem(id: "x", kind: kind, validatePath: validatePath)
        }
        let url = URL(string: "https://example.com")!
        #expect(OnboardingDerivation.measuresResultReliably(item(.demoteUser(exclude: []))))
        #expect(OnboardingDerivation.measuresResultReliably(item(.wallpaper(.init(sources: [.remote(url)])))))
        #expect(OnboardingDerivation.measuresResultReliably(item(.open(target: .url(url), completion: .validatePath), validatePath: "/tmp/x")))
        #expect(!OnboardingDerivation.measuresResultReliably(item(.open(target: .url(url), completion: .manual))))
        #expect(!OnboardingDerivation.measuresResultReliably(item(.dock(.init(strategies: [.add], items: [])))))
        #expect(!OnboardingDerivation.measuresResultReliably(item(.message)))
        #expect(!OnboardingDerivation.measuresResultReliably(item(.defaultApps(.init(browsers: ["com.example.browser"])))))
    }
}

// MARK: - Issue 4: Continue and Don't Wait while the Dock waits

@Suite struct DockStopWaitingTests {
    private final class Ticks: @unchecked Sendable {
        private let lock = NSLock()
        private var value = Date(timeIntervalSince1970: 1_800_000_000)
        private(set) var sleeps = 0
        var now: Date { lock.withLock { value } }
        func tick(_ board: OnboardingWaitBoard, stopAfter: Int) {
            lock.withLock {
                sleeps += 1
                value += 2
                if sleeps == stopAfter { board.requestStopWaiting() }
            }
        }
    }

    private struct ZeroRunner: ProcessRunning {
        func run(executable: String, arguments: [String], environment: [String: String]?,
                 timeout: Duration, lineHandler: (@Sendable (String) -> Void)?) async throws -> ProcessResult {
            ProcessResult(exitCode: 0, standardOutput: "", standardError: "", timedOut: false)
        }
    }

    private struct NoRoot: OnboardingRootServicing {
        func fetchWallpaper(itemID: String, sourceIndex: Int) async throws -> String { "" }
        func demoteConsoleUser(itemID: String) async throws -> Bool { false }
    }

    @Test func dontWaitEndsTheWaitAndSetsUpTheDockWithTheAppsThatAreThere() async {
        let board = OnboardingWaitBoard()
        let ticks = Ticks()
        let context = OnboardingActionContext(
            runner: ZeroRunner(),
            desktopprPath: "/H/desktoppr", dockutilPath: "/H/dockutil", utilutiPath: "/H/utiluti",
            rootService: NoRoot(),
            fileExists: { $0 == "/Applications/Teams.app" },
            openTarget: { _ in true },
            sleep: { _ in ticks.tick(board, stopAfter: 3) },
            waitBoard: board,
            now: { ticks.now }
        )
        let item = OnboardingItem(id: "dock", kind: .dock(.init(
            strategies: [.add],
            items: ["/Applications/Microsoft Edge.app", "/Applications/Teams.app"],
            waitForItemsTimeout: 300
        )))
        let record = await OnboardingActionRunner(context: context).perform(item, choice: .dock(.add))
        #expect(ticks.sleeps == 3, "stops at the next check, not after 300 s")
        #expect(record.outcome == .success)
        #expect(record.detail["added"] == 1)
        #expect(record.detail["skipped"] == 1)
        #expect(board.wait == nil)
    }

    @Test func anEarlierRequestDoesNotEndTheNextWait() {
        let board = OnboardingWaitBoard()
        board.requestStopWaiting()
        board.beginWaiting()
        #expect(!board.isStopRequested)
    }
}

// MARK: - Issue 5: preflight Retry shows its result, with the reason

@Suite struct PreflightRetryResultTests {
    /// test3: Retry at login failed after 8 ms but showed "Retrying…" for a
    /// minute. A failed Retry is one attempt and ends the round.
    @Test func aFailedRetryLeavesNothingToRetryAutomatically() throws {
        let changes = PreflightOutcomeRecording.changes(
            failed: true, dryRun: false, consoleIsSetupAssistant: false,
            deviceState: DeviceState(), session: SetupAssistantSession(),
            userRequested: true, unreachableURLs: ["https://example.invalid"]
        )
        let state = try #require(changes.deviceState)
        #expect(state.preflightFailures == ProvisioningEngine.maxAutomaticAttempts)
        #expect(state.preflightUnreachableURLs == ["https://example.invalid"])

        let display = ProvisioningDisplay(phase: .preflightFailed, retriesExhausted: true,
                                          unreachableURLs: state.preflightUnreachableURLs)
        #expect(display.isSettled, "the round ends, so the button stops spinning")
        #expect(display.canRetryPreflight, "Retry failed items is offered again")
    }

    @Test func automaticFailuresStillCountOneByOne() throws {
        let changes = PreflightOutcomeRecording.changes(
            failed: true, dryRun: false, consoleIsSetupAssistant: false,
            deviceState: DeviceState(), session: SetupAssistantSession()
        )
        #expect(try #require(changes.deviceState).preflightFailures == 1)
    }

    @Test func aPassClearsTheReason() throws {
        let changes = PreflightOutcomeRecording.changes(
            failed: false, dryRun: false, consoleIsSetupAssistant: false,
            deviceState: DeviceState(preflightFailures: 1, preflightUnreachableURLs: ["https://example.invalid"]),
            session: SetupAssistantSession()
        )
        #expect(try #require(changes.deviceState).preflightUnreachableURLs.isEmpty)
    }

    @Test func theReasonTravelsFromTheDaemonToTheWindow() throws {
        let snapshot = ProgressSnapshot.make(
            engineState: .preflightFailed, itemIDs: [], records: [:],
            unreachableURLs: ["https://login.example.invalid/path"]
        )
        let data = try JSONEncoder().encode(snapshot)
        let decoded = try JSONDecoder().decode(ProgressSnapshot.self, from: data)
        let display = ProvisioningDisplay.make(configuration: nil, snapshot: decoded)
        #expect(display.unreachableHosts == ["login.example.invalid"])

        let swedish = resolve(ProvisioningStrings.unreachable("login.example.invalid"), locale: Locale(identifier: "sv"))
        #expect(swedish.contains("login.example.invalid"))
        #expect(swedish.contains("nätverksanslutningen"))
    }

    @Test func olderProgressFilesHaveNoReason() throws {
        let json = #"{"engineState":"preflightFailed","items":[],"updatedAt":"2026-12-21T14:43:15Z"}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let snapshot = try decoder.decode(ProgressSnapshot.self, from: Data(json.utf8))
        #expect(snapshot.unreachableURLs.isEmpty)
    }

    @Test func theReasonIsShownOnlyForAPreflightFailure() {
        let display = ProvisioningDisplay(phase: .completedWithErrors, unreachableURLs: ["https://example.invalid"])
        #expect(display.unreachableHosts.isEmpty)
    }
}

// MARK: - Small things: windowClosedAt

@Suite struct WindowClosedTimeTests {
    @Test func closingKeepsTheWindowAwayAndClosedRecordsTheActualTime() {
        var session = SetupAssistantSession()
        let shown = Date(timeIntervalSince1970: 1_800_000_000)
        session.recordClosing(at: shown)
        #expect(!session.mayLaunchWindow)
        #expect(session.windowClosedAt == nil, "not closed yet: the result is still on screen")

        session.recordClosed(at: shown.addingTimeInterval(5.3))
        #expect(session.windowClosedAt == shown.addingTimeInterval(5.3))
        #expect(session.windowClosingAt == shown)
    }

    @Test func olderSessionFilesStillKeepTheWindowAway() throws {
        let json = #"{"windowClosedAt":"2026-12-21T14:24:25Z"}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let session = try decoder.decode(SetupAssistantSession.self, from: Data(json.utf8))
        #expect(!session.mayLaunchWindow)
    }
}
