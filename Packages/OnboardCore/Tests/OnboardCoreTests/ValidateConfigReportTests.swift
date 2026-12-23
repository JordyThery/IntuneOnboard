import Foundation
import Testing
@testable import OnboardCLI
@testable import OnboardCore

/// What validate-config prints for a file that loads: an empty file and a
/// whole .mobileconfig get a warning, never an error.
@Suite struct ValidateConfigReportTests {
    private let permissiveChecks = ConfigValidator.FileChecks { _ in (ownerUID: 0, permissions: 0o755) }

    private var repoRoot: URL {
        URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
    }

    private func load(_ name: String) throws -> Configuration {
        let data = try Data(contentsOf: repoRoot.appending(path: "Deploy/\(name)"))
        let root = try #require(
            try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        )
        return try ConfigLoader.parseAndValidate(root, fileChecks: permissiveChecks)
    }

    @Test func aWholeMobileconfigSaysToExtractThePayload() throws {
        let lines = ValidateConfig.report(for: try load("be.jordythery.intuneonboard.mobileconfig"))
        #expect(lines.first?.hasPrefix("OK — schemaVersion 1, 0 provisioning item(s), 0 onboarding item(s)") == true)
        #expect(lines.contains { $0.hasPrefix("warning: nothing is configured") })
        #expect(lines.contains {
            $0.contains("whole .mobileconfig") && $0.contains("be.jordythery.intuneonboard payload")
                && $0.contains("Docs/Configuration.md#validating")
        })
    }

    @Test func anEmptySettingsFileSaysNothingIsConfigured() throws {
        let configuration = try ConfigLoader.parseAndValidate(
            ["schemaVersion": 1, "organization": ["name": "Contoso"]], fileChecks: permissiveChecks
        )
        let lines = ValidateConfig.report(for: configuration)
        #expect(lines.contains { $0.hasPrefix("warning: nothing is configured") })
        #expect(!lines.contains { $0.contains(".mobileconfig") })
    }

    @Test func aConfiguredFilePrintsNoExtraWarning() throws {
        let lines = ValidateConfig.report(for: try load("be.jordythery.intuneonboard.plist"))
        #expect(lines == ["OK — schemaVersion 1, 4 provisioning item(s), 4 onboarding item(s)"])
    }
}
