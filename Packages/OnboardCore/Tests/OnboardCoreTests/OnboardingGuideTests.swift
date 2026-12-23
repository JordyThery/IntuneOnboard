import Foundation
import Testing
@testable import OnboardCore
@testable import OnboardUI

/// Probes for a Mac where nothing is done yet, with a switchable admin
/// state and files.
private final class GuideSystem: @unchecked Sendable {
    private let lock = NSLock()
    private var admin = true
    private var files: Set<String> = []

    func setAdmin(_ value: Bool) { lock.withLock { admin = value } }
    func addFile(_ path: String) { lock.withLock { _ = files.insert(path) } }

    var probes: OnboardingProbes {
        OnboardingProbes(
            currentUserName: { "alex" },
            fileExists: { [self] path in lock.withLock { files.contains(path) } },
            currentWallpaperPath: { nil },
            currentDefaultApp: { _ in nil },
            isMemberOfAdminGroup: { [self] _ in lock.withLock { admin } }
        )
    }
}

/// Scripted results; a step with no script succeeds.
private final class GuideActions: OnboardingActing, @unchecked Sendable {
    private let lock = NSLock()
    private var results: [String: ItemRecord] = [:]
    private var onPerform: [String: @Sendable () -> Void] = [:]
    private(set) var performed: [String] = []

    func stub(_ id: String, _ record: ItemRecord, then effect: (@Sendable () -> Void)? = nil) {
        lock.withLock {
            results[id] = record
            onPerform[id] = effect
        }
    }

    func perform(_ item: OnboardingItem, choice: StepChoice?) async -> ItemRecord {
        let (record, effect) = lock.withLock {
            performed.append(item.id)
            return (results[item.id] ?? ItemRecord(outcome: .success, status: .done), onPerform[item.id])
        }
        effect?()
        return record
    }
}

private func makeStore() -> StateStore {
    StateStore(rootDirectory: URL(filePath: NSTemporaryDirectory())
        .appending(path: "guide-\(UUID().uuidString)"))
}

private let message = OnboardingItem.Kind.message
private let dock = OnboardingItem.Kind.dock(.init(strategies: [.add], items: []))

// MARK: - user.json

@Suite struct OnboardingStateConsistencyTests {
    @Test func aStepInterruptedByAQuitIsOfferedAgain() async throws {
        let store = makeStore()
        try store.saveUserState(UserState(items: [
            "dock": ItemRecord(outcome: .running, status: .running),
            "hello": ItemRecord(outcome: .success, status: .done),
        ]))
        let engine = OnboardingEngine(
            items: [OnboardingItem(id: "hello", kind: message), OnboardingItem(id: "dock", kind: dock, required: false)],
            store: store, probes: GuideSystem().probes, actions: GuideActions()
        )
        let states = await engine.refresh()
        #expect(states.first { $0.id == "dock" }?.record == nil)
        #expect(states.first { $0.id == "dock" }?.status == .suggested)
        let saved = try #require(try store.loadUserState())
        #expect(saved.items["dock"] == nil, "no step may stay running in user.json")
        #expect(saved.items["hello"]?.outcome == .success)
    }

    @Test func aSkippedStepThatRunsLeavesTheSkippedList() async throws {
        let store = makeStore()
        let engine = OnboardingEngine(
            items: [OnboardingItem(id: "dock", kind: dock, required: false), OnboardingItem(id: "register", kind: dock, required: false)],
            store: store, probes: GuideSystem().probes, actions: GuideActions()
        )
        _ = await engine.skip(itemID: "dock")
        _ = await engine.skip(itemID: "register")
        #expect(try store.loadUserState()?.skippedStepIDs == ["dock", "register"])

        let states = await engine.perform(itemID: "dock", choice: .dock(.add))
        #expect(try store.loadUserState()?.skippedStepIDs == ["register"])
        #expect(states.first { $0.id == "dock" }?.isSkipped == false)
        #expect(states.first { $0.id == "register" }?.isSkipped == true)
    }

    /// `open` with `validatePath`: the app opening is a success, the user
    /// finishing there makes the step done.
    @Test func anOpenedStepIsStoredAsDoneOnceItsFileExists() async throws {
        let system = GuideSystem()
        let actions = GuideActions()
        actions.stub("register", ItemRecord(outcome: .success, status: .awaitingUser))
        let store = makeStore()
        let engine = OnboardingEngine(
            items: [OnboardingItem(
                id: "register",
                kind: .open(target: .bundleID("com.example.portal"), completion: .validatePath),
                validatePath: "/tmp/registered"
            )],
            store: store, probes: system.probes, actions: actions
        )
        let opened = await engine.perform(itemID: "register")
        #expect(opened[0].status == .suggested)
        #expect(try store.loadUserState()?.items["register"]?.status == .awaitingUser)

        system.addFile("/tmp/registered")
        let done = await engine.refresh()
        #expect(done[0].status == .completed)
        let saved = try store.loadUserState()?.items["register"]
        #expect(saved?.outcome == .success)
        #expect(saved?.status == .done)
    }
}

