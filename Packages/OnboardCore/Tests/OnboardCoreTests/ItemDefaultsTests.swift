import AppKit
import Foundation
import Testing
@testable import OnboardCore
@testable import OnboardUI

/// Steps and provisioning items without a title, subtitle or icon show the
/// kind's built-in ones, translated, and never their id.
@Suite struct ItemDefaultsTests {
    private static let languages = ["en", "nl", "fr", "de", "sv", "es", "it"]

    private static let kinds: [(id: String, kind: OnboardingItem.Kind)] = [
        ("welcome", .message),
        ("wallpaper", .wallpaper(.init(sources: [.path("/Library/Desktop Pictures/Company.heic")]))),
        ("dock", .dock(.init(items: ["/Applications/Safari.app"]))),
        ("defaults", .defaultApps(.init(browsers: ["com.apple.Safari"]))),
        ("portal", .open(target: .bundleID("com.example.portal"), completion: .manual)),
        ("intranet", .open(target: .url(URL(string: "https://www.example.com/start")!), completion: .manual)),
        ("guide", .open(target: .path("/Applications/Company Portal.app"), completion: .manual)),
        ("demote", .demoteUser(exclude: [])),
    ]

    private func presentation(
        _ kind: OnboardingItem.Kind,
        id: String = "step",
        in language: String = "en",
        appName: (OnboardingItem.OpenTarget) -> String? = { _ in nil }
    ) -> StepPresentation {
        StepPresentation(
            item: OnboardingItem(id: id, kind: kind),
            preferredLanguages: [language],
            locale: Locale(identifier: language),
            appName: appName
        )
    }

    // MARK: Onboarding titles

