import Foundation
import Testing
@testable import OnboardCore

@Suite struct ConfigValidatorTests {
    private let rootOwnedChecks = ConfigValidator.FileChecks { _ in (ownerUID: 0, permissions: 0o755) }

    @Test func duplicateIDsAreReportedPerPhase() {
        let configuration = Configuration(
            provisioning: .init(items: [
                ProvisioningItem(id: "a", kind: .wait(seconds: 1, message: nil)),
                ProvisioningItem(id: "a", kind: .wait(seconds: 2, message: nil)),
            ]),
            onboarding: .init(items: [
                OnboardingItem(id: "a", kind: .demoteUser(exclude: [])), // same id, other phase: fine
            ])
        )
        let errors = ConfigValidator.validate(configuration, fileChecks: rootOwnedChecks)
        #expect(errors.count == 1)
        #expect(errors.first?.kind == .duplicateID("a"))
    }

    @Test func openValidatePathCombinationChecked() {
        let configuration = Configuration(onboarding: .init(items: [
            OnboardingItem(
                id: "register",
                kind: .open(target: .path("/Applications/Company Portal.app"), completion: .validatePath)
            ),
        ]))
        let errors = ConfigValidator.validate(configuration, fileChecks: rootOwnedChecks)
        #expect(errors.contains { if case .unreachableCombination = $0.kind { true } else { false } })
    }

    @Test func emptyDefaultAppsIsUnreachable() {
        let configuration = Configuration(onboarding: .init(items: [
            OnboardingItem(id: "defaults", kind: .defaultApps(.init())),
        ]))
        let errors = ConfigValidator.validate(configuration, fileChecks: rootOwnedChecks)
        #expect(errors.contains { if case .unreachableCombination = $0.kind { true } else { false } })
    }

    @Test func scriptPathOwnershipEnforced() {
        let configuration = Configuration(provisioning: .init(items: [
            ProvisioningItem(id: "s", kind: .script(.init(source: .path("/tmp/evil.sh")))),
        ]))

        let userOwned = ConfigValidator.FileChecks { _ in (ownerUID: 501, permissions: 0o755) }
        var errors = ConfigValidator.validate(configuration, fileChecks: userOwned)
        #expect(errors.contains { if case .scriptPathInsecure(_, let reason) = $0.kind { reason == "not owned by root" } else { false } })

        let worldWritable = ConfigValidator.FileChecks { _ in (ownerUID: 0, permissions: 0o777) }
        errors = ConfigValidator.validate(configuration, fileChecks: worldWritable)
        #expect(errors.contains { if case .scriptPathInsecure(_, let reason) = $0.kind { reason == "group/world-writable" } else { false } })

        errors = ConfigValidator.validate(configuration, fileChecks: rootOwnedChecks)
        #expect(errors.isEmpty)
    }

    /// A root-owned script in a folder others can write to could be
    /// swapped by renaming, so every folder above it is checked too.
    @Test func scriptFoldersMustBeRootOnly() {
        let script = "/Library/Contoso/Scripts/setup.sh"
        func checks(_ folder: String, owner: Int, permissions: Int) -> ConfigValidator.FileChecks {
            ConfigValidator.FileChecks { path in
                path == folder ? (ownerUID: owner, permissions: permissions) : (ownerUID: 0, permissions: 0o755)
            }
        }
        #expect(ConfigValidator.insecureFolder(above: script, fileChecks: rootOwnedChecks) == nil)
        #expect(ConfigValidator.insecureFolder(above: script, fileChecks: checks("/Library/Contoso", owner: 0, permissions: 0o777))
                == "folder /Library/Contoso is group/world-writable")
        #expect(ConfigValidator.insecureFolder(above: script, fileChecks: checks("/Library/Contoso/Scripts", owner: 501, permissions: 0o755))
                == "folder /Library/Contoso/Scripts is not owned by root")

        // Not a profile error, so a profile that worked before keeps
        // loading; a warning says the script will not run.
        let configuration = Configuration(provisioning: .init(items: [
            ProvisioningItem(id: "s", kind: .script(.init(source: .path(script)))),
        ]))
        let adminWritable = checks("/Library/Contoso", owner: 0, permissions: 0o775)
        #expect(ConfigValidator.validate(configuration, fileChecks: adminWritable).isEmpty)
        #expect(ConfigValidator.warnings(for: configuration, fileChecks: adminWritable)
                == ["provisioning.items[0].path \(script): folder /Library/Contoso is group/world-writable — the script will not run"])
        #expect(ConfigValidator.warnings(for: configuration, fileChecks: rootOwnedChecks).isEmpty)
    }

    /// A script file that is gone, or that the user cannot see, must not
    /// take onboarding down with it.
    @Test func missingScriptFileOnlyFailsALiveLoad() throws {
        let missing = "/nonexistent/\(UUID().uuidString).sh"
        let settings: [String: Any] = [
            "provisioning": ["items": [["id": "s", "kind": "script", "path": missing]]],
            "onboarding": ["items": [["id": "welcome", "kind": "message"]]],
        ]
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).plist")
        try PropertyListSerialization.data(fromPropertyList: settings, format: .xml, options: 0).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        let configuration = try ConfigLoader.load(managedPath: file.path)
        #expect(configuration.onboarding?.items.map(\.id) == ["welcome"])

        // The daemon and validate-config still refuse it, and name the file.
        do {
            _ = try ConfigLoader.load(managedPath: file.path, fileChecks: .live)
            Issue.record("a missing script file passed the live check")
        } catch let error as ConfigLoadError {
            #expect(error.description.contains(missing))
        }
    }
}