// MARK: - Continue and Done

@Suite @MainActor struct OnboardingContinueTests {
    private func until(_ condition: () -> Bool) async {
        for _ in 0..<300 where !condition() {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    private func makeModel(
        items: [OnboardingItem],
        actions: GuideActions = GuideActions(),
        system: GuideSystem = GuideSystem()
    ) async -> OnboardingViewModel {
        let engine = OnboardingEngine(items: items, store: makeStore(), probes: system.probes, actions: actions)
        let model = OnboardingViewModel(engine: engine)
        model.start(pollInterval: .seconds(3600))
        await until { model.selectedID != nil }
        return model
    }

    /// The tester's check 3: dock and register skipped, Continue on the
    /// required demotion before it ran.
    @Test func continueOnARequiredStepStaysAndSaysSo() async {
        let actions = GuideActions()
        let model = await makeModel(items: [
            OnboardingItem(id: "dock", kind: dock, required: false),
            OnboardingItem(id: "register", kind: dock, required: false),
            OnboardingItem(id: "demote", kind: .demoteUser(exclude: []), mode: .interactive, required: true),
        ], actions: actions)

        model.select("register")
        model.select("demote")
        await until { model.steps.filter(\.isSkipped).count == 2 }
        #expect(model.canContinue, "Continue can always be pressed")

        model.advance()
        #expect(model.selectedID == "demote", "it must stay on the required step")
        #expect(model.requiredNoticeStepID == "demote")
        #expect(actions.performed.isEmpty, "Continue never runs a step")
        model.stop()
    }

    @Test func continueOnAnOptionalStepSkipsItAndNeverReturnsToASkippedStep() async {
        let model = await makeModel(items: [
            OnboardingItem(id: "a", kind: dock, required: false),
            OnboardingItem(id: "b", kind: dock, required: false),
            OnboardingItem(id: "c", kind: dock, required: false),
        ])
        #expect(model.selectedID == "a")
        model.advance()
        #expect(model.selectedID == "b")
        await until { model.steps.first { $0.id == "a" }?.isSkipped == true }
        model.advance()
        #expect(model.selectedID == "c")
        await until { model.steps.first { $0.id == "b" }?.isSkipped == true }
        // Only skipped steps are left: Continue does not wrap round to them.
        model.advance()
        #expect(model.selectedID != "a" && model.selectedID != "b")
        model.stop()
    }

    @Test func nextStepFollowsConfigurationOrderAndWraps() {
        func step(_ id: String, _ status: StepStatus, skipped: Bool = false) -> StepState {
            StepState(item: OnboardingItem(id: id, kind: dock, required: false), status: status, record: nil, isSkipped: skipped)
        }
        let steps = [step("a", .suggested), step("b", .completed), step("c", .suggested, skipped: true), step("d", .suggested)]
        #expect(OnboardingViewModel.nextStep(after: "b", in: steps)?.id == "d")
        #expect(OnboardingViewModel.nextStep(after: "d", in: steps)?.id == "a")
        #expect(OnboardingViewModel.nextStep(after: "a", in: steps)?.id == "d")
        let onlySkipped = [step("a", .completed), step("c", .suggested, skipped: true)]
        #expect(OnboardingViewModel.nextStep(after: "a", in: onlySkipped) == nil)
    }

    /// Check 2 and 3: once the marker is written, Continue becomes Done,
    /// although skipped steps are still listed.
    @Test func doneAppearsOnceTheGuideIsCompleteWithSkippedStepsListed() async {
        let model = await makeModel(items: [
            OnboardingItem(id: "dock", kind: dock, required: false),
            OnboardingItem(id: "hello", kind: message, required: false),
        ])
        model.select("hello")
        await model.perform(stepID: "hello")
        await until { model.allDone }
        #expect(model.allDone)
        #expect(model.suggested.map(\.id) == ["dock"], "the skipped step is still listed and can be opened")
        model.stop()
    }

    @Test func anActionRunsForItsOwnStepEvenAfterTheSelectionMoved() async {
        let actions = GuideActions()
        // "other" does not start by itself when opened, unlike a message.
        let model = await makeModel(items: [
            OnboardingItem(id: "dock", kind: dock, required: false),
            OnboardingItem(id: "other", kind: dock, required: false),
        ], actions: actions)
        model.select("other")
        await model.perform(stepID: "dock", choice: .dock(.add))
        #expect(actions.performed == ["dock"])
        model.stop()
    }
}

// MARK: - Demotion

@Suite @MainActor struct DemotionRetryTests {
    private func step(mode: OnboardingItem.Mode, record: ItemRecord? = nil) -> StepState {
        StepState(
            item: OnboardingItem(id: "demote", kind: .demoteUser(exclude: []), mode: mode),
            status: .suggested,
            record: record
        )
    }

    private func model(actions: GuideActions = GuideActions(), system: GuideSystem = GuideSystem()) -> OnboardingViewModel {
        OnboardingViewModel(engine: OnboardingEngine(
            items: [OnboardingItem(id: "demote", kind: .demoteUser(exclude: []))],
            store: makeStore(), probes: system.probes, actions: actions
        ))
    }

    @Test func automaticDemotionRunsByItselfAndInteractiveWaitsForTheButton() {
        let model = model()
        #expect(model.runsAutomatically(step(mode: .automatic)))
        #expect(!model.runsAutomatically(step(mode: .interactive)))
    }

    /// A failure saved in an earlier session no longer blocks the step.
    @Test func aFailureFromAnEarlierSessionIsTriedAgain() {
        let failed = ItemRecord(outcome: .failed, status: .failed, message: "the onboarding service is not reachable")
        #expect(model().runsAutomatically(step(mode: .automatic, record: failed)))
    }

    /// After a failure in this session the step offers Try again, and a
    /// press runs it again.
    @Test func aFailureInThisSessionOffersTryAgain() async {
        let actions = GuideActions()
        let system = GuideSystem()
        actions.stub("demote", ItemRecord(outcome: .failed, status: .failed, message: "demotion failed"))
        let model = model(actions: actions, system: system)
        model.start(pollInterval: .seconds(3600))
        for _ in 0..<200 where model.steps.isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
        // Opening the step can start the automatic demotion by itself; a
        // press during that run is ignored, so wait for it to finish.
        for _ in 0..<200 where model.isWorking { try? await Task.sleep(for: .milliseconds(10)) }
        await model.perform(stepID: "demote")
        #expect(model.hasFailedThisSession("demote"))
        #expect(!model.runsAutomatically(model.steps[0]), "not run again by itself in this session")

        actions.stub("demote", ItemRecord(outcome: .success, status: .done)) { system.setAdmin(false) }
        await model.perform(stepID: "demote") // Try again
        #expect(!model.hasFailedThisSession("demote"))
        #expect(model.steps[0].status == .completed)
        model.stop()
    }
}

// MARK: - Dock wait

@Suite struct DockWaitReportTests {
    private final class NoopRunner: ProcessRunning, @unchecked Sendable {
        func run(executable: String, arguments: [String], environment: [String: String]?,
                 timeout: Duration, lineHandler: (@Sendable (String) -> Void)?) async throws -> ProcessResult {
            ProcessResult(exitCode: 0, standardOutput: "", standardError: "", timedOut: false)
        }
    }

    private final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var value = Date(timeIntervalSince1970: 1_800_000_000)
        var now: Date { lock.withLock { value } }
        func advance(_ seconds: TimeInterval) { lock.withLock { value += seconds } }
    }

    private final class Reports: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [OnboardingWait?] = []
        func add(_ wait: OnboardingWait?) { lock.withLock { values.append(wait) } }
        var all: [OnboardingWait?] { lock.withLock { values } }
    }

