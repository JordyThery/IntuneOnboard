import Foundation

/// Loads configuration from managed preferences only. User preferences are
/// ignored because the configuration can run scripts as root.
public enum ConfigLoader {
    public static let managedPreferencesPath =
        "/Library/Managed Preferences/\(ServiceIdentity.preferencesDomain).plist"

    /// Loads and validates. `overridePath` (`validate-config --path`) must be
    /// owned by root and not writable by group or others.
    ///
    /// Script files are not checked unless `fileChecks` is `.live`. The app
    /// runs as the user, who may not be able to see them, and they may be
    /// gone once provisioning is done; neither may invalidate the rest of the
    /// settings. `ScriptAction` always checks a file before running it.
    ///
    /// Pass `.live` wherever the result decides whether provisioning may
    /// run: the daemon's `performRun` and `waitForConfiguration` (Retry
    /// failed items reuses that configuration), and `validate-config`. Leave
    /// the default where the settings are only read: the app (including the
    /// `allowQuit` lock), the provisioning window, onboarding root operations
    /// (including `demoteUser`), `status`, logging settings (also for the
    /// reset log line). Unlike this function, `parseAndValidate` and
    /// `ConfigValidator.validate` check the files by default.
    public static func load(
        overridePath: String? = nil,
        managedPath: String = managedPreferencesPath,
        fileChecks: ConfigValidator.FileChecks = .skipped
    ) throws -> Configuration {
        let path: String
        if let overridePath {
            try assertSecureOverride(overridePath)
            path = overridePath
        } else {
            path = managedPath
        }

        guard FileManager.default.fileExists(atPath: path) else {
            throw ConfigLoadError.fileNotFound(path)
        }

        let data: Data
        do {
            data = try Data(contentsOf: URL(filePath: path))
        } catch {
            throw ConfigLoadError.unreadable(path, underlying: error.localizedDescription)
        }

        let plist: Any
        do {
            plist = try PropertyListSerialization.propertyList(from: data, format: nil)
        } catch {
            throw ConfigLoadError.unreadable(path, underlying: error.localizedDescription)
        }

        guard let root = plist as? [String: Any] else {
            throw ConfigLoadError.notADictionary(path)
        }

        return try parseAndValidate(root, fileChecks: fileChecks)
    }

    /// Parses, then validates the whole tree.
    ///
    /// Checks script files on disk by default (`.live`), unlike `load`,
    /// which skips them unless asked. `load` always passes its own value;
    /// a caller that only reads the settings must pass `.skipped`.
    public static func parseAndValidate(
        _ root: [String: Any],
        fileChecks: ConfigValidator.FileChecks = .live
    ) throws -> Configuration {
        let (parsed, parseErrors) = ConfigParser.parse(root)
        guard var configuration = parsed else {
            throw ConfigLoadError.invalid(errors: parseErrors)
        }
        let validationErrors = ConfigValidator.validate(configuration, fileChecks: fileChecks)
        guard validationErrors.isEmpty else {
            throw ConfigLoadError.invalid(errors: validationErrors)
        }
        configuration.warnings += ConfigValidator.warnings(for: configuration, fileChecks: fileChecks)
        // Root-level Payload* keys are exempt from the unknown-key check,
        // so a whole profile parses as an empty configuration.
        configuration.isWholeProfile = root["PayloadContent"] != nil
        return configuration
    }

    private static func assertSecureOverride(_ path: String) throws {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path) else {
            throw ConfigLoadError.fileNotFound(path)
        }
        let owner = (attributes[.ownerAccountID] as? NSNumber)?.intValue ?? -1
        let permissions = (attributes[.posixPermissions] as? NSNumber)?.intValue ?? 0
        if owner != 0 {
            throw ConfigLoadError.overridePathInsecure(path, reason: "not owned by root")
        }
        if permissions & 0o022 != 0 {
            throw ConfigLoadError.overridePathInsecure(path, reason: "group/world-writable")
        }
    }
}
