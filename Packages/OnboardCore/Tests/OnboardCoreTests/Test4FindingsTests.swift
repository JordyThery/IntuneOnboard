import Foundation
import Testing
@testable import OnboardCLI
@testable import OnboardCore
@testable import OnboardUI

// Findings from the 1.4.0-test4 hardware test: a demotion that ran again
// each time the user became an administrator, Don't Wait and Continue from
// another card while the Dock waited, and a missing progress.json reported
// as provisioning in progress.

private func makeStore() -> StateStore {
    StateStore(rootDirectory: URL(filePath: NSTemporaryDirectory())
        .appending(path: "test4-\(UUID().uuidString)"))
}

/// Admin membership that a test or the scripted demotion can change.
private final class Admin: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Bool
    init(_ isAdmin: Bool) { value = isAdmin }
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

/// Records each action. The demotion makes the user standard; the Dock
/// reports a wait on the board and waits until it is asked to stop.
private final class Actions: OnboardingActing, @unchecked Sendable {
    private let lock = NSLock()
    private var log: [String] = []
    let admin: Admin
    let board: OnboardingWaitBoard?

    init(admin: Admin, board: OnboardingWaitBoard? = nil) {
        self.admin = admin
        self.board = board
    }

    var performed: [String] { lock.withLock { log } }

    func perform(_ item: OnboardingItem, choice: StepChoice?) async -> ItemRecord {
        lock.withLock { log.append(item.id) }
        switch item.kind {
        case .demoteUser:
            admin.set(false)
            return ItemRecord(outcome: .success, status: .done)
        case .dock:
            if let board {
                board.report(OnboardingWait(missing: ["Microsoft Edge"], deadline: .now + 300))
                for _ in 0..<500 where !board.isStopRequested {
                    try? await Task.sleep(for: .milliseconds(10))
                }
                board.report(nil)
            }
            return ItemRecord(outcome: .success, status: .done)
        default:
            return ItemRecord(outcome: .success, status: .done)
        }
    }
}

@MainActor
private func until(_ condition: () -> Bool) async {
    for _ in 0..<300 where !condition() {
        try? await Task.sleep(for: .milliseconds(10))
    }
}

private let demote = OnboardingItem(id: "demote", kind: .demoteUser(exclude: []), required: true)
private let welcome = OnboardingItem(id: "welcome", kind: .message, required: false)
private let dock = OnboardingItem(id: "dock", kind: .dock(.init(strategies: [.add], items: [])), required: false)

// MARK: - A demotion runs once

@Suite @MainActor struct DemotionRunsOnceTests {
    private func model(_ items: [OnboardingItem], store: StateStore, actions: Actions,
                       poll: Duration = .milliseconds(30)) async -> OnboardingViewModel {
        let engine = OnboardingEngine(items: items, store: store, probes: actions.admin.probes, actions: actions)
        let model = OnboardingViewModel(engine: engine)
        model.start(pollInterval: poll)
        await until { model.selectedID != nil }
        return model
    }

    /// test4: with the guide open, every Privileges elevation was undone
    /// within seconds. After a successful demotion, the step stays done.
    @Test func aDemotionDoesNotRunAgainWhenTheUserBecomesAnAdministratorAgain() async throws {
        let store = makeStore()
        let actions = Actions(admin: Admin(true))
        let model = await model([demote], store: store, actions: actions)
        await until { actions.performed == ["demote"] && !model.isWorking }

        actions.admin.set(true) // Privileges
        try? await Task.sleep(for: .milliseconds(300)) // about ten refreshes
        #expect(actions.performed == ["demote"], "not demoted again")
        #expect(model.steps.first?.status == .completed, "the card")
        #expect(model.completed.map(\.id) == ["demote"], "the count")
        #expect(model.allDone, "the marker")
        let saved = try #require(try store.loadUserState())
        #expect(saved.items["demote"]?.outcome == .success, "user.json")
        model.stop()
    }

    @Test func aDemotionStaysDoneAfterARelaunch() async {
        let store = makeStore()
        let first = Actions(admin: Admin(true))
        let running = await model([demote], store: store, actions: first)
        await until { first.performed == ["demote"] && !running.isWorking }
        running.stop()

        let again = Actions(admin: Admin(true)) // admin again at the next login
        let relaunched = await model([demote], store: store, actions: again)
        try? await Task.sleep(for: .milliseconds(200))
        #expect(again.performed.isEmpty)
        #expect(relaunched.steps.first?.status == .completed)
        #expect(!relaunched.runsAutomatically(relaunched.steps[0]))
        relaunched.stop()
    }

