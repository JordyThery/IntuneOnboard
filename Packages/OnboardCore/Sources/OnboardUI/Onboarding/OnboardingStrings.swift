import OnboardCore
import SwiftUI

/// Onboarding's built-in strings.
enum OnboardingStrings {
    /// Not localized. `onboarding.title` overrides it.
    static var defaultTitle: String { "Intune Onboard" }

    static var defaultMessage: String {
        .module(localized: "Configure your new Mac!", comment: "Subtitle under the product name in the sidebar, when the profile sets no message of its own.")
    }

    static var continueButton: LocalizedStringResource {
        .module("Continue", comment: "The primary button: accepts the current step and moves to the next one.")
    }
    static var done: LocalizedStringResource {
        .module("Done", comment: "The primary button once every step is finished; closes the window.")
    }
    static var completedSection: LocalizedStringResource {
        .module("Completed", comment: "Accessibility value on a finished step's card.")
    }
    /// Progress through the steps.
    static func doneCounter(completed: Int, total: Int) -> LocalizedStringResource {
        .module(
            "\(completed) of \(total) done",
            comment: "Progress under the onboarding title. The first number is how many steps are finished, the second is how many there are."
        )
    }
    /// VoiceOver label of a wallpaper thumbnail.
    static func wallpaperThumbnail(_ position: Int, of total: Int) -> LocalizedStringResource {
        .module(
            "Wallpaper \(position) of \(total)",
            comment: "VoiceOver label of a wallpaper thumbnail in the onboarding guide. The first number is the thumbnail's position, the second how many there are."
        )
    }
    static var working: LocalizedStringResource {
        .module("Working…", comment: "Shown while a step is being carried out.")
    }
    static var keepCurrent: LocalizedStringResource {
        .module("Keep current", comment: "Button that leaves the setting as the user already has it.")
    }
    static var currentDefault: LocalizedStringResource {
        .module("Current", comment: "Caption under the app icon that is already the default for this kind of file or link.")
    }
    static var openButtonFallback: LocalizedStringResource {
        .module("Open", comment: "Button that launches an app, when the profile gives no label of its own.")
    }
    static var confirm: LocalizedStringResource {
        .module("Confirm", comment: "Button that applies the setting shown.")
    }
    static var appsNotInstalled: LocalizedStringResource {
        .module("The apps for this step aren't installed on this Mac.", comment: "Explains why a step has nothing to do: none of the apps it manages are present.")
    }
    static var retry: LocalizedStringResource {
        .module("Try again", comment: "Button that re-runs a step that failed.")
    }
    static var requiredStep: LocalizedStringResource {
        .module("This step is required.", comment: "Shown on a step when the user presses Continue before finishing it; the step cannot be skipped.")
    }
    static var demoteButton: LocalizedStringResource {
        .module("Remove administrator rights", comment: "Button that turns the user's account into a standard account, when the profile gives no label of its own.")
    }

    /// One sentence, so translations control word order.
    static func waiting(for names: String, timeLeft: String) -> LocalizedStringResource {
        .module(
            "Waiting for \(names)… \(timeLeft)",
            comment: "Shown while a step waits for apps that are still being installed. The first variable is a list of app names (already joined, for example \"Microsoft Edge and Teams\"); the second is the time left, for example 4:30."
        )
    }

    /// A single sentence, so translations control word order.
    /// The red line under a failed step; nil when it has not failed. When
    /// the background service did not answer, a localized sentence replaces
    /// the English reason.
    static func failure(for step: StepState) -> LocalizedStringResource? {
        guard let record = step.record, record.outcome == .failed else { return nil }
        if record.status == .timedOut, step.item.usesRootService {
            return serviceDidNotAnswer
        }
        return record.message.map { failure(message: $0) }
    }
    static var serviceDidNotAnswer: LocalizedStringResource {
        .module("Intune Onboard's background service didn't answer. Try again.", comment: "Shown under a failed step when the app's background service did not answer in time.")
    }
    static var dontWait: LocalizedStringResource {
        .module("Don't Wait", comment: "Link next to the countdown while the Dock step waits for apps that are still being installed. Sets up the Dock now, without the missing apps.")
    }
    static func waitingForStep(_ title: String) -> LocalizedStringResource {
        .module("Waiting for “\(title)” to finish.", comment: "Shown on a step the user opened while another step is still running. The variable is that step's title.")
    }
    static func failure(message: String) -> LocalizedStringResource {
        .module("This step didn't finish: \(message)", comment: "Shown under a failed step. The variable is the reason, which comes from the system and is not translated.")
    }

