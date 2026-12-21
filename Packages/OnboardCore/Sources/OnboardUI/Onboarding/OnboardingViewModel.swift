import Foundation
import OnboardCore
import Observation

/// Drives the onboarding view: one step is active, and Continue moves on.
@MainActor
@Observable
public final class OnboardingViewModel {
    public private(set) var steps: [StepState] = []
    public private(set) var selectedID: String?
    /// The step whose action is running; only its card shows a spinner.
    public private(set) var workingStepID: String?
    /// The completion marker is written. Continue becomes Done, and the
    /// window can close; skipped steps can still be opened until then.
    public private(set) var isGuideComplete = false
    /// Continue was pressed on this required, unfinished step; its card
    /// says that it is required.
    public private(set) var requiredNoticeStepID: String?
    /// What the running step waits for, such as apps that are still being
    /// installed for the Dock.
    public private(set) var waiting: OnboardingWait?

    /// True while an action runs.
    public var isWorking: Bool { workingStepID != nil }

    /// Branding.
    public let title: String
    public let message: String?
    public let accentHex: String?
    /// Shown above the title; nil shows the app icon.
    public let headerLogo: IconSpec?
    /// Opened when the user presses Done.
    public let launchOnCompletion: OnboardingItem.OpenTarget?
    /// `dryRun`: actions are simulated and Done opens nothing.
    public let isDryRun: Bool

    private let engine: OnboardingEngine
    private let waitBoard: OnboardingWaitBoard?
    private var refreshTask: Task<Void, Never>?
    /// Steps whose action failed in this app session. A failed automatic
    /// demotion is not run again by itself until the next launch; the step
    /// offers Try again instead.
    private var failedThisSession: Set<String> = []

    public init(
        engine: OnboardingEngine,
        title: LocalizedText? = nil,
        message: LocalizedText? = nil,
        accentHex: String? = nil,
        headerLogo: IconSpec? = nil,
        launchOnCompletion: OnboardingItem.OpenTarget? = nil,
        isDryRun: Bool = false,
        waitBoard: OnboardingWaitBoard? = nil
    ) {
        self.engine = engine
        self.title = title?.resolved() ?? OnboardingStrings.defaultTitle
        self.message = message?.resolved() ?? OnboardingStrings.defaultMessage
        self.accentHex = accentHex
        self.headerLogo = headerLogo
        self.launchOnCompletion = launchOnCompletion
        self.isDryRun = isDryRun
        self.waitBoard = waitBoard
    }

    // MARK: - Derived collections

    public var selected: StepState? {
        steps.first { $0.id == selectedID }
    }

    /// Steps still to do, in configuration order.
    public var suggested: [StepState] {
        steps.filter { $0.status != .completed }
    }

    /// Completed steps, shown collapsed.
    public var completed: [StepState] {
        steps.filter { $0.status == .completed }
    }

    /// Continue works on every step except while an action runs: it moves
    /// on from a finished step, skips an optional one, and stays on a
    /// required one.
    public var canContinue: Bool {
        selected != nil && !isWorking
    }

    /// The selected step is finished, so Continue is the expected action
    /// and gets the Return key.
    public var selectedStepIsDone: Bool {
        guard let selected else { return false }
        return selected.status == .completed || selected.status == .canContinue
    }

    /// Continue has become Done: same rule as the completion marker.
    public var allDone: Bool {
        !steps.isEmpty && isGuideComplete
    }

    /// Whether a demotion step runs by itself when it opens: automatic
    /// mode, still an administrator, and not already failed in this
    /// session. A failure from an earlier session is tried again.
    public func runsAutomatically(_ step: StepState) -> Bool {
        guard case .demoteUser = step.item.kind else { return false }
        return step.status == .suggested
            && step.item.mode == .automatic
            && !failedThisSession.contains(step.id)
    }

    /// The step failed in this session and offers Try again.
    public func hasFailedThisSession(_ id: String) -> Bool {
        failedThisSession.contains(id)
    }

    // MARK: - Lifecycle