    @Test func untitledStepsShowTheBuiltInTitleInEnglish() {
        let titles = Self.kinds.map { presentation($0.kind, id: $0.id).title }
        #expect(titles == [
            "Information",
            "Wallpaper",
            "Dock",
            "Default apps",
            "Open app",
            "Open example.com",
            "Open Company Portal",
            "Standard account",
        ])
    }

    @Test func untitledStepsShowTheBuiltInTitleInDutch() {
        let titles = Self.kinds.map { presentation($0.kind, id: $0.id, in: "nl").title }
        #expect(titles == [
            "Informatie",
            "Bureaubladachtergrond",
            "Dock",
            "Standaardapps",
            "App openen",
            "Open example.com",
            "Open Company Portal",
            "Standaardaccount",
        ])
    }

    /// Every language has its own text; a failed lookup would return English.
    @Test(arguments: ["fr", "de", "sv", "es", "it"])
    func untitledStepsAreTranslated(language: String) {
        // The same word in English: Dock everywhere, Information in Swedish.
        for (id, kind) in Self.kinds where id != "dock" && !(id == "welcome" && language == "sv") {
            let english = presentation(kind, id: id).title
            let translated = presentation(kind, id: id, in: language).title
            #expect(translated != english, "\(id) in \(language)")
        }
        #expect(presentation(.dock(.init(items: [])), in: "de").title == "Dock")
    }

    @Test(arguments: languages)
    func noStepEverShowsItsID(language: String) {
        // Ids that can't match a real title, unlike `wallpaper` or `dock`.
        for (id, kind) in Self.kinds {
            let shown = presentation(kind, id: "profile-id-\(id)", in: language)
            #expect(!shown.title.contains("profile-id"), "\(id) in \(language)")
            #expect(!(shown.subtitle ?? "").contains("profile-id"), "\(id) in \(language)")
            #expect(!shown.title.isEmpty)
        }
    }

    /// The open kind uses the installed app's name.
    @Test func openStepsAreNamedAfterTheInstalledApp() {
        let kind = OnboardingItem.Kind.open(target: .bundleID("com.microsoft.edgemac"), completion: .manual)
        let shown = presentation(kind, in: "nl", appName: { _ in "Microsoft Edge" })
        #expect(shown.title == "Open Microsoft Edge")
        #expect(shown.subtitle == "Open Microsoft Edge en meld je aan.")

        let english = presentation(kind, appName: { _ in "Microsoft Edge" })
        #expect(english.title == "Open Microsoft Edge")
        #expect(english.subtitle == "Open Microsoft Edge and sign in.")
    }

    /// A web address without a host has no name to show.
    @Test func openStepsWithoutANameUseAGenericTitle() {
        let bundle = presentation(.open(target: .bundleID("com.example.app"), completion: .manual))
        #expect(bundle.title == "Open app")
        #expect(bundle.subtitle == "Open the app and sign in.")

        let web = presentation(.open(target: .url(URL(string: "https:/nohost")!), completion: .manual))
        #expect(web.title == "Open website")
        #expect(web.subtitle == "Open the website and sign in.")
    }

    /// The profile's text wins over the built-in text, and is localized.
    @Test func configuredTextOverridesTheDefaults() {
        let item = OnboardingItem(
            id: "wallpaper",
            kind: .wallpaper(.init(sources: [.path("/x.heic")])),
            title: LocalizedText(localized: ["en": "Pick a picture", "nl": "Kies een afbeelding"]),
            subtitle: LocalizedText(plain: "Company images"),
            icon: .symbol("star")
        )
        let shown = StepPresentation(item: item, preferredLanguages: ["nl"], locale: Locale(identifier: "nl"))
        #expect(shown.title == "Kies een afbeelding")
        #expect(shown.subtitle == "Company images")
        #expect(shown.icon == .symbol("star"))
    }

    /// demoteUser has no counterpart in Apple Business Onboard; its built-in
    /// text is translated into every language.
    @Test(arguments: ["fr", "de", "sv", "es", "it"])
    func untitledDemoteStepIsTranslated(language: String) {
        let english = presentation(.demoteUser(exclude: []))
        let translated = presentation(.demoteUser(exclude: []), in: language)
        #expect(translated.title != english.title, "\(language)")
        #expect(translated.subtitle != english.subtitle, "\(language)")
        #expect(translated.subtitle != nil)
    }

    @Test func blankTitlesCountAsMissing() {
        let item = OnboardingItem(id: "dock", kind: .dock(.init(items: [])), title: LocalizedText(plain: " "), subtitle: LocalizedText(plain: ""))
        let shown = StepPresentation(item: item, preferredLanguages: ["en"], locale: Locale(identifier: "en"))
        #expect(shown.title == "Dock")
        #expect(shown.subtitle == "Add the recommended apps to your Dock.")
    }

    // MARK: Onboarding subtitles and icons

    @Test func untitledStepsShowTheBuiltInSubtitle() {
        let subtitles = Self.kinds.map { presentation($0.kind, id: $0.id).subtitle }
        #expect(subtitles == [
            nil,
            "Set the picture on your desktop.",
            "Add the recommended apps to your Dock.",
            "Choose the apps that open your links and files.",
            "Open the app and sign in.",
            "Open example.com and sign in.",
            "Open Company Portal and sign in.",
            "Remove the administrator rights from your account.",
        ])
        let dutch = presentation(.wallpaper(.init(sources: [])), in: "nl").subtitle
        #expect(dutch == "Stel de afbeelding op je bureaublad in.")
        let demote = presentation(.demoteUser(exclude: []), in: "nl").subtitle
        #expect(demote == "Verwijder de beheerdersrechten van je account.")
    }

    @Test func untitledStepsShowTheBuiltInIcon() {
        let icons = Self.kinds.map { presentation($0.kind, id: $0.id).icon }
        #expect(icons == [
            .symbol("info.circle"),
            .symbol("photo"),
            .symbol("dock.rectangle"),
            .symbol("checkmark.rectangle.stack"),
            .bundleID("com.example.portal"),
            .symbol("globe"),
            .path("/Applications/Company Portal.app"),
            .symbol("person.crop.circle.badge.checkmark"),
        ])
    }

    /// A misspelled symbol name would render as nothing.
    @Test func everyBuiltInSymbolExists() {
        var symbols = Self.kinds.compactMap { kind -> String? in
            if case .symbol(let name) = presentation(kind.kind).icon { name } else { nil }
        }
        symbols.append("arrow.up.forward.app")
        for kind in [ProvisioningDisplay.Row.Kind.installomator, .script, .wait, .awaitPath, .unknown(position: 1)] {
            if case .symbol(let name) = row(kind).displayIcon { symbols.append(name) }
        }
        for name in symbols {
            #expect(NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil, "\(name)")
        }
    }

    // MARK: Provisioning

    private func row(_ kind: ProvisioningDisplay.Row.Kind, title: String? = nil) -> ProvisioningDisplay.Row {
        ProvisioningDisplay.Row(id: "item-id", title: title, kind: kind)
    }

    @Test func untitledProvisioningItemsShowTheBuiltInTitle() {
        let kinds: [ProvisioningDisplay.Row.Kind] = [.installomator, .script, .wait, .awaitPath, .unknown(position: 3)]
        #expect(kinds.map { row($0).displayTitle(locale: Locale(identifier: "en")) } == [
            "App installation", "Configuration", "Getting ready", "Checking your Mac", "Step 3",
        ])
        #expect(kinds.map { row($0).displayTitle(locale: Locale(identifier: "nl")) } == [
            "App-installatie", "Configuratie", "Voorbereiden", "Je Mac controleren", "Stap 3",
        ])
    }

    @Test(arguments: ["fr", "de", "sv", "es", "it"])
    func untitledProvisioningItemsAreTranslated(language: String) {
        for kind in [ProvisioningDisplay.Row.Kind.installomator, .wait, .awaitPath, .unknown(position: 1)] {
            let english = row(kind).displayTitle(locale: Locale(identifier: "en"))
            let translated = row(kind).displayTitle(locale: Locale(identifier: language))
            #expect(translated != english, "\(kind) in \(language)")
            #expect(translated != "item-id")
        }
    }

    @Test func configuredProvisioningTitleAndIconWin() {
        let configured = ProvisioningDisplay.Row(id: "edge", title: "Microsoft Edge", kind: .installomator, icon: .symbol("globe"))
        #expect(configured.displayTitle == "Microsoft Edge")
        #expect(configured.displayIcon == .symbol("globe"))
        #expect(row(.script).displayIcon == .symbol("gearshape"))
    }

    /// End to end: an untitled item from a profile never shows its id.
    @Test func provisioningFromAProfileNeverShowsTheID() {
        let configuration = Configuration(provisioning: Configuration.Provisioning(items: [
            ProvisioningItem(id: "rosetta", kind: .installomator(label: "rosetta2", options: [])),
            ProvisioningItem(id: "settle", kind: .wait(seconds: 5, message: nil)),
        ]))
        let display = ProvisioningDisplay.make(configuration: configuration, snapshot: nil, preferredLanguages: ["nl"])
        let titles = display.rows.map { $0.displayTitle(locale: Locale(identifier: "nl")) }
        #expect(titles == ["App-installatie", "Voorbereiden"])
    }
}

