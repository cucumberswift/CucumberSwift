//
//  CoverageReporterTests.swift
//  CucumberSwiftTests
//
//  The runner's coverage reporter reads whether coverage is on when the first scenario starts, and writes
//  each scenario's profile and the manifest (#502). The tests that write profiles need this bundle built
//  with code coverage, as our CI's iOS job builds it, and are skipped otherwise.
//

import Foundation
import XCTest
@testable import CucumberSwift

@MainActor
final class CoverageReporterTests: XCTestCase {
    private var folder = FileManager.default.temporaryDirectory

    /// A function with two branches, for a step to run one of.
    private static func branch(of value: Int) -> Int {
        if value < 10 {
            return 1
        }
        return 2
    }

    override func setUpWithError() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("CoverageReporterTests-\(UUID().uuidString)")
        self.folder = folder
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
    }

    func testAProcessLaunchedWithCoverageOffGivesTheRunAOneLineNote() throws {
        var lines = [String]()
        let reporter = CoverageReporter(isEnabled: { false }, coveragePath: { nil }, output: { lines.append($0) })
        XCTAssertEqual(reporter.processEnvironment(name: "App", binariesIn: []), [:])
        try run(reporter)
        XCTAssertEqual(lines, [CoverageReporter.processWithCoverageOffMessage])
        XCTAssertTrue(lines[0].contains("Cucumber.coverage = true"), lines[0])
        XCTAssertTrue(lines[0].contains("UI test runner"), lines[0])
    }

    func testARunWithCoverageOffAndNoProcessPrintsNothing() throws {
        var lines = [String]()
        let reporter = CoverageReporter(isEnabled: { false }, coveragePath: { nil }, output: { lines.append($0) })
        try run(reporter)
        XCTAssertTrue(lines.isEmpty, "\(lines)")
    }

    /// Runs one scenario through the reporter, and returns the line CucumberSwift gives the scenario.
    @discardableResult
    private func run(_ reporter: CoverageReporter) throws -> Int {
        let cucumber = Cucumber(withString: """
        Feature: Greeting
            @friendly
            Scenario: Say hello
                Given a friendly user
        """)
        let feature = try XCTUnwrap(cucumber.features.first)
        let scenario = try XCTUnwrap(feature.scenarios.first)
        let duration = Measurement(value: 1, unit: UnitDuration.seconds)
        reporter.testSuiteStarted(at: Date())
        reporter.didStart(feature: feature, at: Date())
        reporter.didStart(scenario: scenario, at: Date())
        reporter.didFinish(scenario: scenario, result: .passed, duration: duration)
        reporter.didFinish(feature: feature, result: .passed, duration: duration)
        reporter.testSuiteFinished(at: Date())
        return Int(scenario.location.line)
    }

    func testAScenarioThatReusesAFinishedScenariosIdentityIsStillMeasured() throws {
        var settings = CoverageSettings()
        settings.sources = ["CoverageReporterTests.swift"]
        let probe = CoverageRecorder(coverageFolder: folder, settings: settings)
        try XCTSkipIf(probe.code?.functions.isEmpty ?? true, "This test file wasn't built with code coverage.")
        let path = folder.path
        let reporter = CoverageReporter(isEnabled: { true }, coveragePath: { path }, settings: { settings })
        let cucumber = Cucumber(withString: """
        Feature: Greeting
            Scenario: Say hello
                Given a friendly user
        """)
        let feature = try XCTUnwrap(cucumber.features.first)
        let scenario = try XCTUnwrap(feature.scenarios.first)
        let duration = Measurement(value: 1, unit: UnitDuration.seconds)
        // The Swift Testing runner frees each scenario when it finishes, so the next one can have the same identity.
        // Running one object twice gives the second run the identity of a finished scenario.
        for _ in 1...2 {
            reporter.didStart(scenario: scenario, at: Date())
            XCTAssertEqual(Self.branch(of: 1), 1)
            reporter.didFinish(scenario: scenario, result: .passed, duration: duration)
        }
        XCTAssertEqual(reporter.recorder?.scenarios(of: feature.uri, line: Int(feature.location.line)).count, 2, "Both runs are measured")
    }

    // Features can share a URI, as two written in one Swift file do, so each issue carries the line of its own feature,
    // which the Swift Testing runner holds it by for that feature's score tests (#510).
    func testEachIssueCarriesTheLineOfTheFeatureItBelongsTo() throws {
        var settings = CoverageSettings()
        settings.sources = ["CoverageReporterTests.swift"]
        settings.errorLevel = 100
        let probe = CoverageRecorder(coverageFolder: folder, settings: settings)
        try XCTSkipIf(probe.code?.functions.isEmpty ?? true, "This test file wasn't built with code coverage.")
        let path = folder.path
        var issues = [CoverageIssue]()
        let reporter = CoverageReporter(isEnabled: { true }, coveragePath: { path }, settings: { settings }, record: { issues.append($0) })
        let first = try XCTUnwrap(Cucumber(withString: """
        Feature: First
            Scenario: One
                Given a user
        """).features.first)
        let second = try XCTUnwrap(Cucumber(withString: """


        Feature: Second
            Scenario: Two
                Given a user
            Scenario: Three
                Given a user
        """).features.first)
        XCTAssertEqual(first.uri, second.uri)
        let duration = Measurement(value: 1, unit: UnitDuration.seconds)
        reporter.testSuiteStarted(at: Date())
        for feature in [first, second] {
            reporter.didStart(feature: feature, at: Date())
            // The second feature's scenarios run the same code, so its second one adds no coverage of its own.
            for scenario in feature.scenarios {
                reporter.didStart(scenario: scenario, at: Date())
                XCTAssertEqual(Self.branch(of: 1), 1)
                reporter.didFinish(scenario: scenario, result: .passed, duration: duration)
            }
        }
        // Both features finish last, as the Swift Testing runner finishes them in their score tests.
        reporter.didFinish(feature: first, result: .passed, duration: duration)
        reporter.didFinish(feature: second, result: .passed, duration: duration)
        let lines = [Int(first.location.line), Int(second.location.line)]
        XCTAssertNotEqual(lines[0], lines[1])
        XCTAssertEqual(Set(issues.compactMap(\.featureLine)), Set(lines), "\(issues)")
        XCTAssertTrue(issues.allSatisfy { $0.featureLine != nil }, "\(issues)")
        // An issue on a scenario's line belongs to its feature, which the line of the issue doesn't say.
        let onScenario = try XCTUnwrap(issues.first { $0.line != $0.featureLine }, "\(issues)")
        XCTAssertEqual(onScenario.featureLine, lines[1], "\(issues)")
        // Each feature is scored on its own scenario, not on both of them.
        let records = try XCTUnwrap(reporter.recorder?.manifest.features)
        XCTAssertEqual(records.map(\.featureName), ["First", "Second"])
        XCTAssertEqual(records.map(\.line), lines)
        XCTAssertEqual(records.map(\.scores.scenarios.count), [1, 2])
    }

    func testTheReporterLeavesTheBackgroundsStepsOutOfTheRedundantSteps() throws {
        var settings = CoverageSettings()
        settings.sources = ["CoverageReporterTests.swift"]
        let probe = CoverageRecorder(coverageFolder: folder, settings: settings)
        try XCTSkipIf(probe.code?.functions.isEmpty ?? true, "This test file wasn't built with code coverage.")
        let path = folder.path
        let reporter = CoverageReporter(isEnabled: { true }, coveragePath: { path }, settings: { settings })
        let cucumber = Cucumber(withString: """
        Feature: Greeting
            Background:
                Given a greeting
            Scenario: Waving once
                When I wave
            Scenario: Waving twice
                When I wave again
        """)
        let feature = try XCTUnwrap(cucumber.features.first)
        let duration = Measurement(value: 1, unit: UnitDuration.seconds)
        var stepLines = [Int]()
        for scenario in feature.scenarios {
            reporter.didStart(scenario: scenario, at: Date())
            for (index, step) in scenario.steps.enumerated() {
                reporter.didStart(step: step, at: Date())
                // The Background's step runs one branch, and each scenario's own step the other.
                _ = Self.branch(of: index < scenario.backgroundStepCount ? 20 : 1)
                reporter.didFinish(step: step, result: .passed, duration: duration)
                if index >= scenario.backgroundStepCount { stepLines.append(Int(step.location.line)) }
            }
            reporter.didFinish(scenario: scenario, result: .passed, duration: duration)
        }
        reporter.didFinish(feature: feature, result: .passed, duration: duration)

        let scores = try XCTUnwrap(reporter.recorder?.manifest.features.first?.scores)
        // Only the scenarios' own steps are compared, and each repeats the other's.
        XCTAssertEqual(scores.redundantSteps.map(\.line), stepLines)
        XCTAssertEqual(scores.redundantSteps.map(\.similarTo), stepLines.reversed())
    }

    func testWithCoverageOffNothingIsWritten() throws {
        let path = folder.path
        let reporter = CoverageReporter(isEnabled: { false }, coveragePath: { path })
        try run(reporter)
        XCTAssertNil(reporter.recorder)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    func testWithCoverageOnTheScenarioAndTheManifestAreWritten() throws {
        try XCTSkipIf(ProfileCounters.loaded().binaries.isEmpty, "This bundle wasn't built with code coverage.")
        let path = folder.path
        let reporter = CoverageReporter(isEnabled: { true }, coveragePath: { path })
        let line = try run(reporter)

        let recorder = try XCTUnwrap(reporter.recorder)
        XCTAssertTrue(FileManager.default.fileExists(atPath: recorder.folder.appendingPathComponent("manifest.json").path))
        let scenario = try XCTUnwrap(recorder.manifest.scenarios.first)
        XCTAssertEqual(scenario.featureName, "Greeting")
        XCTAssertEqual(scenario.name, "Say hello")
        XCTAssertEqual(scenario.line, line)
        XCTAssertEqual(scenario.tags, ["friendly"])
        XCTAssertFalse(scenario.profiles.isEmpty)
    }

    func testAProblemIsPrintedWhenTheRunEnds() throws {
        let path = folder.path
        var printed = [String]()
        let reporter = CoverageReporter(isEnabled: { true },
                                        coveragePath: { path },
                                        counters: { ProfileCounters(binaries: []) },
                                        output: { printed.append($0) })
        try run(reporter)
        let recorder = try XCTUnwrap(reporter.recorder)
        let problem = try XCTUnwrap(recorder.manifest.problem)
        XCTAssertEqual(printed, ["CucumberSwift coverage: \(problem)", "CucumberSwift coverage: 0 scenarios in \(recorder.folder.path)"])
        XCTAssertEqual(recorder.manifest.scenarios, [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: recorder.folder.appendingPathComponent("manifest.json").path))
    }

    // A run whose scenarios ran no measured code passed every check without a word (#638).
    func testARunWhoseScenariosRanNoMeasuredCodePrintsTheCauseAndWhatToSet() throws {
        try XCTSkipIf(ProfileCounters.loaded().binaries.isEmpty, "This bundle wasn't built with code coverage.")
        let path = folder.path
        var settings = CoverageSettings()
        settings.sources = ["NoSuchFolder-638"]
        var printed = [String]()
        var issues = [CoverageIssue]()
        let reporter = CoverageReporter(isEnabled: { true },
                                        coveragePath: { path },
                                        settings: { settings },
                                        record: { issues.append($0) },
                                        output: { printed.append($0) })
        try run(reporter)
        let recorder = try XCTUnwrap(reporter.recorder)
        XCTAssertTrue(recorder.manifest.ranNoMeasuredCode)
        XCTAssertTrue(printed.contains("CucumberSwift coverage: Greeting: its scenarios ran no measured code, so it has no scores"), "\(printed)")
        XCTAssertTrue(printed.contains(CoverageReport.noMeasuredCodeMessage(sources: ["NoSuchFolder-638"])), "\(printed)")
        XCTAssertEqual(issues.map(\.severity), [.warning])
        XCTAssertTrue(issues.first?.message.hasPrefix("Feature coverage: its scenarios ran no measured code") == true)
    }

    func testARunWhoseScenariosRanMeasuredCodeDoesNotSayItRanNone() {
        let ran = CoverageManifest.ScenarioCoverage(regions: [4], backgroundRegions: [], steps: [], group: "line 3")
        var scenario = CoverageManifest.ScenarioRecord(feature: "f", featureName: "F", line: 3, name: "S", tags: [], profiles: [], coverage: ran)
        var manifest = CoverageManifest(run: "r", startDate: Date(), binaries: [], scenarios: [scenario], measured: [])
        XCTAssertFalse(manifest.ranNoMeasuredCode)
        scenario.coverage?.regions = []
        manifest.scenarios = [scenario]
        XCTAssertTrue(manifest.ranNoMeasuredCode)
        manifest.measured = nil
        XCTAssertFalse(manifest.ranNoMeasuredCode, "A run that measures no code at all says why with its scores problem.")
        manifest.measured = []
        manifest.scenarios = []
        XCTAssertFalse(manifest.ranNoMeasuredCode, "A run with no scenario has nothing to say.")
    }

    func testARunWhoseFolderIsGoneEndsWithoutAManifest() throws {
        let path = folder.path
        let reporter = CoverageReporter(isEnabled: { true }, coveragePath: { path }, counters: { ProfileCounters(binaries: []) })
        let cucumber = Cucumber(withString: "Feature: F\n  Scenario: S\n    Given a step")
        let feature = try XCTUnwrap(cucumber.features.first)
        let scenario = try XCTUnwrap(feature.scenarios.first)
        reporter.didStart(scenario: scenario, at: Date())
        let recorder = try XCTUnwrap(reporter.recorder)
        try FileManager.default.removeItem(at: recorder.folder)
        reporter.testSuiteFinished(at: Date())
        XCTAssertFalse(FileManager.default.fileExists(atPath: recorder.folder.appendingPathComponent("manifest.json").path))
    }

    func testAnOutlinesExamplesShareAGroupThatNoOtherScenarioHas() throws {
        let cucumber = Cucumber(withString: """
        Feature: Classifying
            Background:
                Given a calculator
            Scenario: Zero
                When I classify 0
            Scenario Outline: Small numbers
                When I classify <number>
                Examples:
                    | number |
                    | 1      |
                    | 2      |
        """)
        let scenarios = try XCTUnwrap(cucumber.features.first).scenarios
        XCTAssertEqual(scenarios.count, 3)
        let groups = scenarios.map(CoverageReporter.group(of:))
        XCTAssertEqual(groups[1], groups[2])
        XCTAssertNotEqual(groups[0], groups[1])
        XCTAssertNotEqual(scenarios[1].location.line, scenarios[2].location.line)
    }

    func testScenariosWithOnlyTheBackgroundsStepsAreGroupsOfTheirOwn() throws {
        let cucumber = Cucumber(withString: """
        Feature: Starting
            Background:
                Given a calculator
            Scenario: Once
            Scenario: Twice
        """)
        let groups = try XCTUnwrap(cucumber.features.first).scenarios.map(CoverageReporter.group(of:))
        XCTAssertEqual(groups, ["line 4", "line 5"])
    }

    func testAScenarioInARuleKnowsTheRuleAndOneOutsideDoesNot() throws {
        let cucumber = Cucumber(withString: """
        Feature: Arithmetic
            Scenario: Adding
                Given a calculator
            @numbers
            Rule: Classifying
                Scenario: Small numbers
                    Given a calculator
                Scenario Outline: More numbers
                    When I classify <number>
                    Examples:
                        | number |
                        | 1      |
        """)
        let scenarios = try XCTUnwrap(cucumber.features.first).scenarios
        XCTAssertEqual(scenarios.count, 3)
        XCTAssertNil(scenarios[0].rule)
        // The Rule's line is its keyword's, not its tag's.
        XCTAssertEqual(scenarios[1].rule, ScenarioRule(title: "Classifying", line: 5))
        XCTAssertEqual(scenarios[2].rule, ScenarioRule(title: "Classifying", line: 5))
    }

    func testAScenarioKnowsHowManyOfItsStepsAreItsBackgrounds() throws {
        let cucumber = Cucumber(withString: """
        Feature: Arithmetic
            Background:
                Given a calculator
            Scenario: Adding
                When I add 2 and 3
            Rule: Classifying
                Background:
                    Given a clear display
                Scenario Outline: Naming
                    When I classify <number>
                    Examples:
                        | number |
                        | 1      |
                        | 2      |
        """)
        let scenarios = try XCTUnwrap(cucumber.features.first).scenarios
        XCTAssertEqual(scenarios.map(\.backgroundStepCount), [1, 2, 2])
        XCTAssertEqual(scenarios.map(\.steps.count), [2, 3, 3])
    }
}