    static func dockStrategyLabel(_ action: OnboardingItem.DockStrategy) -> LocalizedStringResource {
        switch action {
        case .keep:
            .module("Keep the current Dock", comment: "Choice: leave the Dock exactly as it is.")
        case .add:
            .module("Add recommended items to current Dock", comment: "Choice: keep what is in the Dock and add the company's apps to it.")
        case .replace:
            .module("Replace current Dock with recommendation", comment: "Choice: clear the Dock and put the company's apps in it.")
        }
    }

    /// The Dock result with counts.
    static func dockOutcome(added: Int, skipped: Int) -> LocalizedStringResource {
        .module(
            "Done (\(added) added, \(skipped) skipped)",
            comment: "Result of the Dock step. The first number is how many apps were added, the second how many were skipped because they are not installed."
        )
    }

    // MARK: Built-in step text, used when the profile sets none

    static func defaultStepTitle(_ kind: StepKindText) -> LocalizedStringResource {
        switch kind {
        case .message:
            .module("Information", comment: "Title of an informational onboarding step, when the profile sets no title.")
        case .wallpaper:
            .module("Wallpaper", comment: "Title of the onboarding step that sets the desktop picture, when the profile sets no title.")
        case .dock:
            .module("Dock", comment: "Title of the onboarding step that sets up the Dock, when the profile sets no title. The Dock is the macOS app bar.")
        case .defaultApps:
            .module("Default apps", comment: "Title of the onboarding step that chooses which apps open links and files, when the profile sets no title.")
        case .demoteUser:
            .module("Standard account", comment: "Title of the onboarding step that turns the user's account into a standard account without administrator rights, when the profile sets no title.")
        case .openNamed(let name):
            .module("Open \(name)", comment: "Title of the onboarding step that opens an app or website, when the profile sets no title. The variable is the app's name or the website's address.")
        case .openApp:
            .module("Open app", comment: "Title of the onboarding step that opens an app whose name is not known, when the profile sets no title.")
        case .openWebsite:
            .module("Open website", comment: "Title of the onboarding step that opens a website, when the profile sets no title and the address has no host name.")
        }
    }

    /// nil: the kind has no built-in subtitle.
    static func defaultStepSubtitle(_ kind: StepKindText) -> LocalizedStringResource? {
        switch kind {
        case .message:
            nil
        case .wallpaper:
            .module("Set the picture on your desktop.", comment: "Description of the wallpaper onboarding step, when the profile sets none.")
        case .dock:
            .module("Add the recommended apps to your Dock.", comment: "Description of the Dock onboarding step, when the profile sets none.")
        case .defaultApps:
            .module("Choose the apps that open your links and files.", comment: "Description of the default-apps onboarding step, when the profile sets none.")
        case .demoteUser:
            .module("Remove the administrator rights from your account.", comment: "Description of the onboarding step that turns the user's account into a standard account, when the profile sets none.")
        case .openNamed(let name):
            .module("Open \(name) and sign in.", comment: "Description of the onboarding step that opens an app or website, when the profile sets none. The variable is the app's name or the website's address.")
        case .openApp:
            .module("Open the app and sign in.", comment: "Description of the onboarding step that opens an app whose name is not known, when the profile sets none.")
        case .openWebsite:
            .module("Open the website and sign in.", comment: "Description of the onboarding step that opens a website without a host name, when the profile sets none.")
        }
    }
}

/// Which built-in text a step uses.
enum StepKindText: Equatable {
    case message
    case wallpaper
    case dock
    case defaultApps
    case demoteUser
    /// An `open` step whose app name or website host is known.
    case openNamed(String)
    case openApp
    case openWebsite
}