    /// Evaluates the steps, then re-evaluates periodically so external
    /// changes (such as a validatePath file appearing) are picked up.
    public func start(pollInterval: Duration = .seconds(3)) {
        guard refreshTask == nil else { return }
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: pollInterval)
            }
        }
    }

    public func stop() {
        refreshTask?.cancel()
        refreshTask = nil
    }

    // MARK: - Intents

    /// Performs a step. The step id is passed by the step's own view, so
    /// an action always runs for the step it belongs to, even if the
    /// selection has changed meanwhile. `choice` is the user's selection,
    /// or nil to confirm a single value.
    public func perform(stepID: String, choice: StepChoice? = nil) async {
        guard !isWorking, steps.contains(where: { $0.id == stepID }) else {
            OnboardLog.app.notice("onboarding \(stepID, privacy: .public): request ignored — another step is running")
            return
        }
        OnboardLog.app.notice("onboarding \(stepID, privacy: .public): requested\(choice.map { " (\(Self.describe($0)))" } ?? "", privacy: .public)")
        workingStepID = stepID
        if requiredNoticeStepID == stepID { requiredNoticeStepID = nil }
        let watcher = watchWaitBoard()
        steps = await engine.perform(itemID: stepID, choice: choice)
        watcher?.cancel()
        waiting = nil
        workingStepID = nil
        if steps.first(where: { $0.id == stepID })?.record?.outcome == .failed {
            failedThisSession.insert(stepID)
        } else {
            failedThisSession.remove(stepID)
        }
        isGuideComplete = await engine.isComplete
    }

    /// The current Dock, for the preview.
    public func currentDockItems() async -> [String] {
        await engine.currentDockItems()
    }

    /// Marks a `manual` `open` step as done.
    public func markDone() async {
        guard let selectedID, !isWorking else { return }
        steps = await engine.markDone(itemID: selectedID)
        isGuideComplete = await engine.isComplete
    }

    /// Continue. A finished step moves on; an unfinished optional step is
    /// skipped and the guide moves on; an unfinished required step stays
    /// selected and says that it is required. Continue never returns to a
    /// skipped step and never starts a step.
    public func advance() {
        guard let current = selected, !isWorking else { return }
        let finished = current.status == .completed || current.status == .canContinue
        if !finished, current.item.required {
            requiredNoticeStepID = current.id
            OnboardLog.app.notice("onboarding \(current.id, privacy: .public): Continue pressed on a required step that is not done — staying")
            return
        }
        guard let next = Self.nextStep(after: current.id, in: steps) else { return }
        select(next.id)
    }

    /// The next step to do after `id`, in configuration order and wrapping
    /// round: unfinished and not skipped. nil when none is left.
    nonisolated static func nextStep(after id: String, in steps: [StepState]) -> StepState? {
        guard let index = steps.firstIndex(where: { $0.id == id }) else {
            return steps.first { $0.status == .suggested && !$0.isSkipped }
        }
        let ordered = steps[(index + 1)...] + steps[..<index]
        return ordered.first { $0.status == .suggested && !$0.isSkipped }
    }

    public func select(_ id: String) {
        leaveSelectedStep(for: id)
        if requiredNoticeStepID != id { requiredNoticeStepID = nil }
        selectedID = id
    }

    /// Moving to another step while the selected one is unfinished skips
    /// it, so the completion marker can be written without it. Only
    /// optional steps can be skipped; the engine ignores required ones.
    private func leaveSelectedStep(for nextID: String) {
        guard let leaving = selected, leaving.id != nextID, !isWorking,
              leaving.status == .suggested, leaving.record?.outcome != .running
        else { return }
        let engine = engine
        Task { [weak self] in
            let updated = await engine.skip(itemID: leaving.id)
            let complete = await engine.isComplete
            // A step started in the meantime publishes its own result.
            guard let self, !self.isWorking else { return }
            self.steps = updated
            self.isGuideComplete = complete
        }
    }

    private func refresh() async {
        // Not while an action runs.
        guard !isWorking else { return }
        let updated = await engine.refresh()
        let complete = await engine.isComplete
        // A step may have started while the engine was evaluating.
        guard !isWorking else { return }
        steps = updated
        isGuideComplete = complete
        // Selection changes only when the user selects or continues; a
        // refresh only fills an empty or removed selection.
        let selectionIsValid = selectedID.map { id in steps.contains { $0.id == id } } ?? false
        if !selectionIsValid {
            selectedID = suggested.first?.id ?? steps.first?.id
        }
    }

    /// Copies the action's wait report into `waiting` while it runs.
    private func watchWaitBoard() -> Task<Void, Never>? {
        guard let waitBoard else { return nil }
        return Task { [weak self] in
            while !Task.isCancelled {
                self?.waiting = waitBoard.wait
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    private nonisolated static func describe(_ choice: StepChoice) -> String {
        switch choice {
        case .keepCurrent: "keep current"
        case .wallpaper(let index): "wallpaper \(index + 1)"
        case .dock(let strategy): "dock \(strategy.rawValue)"
        case .defaultApps(let picks): "default apps \(picks.keys.sorted().joined(separator: ", "))"
        }
    }
}