    @Test func theDockReportsWhatItWaitsForAndTheTimeLeft() async {
        let clock = Clock()
        let board = OnboardingWaitBoard()
        let reports = Reports()
        let context = OnboardingActionContext(
            runner: NoopRunner(),
            desktopprPath: "/H/desktoppr", dockutilPath: "/H/dockutil", utilutiPath: "/H/utiluti",
            rootService: NoRoot(),
            fileExists: { $0 == "/Applications/Teams.app" },
            applicationPath: { _ in nil },
            openTarget: { _ in true },
            sleep: { _ in
                reports.add(board.wait)
                clock.advance(60)
            },
            waitBoard: board,
            now: { clock.now }
        )
        let item = OnboardingItem(id: "dock", kind: .dock(.init(
            strategies: [.add],
            items: ["/Applications/Microsoft Edge.app", "/Applications/Teams.app", "bundleid:com.example.chat"],
            waitForItemsTimeout: 300
        )))
        let record = await OnboardingActionRunner(context: context).perform(item, choice: .dock(.add))

        #expect(record.outcome == .success)
        let first = reports.all.first ?? nil
        #expect(first?.missing == ["Microsoft Edge", "com.example.chat"])
        #expect(first?.secondsLeft(at: Date(timeIntervalSince1970: 1_800_000_000)) == 300)
        #expect(first?.secondsLeft(at: Date(timeIntervalSince1970: 1_800_000_270)) == 30)
        #expect(first?.secondsLeft(at: Date(timeIntervalSince1970: 1_800_000_400)) == 0)
        #expect(reports.all.count == 5, "one report per wait until the timeout")
        #expect(board.wait == nil, "cleared once the step stops waiting")
    }

    @Test func displayNames() {
        #expect(OnboardingWait.displayName(for: "/Applications/Microsoft Edge.app") == "Microsoft Edge")
        #expect(OnboardingWait.displayName(for: "bundleid:com.example.chat") == "com.example.chat")
    }

    private struct NoRoot: OnboardingRootServicing {
        func fetchWallpaper(itemID: String, sourceIndex: Int) async throws -> String { "" }
        func demoteConsoleUser(itemID: String) async throws -> Bool { false }
    }
}
