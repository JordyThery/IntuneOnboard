import AppKit
import OnboardCore
import SwiftUI

/// The onboarding window: every step as a card, completed in place. The
/// active card holds the step's controls; Continue advances once it is done.
public struct OnboardingView: View {
    @State private var model: OnboardingViewModel
    private let onDismiss: (() -> Void)?

    public init(model: OnboardingViewModel, onDismiss: (() -> Void)? = nil) {
        _model = State(initialValue: model)
        self.onDismiss = onDismiss
    }

    private var accent: Color {
        model.accentHex.flatMap { Color(hexRGB: $0) } ?? .accentColor
    }

    public var body: some View {
        VStack(spacing: 0) {
            header

            // Shown once the steps are evaluated, so the first frame is not
            // an empty list.
            if model.steps.isEmpty {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { scroller in
                    ScrollView {
                        VStack(spacing: 10) {
                            ForEach(model.steps) { step in
                                StepCard(step: step, model: model)
                                    .id(step.id)
                            }
                        }
                        .padding(.horizontal, 26)
                        .padding(.bottom, 20)
                        .animation(.default, value: model.steps.map(\.status))
                    }
                    .onChange(of: model.selectedID) { _, selected in
                        guard let selected else { return }
                        withAnimation(.easeInOut(duration: 0.3)) {
                            scroller.scrollTo(selected, anchor: .center)
                        }
                    }
                }
            }

            Divider()

            footer
        }
        // Same size as the provisioning window. The ideal size prevents
        // SwiftUI from resizing the window after it is configured.
        .frame(minWidth: 800, idealWidth: 800, minHeight: 600, idealHeight: 600)
        .background(Color(.windowBackgroundColor))
        .tint(accent)
        .task { model.start() }
        .onDisappear { model.stop() }
    }

    // MARK: - Header

    private var header: some View {
        VStack(spacing: 9) {
            if model.isDryRun {
                DryRunBadge()
            }

            // The organization logo, or the app icon.
            if let logo = model.headerLogo {
                ItemIcon(spec: logo, size: 42)
            } else {
                Image(nsImage: NSApp.applicationIconImage ?? NSImage())
                    .resizable()
                    .frame(width: 42, height: 42)
            }

            Text(model.title)
                .font(.title2.weight(.semibold))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            if let message = model.message {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text(OnboardingStrings.doneCounter(
                completed: model.completed.count,
                total: model.steps.count
            ))
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .monospacedDigit()
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 18)
        .padding(.bottom, 16)
        .padding(.horizontal, 26)
    }

    // MARK: - Footer

    private var footer: some View {
        HStack {
            Text(ProvisioningStrings.credit)
                .font(.caption2)
                .foregroundStyle(.tertiary)

            Spacer()

            if model.allDone {
                Button(OnboardingStrings.done) {
                    onDismiss?()
                }
                .keyboardShortcut(.defaultAction)
            } else {
                // Always available except while a step runs: it moves on,
                // skips an optional step, or says a required one is required.
                Button(OnboardingStrings.continueButton) {
                    model.advance()
                }
                .disabled(!model.canContinue)
                .keyboardShortcut(model.canContinue && model.selectedStepIsDone ? .defaultAction : nil)
            }
        }
        .controlSize(.large)
        .padding(.horizontal, 22)
        .padding(.top, 14)
        // Extra bottom padding: the usable window height is slightly less
        // than the layout assumes, which clipped the button.
        .padding(.bottom, 28)
    }
}

// MARK: - Card

/// One step. Completed cards collapse; the active card shows the step's
/// controls; other cards can be opened in any order.
private struct StepCard: View {
    let step: StepState
    let model: OnboardingViewModel

    private var isDone: Bool { step.status == .completed }
    private var isActive: Bool { step.id == model.selectedID }
    /// The profile's text and icon, or the kind's built-in ones.
    private var presentation: StepPresentation { StepPresentation(item: step.item) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // A real button, so the keyboard (with Keyboard navigation on)
            // and VoiceOver can open any step, not only Continue.
            Button {
                if !isActive { model.select(step.id) }
            } label: {
                header
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(presentation.title))
            .accessibilityValue(accessibilityStatus)
            .accessibilityAddTraits(isActive ? .isSelected : [])

            if isActive {
                OnboardingStepBody(step: step, model: model)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 47)
            }
        }
        .padding(15)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(isActive ? AnyShapeStyle(.tint.opacity(0.55))
                                               : AnyShapeStyle(Color.primary.opacity(0.07)),
                                      lineWidth: 1)
                }
        }
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        // The card's padding opens it too, as before.
        .onTapGesture {
            if !isActive { model.select(step.id) }
        }
        // The open card's own controls stay separate elements.
        .accessibilityElement(children: .contain)
    }

    /// Done, or the required notice or failure shown on the open card.
    private var accessibilityStatus: Text {
        if isDone { return Text(OnboardingStrings.completedSection) }
        if isActive, model.requiredNoticeStepID == step.id { return Text(OnboardingStrings.requiredStep) }
        if isActive, let failure = OnboardingStrings.failure(for: step) { return Text(failure) }
        // `verbatim:` keeps the empty string out of the String Catalog.
        return Text(verbatim: "")
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 13) {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isDone ? AnyShapeStyle(Color.green.opacity(0.14))
                             : AnyShapeStyle(.tint.opacity(0.13)))
                .frame(width: 34, height: 34)
                .overlay {
                    if isDone {
                        Image(systemName: "checkmark")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.green)
                    } else {
                        ItemIcon(spec: presentation.icon, size: 20)
                    }
                }

            VStack(alignment: .leading, spacing: 3) {
                Text(presentation.title)
                    .font(.headline)
                    .foregroundStyle(isDone ? .secondary : .primary)
                // Full description only on the open card.
                if let subtitle = presentation.subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .lineLimit(isActive ? nil : 1)
                }
                if isActive, model.requiredNoticeStepID == step.id {
                    Label {
                        Text(OnboardingStrings.requiredStep)
                    } icon: {
                        Image(systemName: "exclamationmark.circle.fill")
                    }
                    .font(.subheadline)
                    .foregroundStyle(.orange)
                }
                if isActive, !isDone, let failure = OnboardingStrings.failure(for: step) {
                    // One localized sentence, so word order can vary.
                    Text(failure)
                        .font(.subheadline)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 8)

            if !isDone, !isActive {
                Image(systemName: "chevron.down.circle")
                    .font(.system(size: 18))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
    }
}

// MARK: - Previews

#Preview("Onboarding — demo") {
    OnboardingView(model: OnboardingViewModel(
        engine: DemoOnboarding.makeEngine(),
        accentHex: "#0F6CBD"
    ))
    .frame(width: 800, height: 600)
}
