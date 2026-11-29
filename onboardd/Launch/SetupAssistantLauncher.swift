import Foundation
import OnboardCore
import os

/// Launches the app into a session with `launchctl asuser <uid> open -a …`.
@MainActor
struct SetupAssistantLauncher: AppLaunching {
    func launchApp(uid: uid_t) -> LaunchOutcome {
        let appURL = Self.appBundleURL()
        OnboardLog.launch.debug("""
        launching \(appURL.path, privacy: .public) into uid \(uid) \
        via launchctl asuser + open
        """)

        let process = Process()
        process.executableURL = URL(filePath: "/bin/launchctl")
        process.arguments = [
            "asuser", String(uid),
            "/usr/bin/open", "-a", appURL.path,
            "--args", "--mode", "setup-assistant", "--launched-by", "daemon-asuser-open",
        ]
        // Captured so the reason reaches the log. `launchctl asuser` reports
        // a session it cannot use ("Failed to get user context: …") here and
        // exits non-zero; the app is then not running.
        let stderr = Pipe()
        process.standardError = stderr
        process.standardOutput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return .failed(reason: error.localizedDescription)
        }
        // Read before waiting, so a full pipe cannot stall the exit.
        let output = stderr.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            let message = String(decoding: output, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let status = "exit status \(process.terminationStatus)"
            return .failed(reason: message.isEmpty ? status : "\(message) (\(status))")
        }
        return .launched
    }

    /// The bundle containing this executable (`Contents/MacOS/onboardd`), or
    /// the installed path when run from elsewhere.
    nonisolated static func appBundleURL() -> URL {
        let executable = URL(filePath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        let candidate = executable
            .deletingLastPathComponent()  // MacOS
            .deletingLastPathComponent()  // Contents
            .deletingLastPathComponent()  // Intune Onboard.app
        if candidate.pathExtension == "app" {
            return candidate
        }
        return URL(filePath: ServiceIdentity.installedAppPath)
    }

    /// The app's executable, read from its Info.plist.
    nonisolated static func appExecutableURL() -> URL {
        let bundle = appBundleURL()
        let name = Bundle(url: bundle)?.infoDictionary?["CFBundleExecutable"] as? String
        return bundle.appending(path: "Contents/MacOS/\(name ?? "Intune Onboard")")
    }
}
