import AppKit
import OnboardCore

/// What an onboarding step shows: the profile's title, subtitle and icon, or
/// the kind's built-in ones. An id is never shown.
struct StepPresentation: Equatable {
    let title: String
    let subtitle: String?
    let icon: IconSpec

    /// - Parameters:
    ///   - locale: resolves the built-in text in this language; nil uses the
    ///     app's language. For tests.
    ///   - appName: the display name of an installed app; injectable for tests.
    init(
        item: OnboardingItem,
        preferredLanguages: [String] = Locale.preferredLanguages,
        locale: Locale? = nil,
        appName: (OnboardingItem.OpenTarget) -> String? = StepPresentation.installedAppName
    ) {
        let kindText = Self.kindText(for: item.kind, appName: appName)
        title = Self.configured(item.title, preferredLanguages)
            ?? resolve(OnboardingStrings.defaultStepTitle(kindText), locale: locale)
        subtitle = Self.configured(item.subtitle, preferredLanguages)
            ?? OnboardingStrings.defaultStepSubtitle(kindText).map { resolve($0, locale: locale) }
        icon = item.icon ?? Self.defaultIcon(for: item.kind)
    }

    static func kindText(
        for kind: OnboardingItem.Kind,
        appName: (OnboardingItem.OpenTarget) -> String?
    ) -> StepKindText {
        switch kind {
        case .message: return .message
        case .wallpaper: return .wallpaper
        case .dock: return .dock
        case .defaultApps: return .defaultApps
        case .demoteUser: return .demoteUser
        case .open(let target, _):
            if let name = openTargetName(target, appName: appName) {
                return .openNamed(name)
            }
            if case .url(let url) = target, ["http", "https"].contains(url.scheme?.lowercased()) {
                return .openWebsite
            }
            return .openApp
        }
    }

    /// The app's name, or a website's host without `www.`.
    static func openTargetName(
        _ target: OnboardingItem.OpenTarget,
        appName: (OnboardingItem.OpenTarget) -> String?
    ) -> String? {
        if let name = appName(target), !name.isEmpty { return name }
        switch target {
        case .bundleID:
            // Not installed yet: the bundle id is not a name.
            return nil
        case .path(let path):
            // `/Applications/Company Portal.app` → `Company Portal`.
            let file = URL(filePath: path).lastPathComponent
            let name = file.hasSuffix(".app") ? String(file.dropLast(4)) : file
            return name.isEmpty || name == "/" ? nil : name
        case .url(let url):
            guard ["http", "https"].contains(url.scheme?.lowercased()),
                  var host = url.host(), !host.isEmpty
            else { return nil }
            if host.lowercased().hasPrefix("www.") { host.removeFirst(4) }
            return host
        }
    }

    static func defaultIcon(for kind: OnboardingItem.Kind) -> IconSpec {
        switch kind {
        case .message: return .symbol("info.circle")
        case .wallpaper: return .symbol("photo")
        case .dock: return .symbol("dock.rectangle")
        case .defaultApps: return .symbol("checkmark.rectangle.stack")
        case .demoteUser: return .symbol("person.crop.circle.badge.checkmark")
        case .open(let target, _):
            switch target {
            // The app's own icon; ItemIcon shows a placeholder until it is installed.
            case .bundleID(let identifier): return .bundleID(identifier)
            case .path(let path): return .path(path)
            case .url(let url):
                return ["http", "https"].contains(url.scheme?.lowercased())
                    ? .symbol("globe") : .symbol("arrow.up.forward.app")
            }
        }
    }

    /// The installed app's name for a bundle id, path or non-web URL.
    static func installedAppName(_ target: OnboardingItem.OpenTarget) -> String? {
        let workspace = NSWorkspace.shared
        let appURL: URL?
        switch target {
        case .bundleID(let identifier):
            appURL = workspace.urlForApplication(withBundleIdentifier: identifier)
        case .path(let path):
            appURL = path.hasSuffix(".app") && FileManager.default.fileExists(atPath: path)
                ? URL(filePath: path) : nil
        case .url(let url):
            // A web address is named by its host; another scheme by its app.
            appURL = ["http", "https"].contains(url.scheme?.lowercased())
                ? nil : workspace.urlForApplication(toOpen: url)
        }
        guard let appURL else { return nil }
        let name = FileManager.default.displayName(atPath: appURL.path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    /// Blank text counts as not set.
    private static func configured(_ text: LocalizedText?, _ languages: [String]) -> String? {
        guard let value = text?.resolved(preferredLanguages: languages),
              !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        return value
    }
}

extension ProvisioningDisplay.Row {
    /// The configured title, or the kind's built-in one.
    var displayTitle: String { displayTitle(locale: nil) }

    func displayTitle(locale: Locale?) -> String {
        title ?? resolve(ProvisioningStrings.defaultRowTitle(kind), locale: locale)
    }

    /// The configured icon, or the kind's built-in one.
    var displayIcon: IconSpec {
        if let icon { return icon }
        switch kind {
        case .installomator, .unknown: return .symbol("app.dashed")
        case .script: return .symbol("gearshape")
        case .wait: return .symbol("hourglass")
        case .awaitPath: return .symbol("magnifyingglass")
        }
    }
}

private func resolve(_ resource: LocalizedStringResource, locale: Locale?) -> String {
    var resource = resource
    if let locale { resource.locale = locale }
    return String(localized: resource)
}
