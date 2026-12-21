import Foundation
import Testing
@testable import OnboardCore

/// A child that exits before its exit could be observed must still be
/// reported. Before the fix, an exit that beat the termination handler left
/// `run()` waiting forever.
@Suite struct ProcessRunnerRaceTests {
    @Test(.timeLimit(.minutes(1)))
    func manyInstantChildrenAllReturn() async throws {
        let runner = LiveProcessRunner()
        let finished = await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                for _ in 0..<200 {
                    let result = try? await runner.run(
                        executable: "/usr/bin/true",
                        arguments: [],
                        environment: nil,
                        timeout: .seconds(3),
                        lineHandler: nil
                    )
                    guard result?.exitCode == 0, result?.timedOut == false else { return false }
                }
                return true
            }
            // A hang shows up as a failed expectation, not a stuck suite.
            group.addTask {
                try? await Task.sleep(for: .seconds(45))
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
        #expect(finished)
    }

    @Test func outputOfAnInstantChildIsKept() async throws {
        let result = try await LiveProcessRunner().run(
            executable: "/bin/echo",
            arguments: ["CONTOSO"],
            environment: nil,
            timeout: .seconds(5),
            lineHandler: nil
        )
        #expect(result.exitCode == 0)
        #expect(result.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines) == "CONTOSO")
    }
}

/// The app's calls to the daemon for onboarding root operations end with
/// an error instead of waiting for ever.
@Suite struct RootOperationClientTests {
    @Test(.timeLimit(.minutes(1)))
    func unreachableDaemonFailsTheWallpaperQuickly() async {
        let client = OnboardServiceClient(
            machServiceName: "com.example.intuneonboard.missing",
            progressFileURL: FileManager.default.temporaryDirectory.appending(path: "missing-\(UUID().uuidString).json")
        )
        let started = ContinuousClock.now
        await #expect(throws: OnboardServiceClient.RootOperationError.self) {
            _ = try await client.fetchWallpaper(itemID: "wallpaper", sourceIndex: 0)
        }
        #expect(ContinuousClock.now - started < OnboardServiceClient.wallpaperTimeLimit)
    }

    @Test func timeLimitsAreBounded() {
        #expect(OnboardServiceClient.wallpaperTimeLimit <= .seconds(120))
        #expect(OnboardServiceClient.demotionTimeLimit <= .seconds(30))
    }
}