    /// A standard user at launch is stored as "not needed" at once, before
    /// the step opens, so a temporary elevation does not lead to a demotion.
    @Test func aStandardUserAtLaunchIsNotDemotedAfterBecomingAnAdministrator() async throws {
        let store = makeStore()
        let actions = Actions(admin: Admin(false))
        let model = await model([welcome, demote], store: store, actions: actions)
        #expect(model.selectedID == "welcome")
        let saved = try #require(try store.loadUserState())
        #expect(saved.items["demote"] == ItemRecord(outcome: .skipped, status: .notNeeded,
                                                    updatedAt: saved.items["demote"]?.updatedAt ?? .now))

        actions.admin.set(true)
        try? await Task.sleep(for: .milliseconds(100))
        model.select("demote")
        try? await Task.sleep(for: .milliseconds(200))
        #expect(!actions.performed.contains("demote"))
        #expect(model.steps.first { $0.id == "demote" }?.status == .completed)
        model.stop()
    }

    /// Skipping with Continue (or by opening another card) is not a
    /// finished demotion: the step runs when it is opened.
    @Test func aDemotionSkippedByTheUserStillRunsWhenOpened() async throws {
        let store = makeStore()
        let optionalDemote = OnboardingItem(id: "demote", kind: .demoteUser(exclude: []), required: false)
        let setup = OnboardingEngine(items: [welcome, optionalDemote], store: store,
                                     probes: Admin(true).probes, actions: Actions(admin: Admin(true)))
        _ = await setup.skip(itemID: "demote")
        #expect(try #require(try store.loadUserState()).skippedStepIDs == ["demote"])

        let actions = Actions(admin: Admin(true))
        let model = await model([welcome, optionalDemote], store: store, actions: actions)
        #expect(model.steps.first { $0.id == "demote" }?.status == .suggested)
        model.select("demote")
        await until { actions.performed.contains("demote") && !model.isWorking }
        #expect(actions.performed.contains("demote"))
        model.stop()
    }

    /// Only success and "not needed" count; other records, including a
    /// failure, leave the decision to the admin group.
    @Test func onlySuccessAndNotNeededFinishADemotion() async {
        #expect(OnboardingDerivation.isFinishedDemotion(ItemRecord(outcome: .success, status: .done)))
        #expect(OnboardingDerivation.isFinishedDemotion(ItemRecord(outcome: .skipped, status: .notNeeded)))
        #expect(!OnboardingDerivation.isFinishedDemotion(ItemRecord(outcome: .skipped, status: .skipped)))
        #expect(!OnboardingDerivation.isFinishedDemotion(ItemRecord(outcome: .failed, status: .failed)))
        #expect(!OnboardingDerivation.isFinishedDemotion(ItemRecord(outcome: .running, status: .running)))

        let failed = ItemRecord(outcome: .failed, status: .timedOut)
        #expect(await OnboardingDerivation.status(of: demote, record: failed, probes: Admin(true).probes) == .suggested,
                "a failed demotion is tried again")
        #expect(await OnboardingDerivation.status(of: demote, record: nil, probes: Admin(true).probes) == .suggested)
    }
}

// MARK: - Don't Wait and Continue from another card

@Suite @MainActor struct WaitFromAnotherCardTests {
    private func model(_ items: [OnboardingItem], actions: Actions) async -> OnboardingViewModel {
        let engine = OnboardingEngine(items: items, store: makeStore(), probes: actions.admin.probes, actions: actions)
        let model = OnboardingViewModel(engine: engine, waitBoard: actions.board)
        model.start(pollInterval: .seconds(3600))
        await until { model.selectedID != nil }
        return model
    }

    /// test4 check 6: Don't Wait pressed from Standard account. That card
    /// stays open and the demotion starts once the Dock is set up.
    @Test func dontWaitFromAnotherCardStartsThatStepAfterTheDock() async {
        let actions = Actions(admin: Admin(true), board: OnboardingWaitBoard())
        let model = await model([dock, demote], actions: actions)
        #expect(model.start(stepID: "dock", choice: .dock(.add)))
        await until { model.waiting != nil }
        model.select("demote")
        #expect(model.waiting != nil, "Don't Wait is offered on this card too")

        model.stopWaiting()
        await until { actions.performed == ["dock", "demote"] && !model.isWorking }
        #expect(actions.performed == ["dock", "demote"])
        #expect(model.selectedID == "demote")
        model.stop()
    }

    /// Continue on another card ends the wait; that card stays open, with
    /// no "required" notice, and starts by itself.
    @Test func continueOnAnotherCardKeepsItOpenAndStartsIt() async {
        let actions = Actions(admin: Admin(true), board: OnboardingWaitBoard())
        // Optional: before, Continue skipped it and opened "welcome".
        let optionalDemote = OnboardingItem(id: "demote", kind: .demoteUser(exclude: []), required: false)
        let model = await model([dock, optionalDemote, welcome], actions: actions)
        #expect(model.start(stepID: "dock", choice: .dock(.add)))
        await until { model.waiting != nil }
        model.select("demote")

        model.advance()
        await until { actions.performed == ["dock", "demote"] && !model.isWorking }
        #expect(actions.performed == ["dock", "demote"])
        #expect(model.selectedID == "demote")
        #expect(model.requiredNoticeStepID == nil)
        model.stop()
    }

    /// Continue on the Dock's own card still moves on once it is set up.
    @Test func continueOnTheDockCardStillMovesOn() async {
        let actions = Actions(admin: Admin(true), board: OnboardingWaitBoard())
        let model = await model([dock, welcome], actions: actions)
        #expect(model.selectedID == "dock")
        #expect(model.start(stepID: "dock", choice: .dock(.add)))
        await until { model.waiting != nil }

        model.advance()
        await until { actions.performed == ["dock", "welcome"] && !model.isWorking }
        #expect(model.selectedID == "welcome")
        model.stop()
    }
}

// MARK: - reset --device and a missing progress.json

@Suite struct NotStartedTests {
    @Test func noProgressFileIsNotStartedAndNotInProgress() {
        #expect(ProvisioningNews(snapshot: nil, dismissedRunAt: nil) == .notStarted)
        #expect(UserSessionGate.shouldPresent(deviceCompleted: false, provisioning: .notStarted))
        #expect(!UserSessionGate.shouldPresent(deviceCompleted: true, provisioning: .notStarted))
    }

    @Test func resetDeviceSaysHowToStartProvisioningNow() {
        #expect(Reset.deviceResetMessage.contains(
            "sudo launchctl kickstart -k system/be.jordythery.intuneonboard.daemon"))
    }
}
