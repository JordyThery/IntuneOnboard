import Foundation
import Testing
@testable import OnboardCore

@Suite struct NameTemplateTests {
    private func render(_ template: String, serial: String? = "C02ABC123DEF") throws -> String? {
        try NameTemplate.parse(template).render { token in
            switch token {
            case .serial: serial
            case .udid: "0A1B2C3D-0000-1111-2222-333344445555"
            case .model: "MacBook Air"
            case .modelShort: "MacBook"
            }
        }
    }

    @Test func literalAndTokenSegmentsRender() throws {
        #expect(try render("CONTOSO-%serial%") == "CONTOSO-C02ABC123DEF")
        #expect(try render("%model-short%-%serial:-4%") == "MacBook-3DEF")
        #expect(try render("plain name") == "plain name")
    }

    @Test func modifiersTakeFirstLastAndCenter() throws {
        #expect(try render("%serial:4%") == "C02A")
        #expect(try render("%serial:-4%") == "3DEF")
        // 12 characters, middle 6: drop 3 from each side.
        #expect(try render("%serial:=6%") == "ABC123")
        // An odd surplus is taken from the end.
        #expect(try render("%serial:=6%", serial: "ABCDEFGHIJK") == "CDEFGH")
        // A modifier longer than the value keeps the whole value.
        #expect(try render("%serial:99%") == "C02ABC123DEF")
    }

    @Test func doublePercentEscapes() throws {
        #expect(try render("100%% %model%") == "100% MacBook Air")
    }

    @Test func malformedTemplatesAreParseErrors() {
        #expect(throws: NameTemplate.ParseError.unknownToken("serail")) {
            try NameTemplate.parse("CONTOSO-%serail%")
        }
        #expect(throws: NameTemplate.ParseError.unterminatedToken) {
            try NameTemplate.parse("50% off")
        }
        #expect(throws: NameTemplate.ParseError.invalidModifier("x")) {
            try NameTemplate.parse("%serial:x%")
        }
        #expect(throws: NameTemplate.ParseError.invalidModifier("0")) {
            try NameTemplate.parse("%serial:0%")
        }
        #expect(throws: NameTemplate.ParseError.empty) {
            try NameTemplate.parse("")
        }
    }

    @Test func missingValueRendersNothingRatherThanAPartialName() throws {
        #expect(try render("CONTOSO-%serial%", serial: nil) == nil)
        #expect(try render("CONTOSO-%serial%", serial: "") == nil)
    }

    @Test func localHostNameIsBonjourSafe() {
        // Apostrophes are dropped, as macOS does.
        #expect(NameTemplate.localHostName(from: "Jordy's MacBook Air") == "Jordys-MacBook-Air")
        #expect(NameTemplate.localHostName(from: "CONTOSO_C02A BC123DEF") == "CONTOSO-C02A-BC123DEF")
        #expect(NameTemplate.localHostName(from: "--weird--") == "weird")
        #expect(NameTemplate.localHostName(from: "···") == nil)
        // Truncating at 63 leaves no trailing hyphen.
        let long = String(repeating: "a", count: 62) + "-bcd"
        #expect(NameTemplate.localHostName(from: long) == String(repeating: "a", count: 62))
    }
}

@Suite struct DeviceNamerTests {
    private func namer(runner: FakeProcessRunner, serial: String? = "C02ABC123DEF") -> DeviceNamer {
        DeviceNamer(runner: runner) { token in
            token == .serial ? serial : "unused"
        }
    }

    @Test func setsAllThreeNamesThroughScutil() async throws {
        let runner = FakeProcessRunner()
        let template = try NameTemplate.parse("CONTOSO %serial:-4%")
        let outcome = await namer(runner: runner).apply(template: template, dryRun: false)

        #expect(outcome == .named(computerName: "CONTOSO 3DEF", localHostName: "CONTOSO-3DEF"))
        #expect(runner.invocations.map(\.arguments) == [
            ["--set", "ComputerName", "CONTOSO 3DEF"],
            ["--set", "LocalHostName", "CONTOSO-3DEF"],
            ["--set", "HostName", "CONTOSO-3DEF"],
        ])
        #expect(runner.invocations.allSatisfy { $0.executable == "/usr/sbin/scutil" })
    }

    @Test func dryRunRendersButNeverTouchesScutil() async throws {
        let runner = FakeProcessRunner()
        let template = try NameTemplate.parse("CONTOSO-%serial%")
        let outcome = await namer(runner: runner).apply(template: template, dryRun: true)

        #expect(outcome == .dryRun(computerName: "CONTOSO-C02ABC123DEF"))
        #expect(runner.invocations.isEmpty)
    }

    @Test func missingValueNamesNothing() async throws {
        let runner = FakeProcessRunner()
        let template = try NameTemplate.parse("CONTOSO-%serial%")
        let outcome = await namer(runner: runner, serial: nil).apply(template: template, dryRun: false)

        #expect(outcome == .valueUnavailable)
        #expect(runner.invocations.isEmpty)
    }

    @Test func scutilFailureIsReportedNotSwallowed() async throws {
        let runner = FakeProcessRunner(results: [
            ProcessResult(exitCode: 1, standardOutput: "", standardError: "", timedOut: false),
        ])
        let template = try NameTemplate.parse("%serial%")
        let outcome = await namer(runner: runner).apply(template: template, dryRun: false)
        #expect(outcome == .failed("scutil --set ComputerName exited 1"))
    }
}
