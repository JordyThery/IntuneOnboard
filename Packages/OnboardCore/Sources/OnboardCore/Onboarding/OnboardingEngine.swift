import Foundation

/// A step with its status and last record, as shown in the UI.
public struct StepState: Equatable, Sendable, Identifiable {
    public let item: OnboardingItem
    public let status: StepStatus
    public let record: ItemRecord?
    /// The user moved past this optional step without finishing it.
    /// Continue does not return to it; the user can still open it.
    public let isSkipped: Bool

    public var id: String { item.id }

    public init(item: OnboardingItem, status: StepStatus, record: ItemRecord?, isSkipped: Bool = false) {
        self.item = item
        self.status = status
        self.record = record
        self.isSkipped = isSkipped
    }
}

/// Performs one step. Abstracted so the engine is testable.
public protocol OnboardingActing: Sendable {
    func perform(_ item: OnboardingItem, choice: StepChoice?) async -> ItemRecord
}

/// Runs onboarding for the signed-in user, in the app process: evaluates each
/// step, performs steps on request, saves records and writes the completion
/// marker.
public actor OnboardingEngine {
    private let items: [OnboardingItem]
    private let store: StateStore
    private let probes: OnboardingProbes
    private let actions: OnboardingActing

    private var state: UserState
    /// `dryRun`: the store is temporary, so nothing is saved for real.
    private let isDryRun: Bool
    /// Steps left running by an earlier session are reset once, at the
    /// first refresh. Not in `init`: a second engine created for the same
    /// user must not touch a step that is running now.
    private var clearedInterruptedSteps = false

    public init(
        items: [OnboardingItem],
        store: StateStore = .forCurrentUser(),
        probes: OnboardingProbes,
        actions: OnboardingActing,
        isDryRun: Bool = false
    ) {
        self.items = items
        self.store = store
        self.probes = probes
        self.actions = actions
        self.isDryRun = isDryRun
        self.state = (try? store.loadUserState() ?? nil) ?? UserState()
    }

    /// The completion marker is written: Continue becomes Done.
    public var isComplete: Bool {
        state.completedAt != nil
    }

    /// Re-evaluates every step. Called at launch and after each step.
    public func refresh() async -> [StepState] {
        clearInterruptedStepsOnce()
        var states: [StepState] = []
        for item in items {
            var record = state.items[item.id]
            let status = await OnboardingDerivation.status(
                of: item,
                record: record,
                probes: probes
            )

            // A step already in its desired state is recorded as skipped,
            // since the marker is based on records.
            if status == .completed, record?.outcome.isTerminal != true {
                record = ItemRecord(outcome: .skipped, status: .notNeeded)
                state.items[item.id] = record
                persist()
            }

            // A failed step that the system now shows as done, for step
            // types whose result is measured reliably: the measured state
            // wins, so the card, the count, user.json and the marker agree.
            // For example, a demotion whose reply was lost while the account
            // did become a standard account.
            if status == .completed, let failed = record, failed.outcome == .failed,
               OnboardingDerivation.measuresResultReliably(item) {
                record = ItemRecord(outcome: .success, status: .done)
                state.items[item.id] = record
                persist()
                OnboardLog.app.notice("""
                onboarding \(item.id, privacy: .public): recorded as failed\
                \(failed.message.map { " (" + $0 + ")" } ?? "", privacy: .public), \
                but the system shows it done — recorded as done
                """)
            }

            // An opened app or page that the user has now finished (its
            // `validatePath` exists) is stored as done, not as waiting.
            if status == .completed, let opened = record,
               opened.outcome == .success, opened.status == .awaitingUser {
                record = ItemRecord(outcome: .success, status: .done, detail: opened.detail)
                state.items[item.id] = record
                persist()
                OnboardLog.app.notice("onboarding \(item.id, privacy: .public): done")
            }

            states.append(StepState(
                item: item,
                status: status,
                record: record,
                isSkipped: !item.required && state.skippedStepIDs.contains(item.id)
            ))
        }
        writeMarkerIfEarned(states)
        return states
    }

    /// Performs one step and returns all steps re-evaluated.
    public func perform(itemID: String, choice: StepChoice? = nil) async -> [StepState] {
        guard let item = items.first(where: { $0.id == itemID }), item.enabled else {
            return await refresh()
        }

        state.items[itemID] = ItemRecord(outcome: .running, status: runningStatus(for: item.kind))
        // Run now, so no longer skipped. Moving past it unfinished again
        // skips it again.
        state.skippedStepIDs.removeAll { $0 == itemID }
        persist()
        OnboardLog.app.notice("onboarding \(itemID, privacy: .public): starting")

        let record = await actions.perform(item, choice: choice)
        state.items[itemID] = record
        persist()
        // An `open` step's success means the app or page opened; the step
        // is done once the user has finished there.
        let outcome = record.outcome == .success && record.status == .awaitingUser
            ? "opened — waiting for the user"
            : record.outcome.rawValue
        OnboardLog.app.notice("""
        onboarding \(itemID, privacy: .public): \(outcome, privacy: .public)\
        \(record.message.map { " — " + $0 } ?? "", privacy: .public)
        """)

        return await refresh()
    }

    /// The current Dock, for the preview.
    public func currentDockItems() async -> [String] {
        await probes.currentDockItems()
    }

    /// The user moved to another step without finishing this one. An
    /// optional step then counts as gone through for the marker; a required
    /// step cannot be skipped. Does not change the step's status.
    public func skip(itemID: String) async -> [StepState] {
        guard let item = items.first(where: { $0.id == itemID }), item.enabled, !item.required,
              !state.skippedStepIDs.contains(itemID)
        else {
            return await refresh()
        }
        state.skippedStepIDs.append(itemID)
        persist()
        OnboardLog.app.notice("onboarding \(itemID, privacy: .public): skipped by the user")
        return await refresh()
    }

    /// Marks a `manual` `open` step as done.
    public func markDone(itemID: String) async -> [StepState] {
        guard let item = items.first(where: { $0.id == itemID }),
              case .open(_, .manual) = item.kind
        else {
            return await refresh()
        }
        state.items[itemID] = ItemRecord(outcome: .success, status: .done)
        persist()
        return await refresh()
    }

    // MARK: - Marker

    /// Written once the user has gone through every step, and every
    /// required step has succeeded or was already done. Optional steps
    /// count too, so a guide without required steps is not complete before
    /// its first step has run.
    private func writeMarkerIfEarned(_ states: [StepState]) {
        guard state.completedAt == nil else { return }
        let requiredIDs = items.filter(\.required).map(\.id)
        guard MarkerLogic.markerEligible(requiredIDs: requiredIDs, records: state.items) else {
            return
        }
        guard states.allSatisfy(isGoneThrough) else { return }
        state.completedAt = .now
        persist()
        OnboardLog.app.notice("onboarding: user completion marker written\(self.isDryRun ? " (dry run, not saved)" : "", privacy: .public)")
    }

    /// A step that was running when the app quit has no result. It goes
    /// back to not started, so it is offered again instead of staying
    /// "running" in `user.json`.
    private func clearInterruptedStepsOnce() {
        guard !clearedInterruptedSteps else { return }
        clearedInterruptedSteps = true
        let interrupted = state.items.filter { $0.value.outcome == .running }.map(\.key).sorted()
        guard !interrupted.isEmpty else { return }
        for id in interrupted { state.items[id] = nil }
        persist()
        OnboardLog.app.notice("onboarding: \(interrupted.joined(separator: ", "), privacy: .public) did not finish before the app quit — offered again")
    }

    /// Done, kept as it is, not needed, or (optional steps only) skipped
    /// by the user. A success record counts even if the user later undid
    /// the change, such as picking another wallpaper.
    private func isGoneThrough(_ step: StepState) -> Bool {
        switch step.status {
        case .completed, .canContinue:
            return true
        case .suggested:
            if let outcome = step.record?.outcome, outcome == .success || outcome == .skipped {
                return true
            }
            return !step.item.required && state.skippedStepIDs.contains(step.id)
        }
    }

    private func runningStatus(for kind: OnboardingItem.Kind) -> StatusKind {
        switch kind {
        case .wallpaper: .downloading
        case .message, .dock, .defaultApps, .demoteUser: .running
        case .open: .awaitingUser
        }
    }

    /// Updates only the fields this engine owns, preserving other changes
    /// made to the file during the session (such as a provisioning dismissal).
    private func persist() {
        do {
            var onDisk = (try? store.loadUserState() ?? nil) ?? UserState()
            onDisk.schemaVersion = state.schemaVersion
            onDisk.items = state.items
            onDisk.completedAt = state.completedAt
            onDisk.appliedWallpaperSHA256 = state.appliedWallpaperSHA256
            onDisk.skippedStepIDs = state.skippedStepIDs
            try store.saveUserState(onDisk)
        } catch {
            OnboardLog.app.error("user state save failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