/// A remote icon that fails on the network is tried again; an HTTP error
/// is final.
@Suite struct RemoteIconRetryTests {
    private final class Clock: @unchecked Sendable {
        var now = ContinuousClock.now
    }
    private final class Responses: @unchecked Sendable {
        var calls = 0
        var results: [Result<(Data, URLResponse), any Error>] = []
        func next() throws -> (Data, URLResponse) {
            calls += 1
            return try results.removeFirst().get()
        }
    }

    private let url = URL(string: "https://example.com/logo.png")!

    private func pngData() -> Data {
        let image = NSImage(size: NSSize(width: 2, height: 2))
        image.lockFocus(); NSColor.red.setFill(); NSRect(x: 0, y: 0, width: 2, height: 2).fill(); image.unlockFocus()
        let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
        return bitmap.representation(using: .png, properties: [:])!
    }

    private func ok(_ data: Data) -> Result<(Data, URLResponse), any Error> {
        .success((data, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!))
    }

    @Test func aNetworkErrorIsTriedAgainLater() async {
        let clock = Clock()
        let responses = Responses()
        responses.results = [.failure(URLError(.notConnectedToInternet)), ok(pngData())]
        let cache = RemoteIconCache(fetch: { _ in try responses.next() }, now: { clock.now })

        guard case .retryLater = await cache.lookup(url) else { Issue.record("expected retryLater"); return }
        // Too soon: no new download.
        guard case .retryLater = await cache.lookup(url) else { Issue.record("expected retryLater"); return }
        #expect(responses.calls == 1)

        clock.now += RemoteIconCache.retryInterval
        guard case .image = await cache.lookup(url) else { Issue.record("expected the image"); return }
        #expect(responses.calls == 2)
    }

    @Test func networkErrorsStopAfterTheLastAttempt() async {
        let clock = Clock()
        let responses = Responses()
        responses.results = Array(repeating: .failure(URLError(.timedOut)), count: RemoteIconCache.maxAttempts)
        let cache = RemoteIconCache(fetch: { _ in try responses.next() }, now: { clock.now })
        for _ in 1..<RemoteIconCache.maxAttempts {
            guard case .retryLater = await cache.lookup(url) else { Issue.record("expected retryLater"); return }
            clock.now += RemoteIconCache.retryInterval
        }
        guard case .failed = await cache.lookup(url) else { Issue.record("expected failed"); return }
        #expect(responses.calls == RemoteIconCache.maxAttempts)
    }

    @Test func anHTTPErrorIsFinal() async {
        let clock = Clock()
        let responses = Responses()
        responses.results = [.success((Data(), HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!))]
        let cache = RemoteIconCache(fetch: { _ in try responses.next() }, now: { clock.now })
        guard case .failed = await cache.lookup(url) else { Issue.record("expected failed"); return }
        clock.now += RemoteIconCache.retryInterval
        guard case .failed = await cache.lookup(url) else { Issue.record("expected failed"); return }
        #expect(responses.calls == 1)
    }
}
