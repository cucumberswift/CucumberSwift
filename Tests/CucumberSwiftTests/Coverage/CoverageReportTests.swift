//
//  CoverageReportTests.swift
//  CucumberSwiftTests
//
//  A feature's scores past their levels are warnings and errors on its feature file, with the
//  functions whose code no scenario ran, and the run prints each feature's scores (#502).
//

import Foundation
import XCTest
@testable import CucumberSwift

final class CoverageReportTests: XCTestCase {
    /// The default settings without the redundancy score, for the tests of the coverage score.
    private static let coverageOnly: CoverageSettings = {
        var settings = CoverageSettings()
        settings.isRedundancy = false
        return settings
    }()

    private let code = MeasuredCode(functions: [
        MeasuredCode.Function(name: "Calculator.classify(Int)", file: CoverageReportTests.path("app", "Calculator.swift"), line: 15, regions: 0..<10)
    ])
    private let file = URL(fileURLWithPath: CoverageReportTests.path("app", "Features", "Arithmetic.feature"))

    /// A path in the temporary folder, from its folders and file name.
    private static func path(_ parts: String...) -> String {
        parts.reduce(FileManager.default.temporaryDirectory) { $0.appendingPathComponent($1) }.path
    }

    private func report(_ regions: Set<Int>, settings: CoverageSettings = CoverageReportTests.coverageOnly) -> CoverageReport {
        let scenarios = [
            CoverageScores.Scenario(name: "Classifying", line: 19, tags: [], duration: 0.5, regions: regions),
            CoverageScores.Scenario(name: "Again", line: 25, tags: [], duration: 0.25, regions: regions)
        ]
        return CoverageReport(scores: CoverageScores(scenarios: scenarios, code: code, isRedundancy: settings.isRedundancy), settings: settings)
    }

    /// A scenario whose steps, each at a line, ran the given regions.
    private func stepped(_ line: Int, _ steps: [(line: Int, regions: Set<Int>)]) -> CoverageScores.Scenario {
        let regions = steps.reduce(into: Set<Int>()) { $0.formUnion($1.regions) }
        let scenario = CoverageScores.Scenario(name: "Scenario \(line)", line: line, tags: [], duration: 1, regions: regions)
        return scenario.with(steps: steps.map { CoverageScores.StepRun(line: $0.line, regions: $0.regions) })
    }

    func testCoverageAtOrBelowTheErrorLevelIsAnErrorNamingWhatDidntRun() throws {
        var settings = Self.coverageOnly
        settings.errorLevel = 50
        let issues = report([0, 1, 2, 3, 4], settings: settings).issues(file: file, line: 1, subject: "Feature")
        let issue = try XCTUnwrap(issues.first)
        XCTAssertEqual(issues.count, 1)
        XCTAssertEqual(issue.severity, .error)
        XCTAssertEqual(issue.line, 1)
        XCTAssertEqual(issue.file, file)
        XCTAssertEqual(issue.message, "Feature coverage 50%: its scenarios ran 5 of the 10 regions in the 1 function they entered"
            + " (error at or below 50%, warning at or below 80%)."
            + " Not run: Calculator.classify(Int), 5 regions, entered by the scenarios at lines 19, 25.")
    }

    // 6.8.0 failed a feature at or below 50% by default, which turned a project's tests red on upgrading (#507).
    func testByDefaultLowCoverageOnlyWarnsUntilAnErrorLevelIsSet() {
        defer { Cucumber.coverageErrorLevel = nil }
        var settings = CoverageSettings.read(environment: [:])
        settings.isRedundancy = false
        XCTAssertEqual(report([0], settings: settings).issues(file: file, line: 1, subject: "Feature").map(\.severity), [.warning])
        Cucumber.coverageErrorLevel = 50
        settings = CoverageSettings.read(environment: [:])
        settings.isRedundancy = false
        XCTAssertEqual(report([0], settings: settings).issues(file: file, line: 1, subject: "Feature").map(\.severity), [.error])
    }

    func testCoverageAtOrBelowTheWarningLevelIsAWarning() {
        XCTAssertEqual(report(Set(0..<8)).issues(file: file, line: 1, subject: "Feature").map(\.severity), [.warning])
    }

    func testCoverageAboveTheWarningLevelHasNoIssue() {
        XCTAssertEqual(report(Set(0..<9)).issues(file: file, line: 1, subject: "Feature"), [])
    }

    func testALevelThatIsOffIsNotChecked() {
        var settings = Self.coverageOnly
        settings.errorLevel = .off
        settings.warningLevel = .off
        XCTAssertEqual(report([0], settings: settings).issues(file: file, line: 1, subject: "Feature"), [])
    }

    func testRedundancyAtOrAboveItsLevelsIsAWarningOrAnErrorAndARedundantScenarioIsAWarning() {
        var settings = CoverageSettings()
        settings.warningLevel = .off
        settings.errorLevel = .off
        settings.isRedundancy = true
        // The two scenarios run the same code, so the later one is redundant: 50% of them.
        let issues = report(Set(0..<10), settings: settings).issues(file: file, line: 1, subject: "Feature")
        XCTAssertEqual(issues.map(\.severity), [.warning, .warning])
        XCTAssertEqual(issues.map(\.line), [1, 25])
        XCTAssertEqual(issues[0].message, "Feature redundancy: 50% of its scenarios are redundant, because other scenarios run all the "
            + "code they run after the Background, about 0.25 s of 0.75 s in redundant scenarios (warning at or above 30%).")
        XCTAssertEqual(issues[1].message, "Scenario adds no coverage of its own: other scenarios run all the code it runs after the "
            + "Background. It took 0.25 s. Consider a Scenario Outline for other values, or remove it.")
        // Both go in the feature's Redundancy test.
        XCTAssertEqual(issues.map(\.kind), [.redundancy, .redundancy])
        settings.redundancyErrorLevel = 50
        XCTAssertEqual(report(Set(0..<10), settings: settings).issues(file: file, line: 1, subject: "Feature").first?.severity, .error)
        settings.redundancyWarningLevel = .off
        settings.redundancyErrorLevel = .off
        XCTAssertEqual(report(Set(0..<10), settings: settings).issues(file: file, line: 1, subject: "Feature"), [])
    }

    func testTheSummaryListsEachScenariosShareAndTime() {
        let summary = report([0, 1, 2, 3, 4]).summary(name: "Arithmetic")
        XCTAssertEqual(summary, """
        CucumberSwift coverage: Arithmetic: 50% of the code its scenarios ran (5 of 10 regions in 1 function), 50% of all measured code
            Share  Own regions      Time  Scenario
              25%            0     0.50s  Classifying (line 19)
              25%            0     0.25s  Again (line 25)
        """)
    }

    func testARedundantStepGetsOneShortWarningAtOrAboveItsLevel() {
        var settings = CoverageSettings()
        settings.warningLevel = .off
        settings.errorLevel = .off
        settings.redundancyWarningLevel = .off
        let scenarios = [
            stepped(4, [(5, [0, 1, 2, 3])]),
            stepped(9, [(10, [0, 1, 2, 3])])
        ]
        let report = CoverageReport(scores: CoverageScores(scenarios: scenarios, code: code, isRedundancy: true), settings: settings)
        let issues = report.issues(file: file, line: 1, subject: "Feature")
        XCTAssertEqual(issues.map(\.line), [5, 10])
        XCTAssertEqual(issues[0].message, "Redundant step. 100% of the code in this step is repeated by the step at line 10. Consider a Scenario Outline for different values.")
        XCTAssertFalse(issues[0].message.contains("\n"))
        settings.redundantStepWarningLevel = .off
        XCTAssertEqual(CoverageReport(scores: report.scores, settings: settings).issues(file: file, line: 1, subject: "Feature"), [])
    }

    func testAStepWhoseScenarioHasOtherCodeOfItsOwnSuggestsTheBackground() throws {
        var settings = CoverageSettings()
        settings.warningLevel = .off
        settings.errorLevel = .off
        settings.redundancyWarningLevel = .off
        // Each scenario's step runs the same first function, and then the scenario runs a branch of its own in a second.
        let twoFunctions = MeasuredCode(functions: [
            MeasuredCode.Function(name: "open()", file: file.path, line: 1, regions: 0..<4),
            MeasuredCode.Function(name: "read(Int)", file: file.path, line: 9, regions: 4..<10)
        ])
        let scenarios = [
            stepped(4, [(5, [0, 1, 2, 3]), (6, [4])]),
            stepped(9, [(10, [0, 1, 2, 3]), (11, [8])])
        ]
        let report = CoverageReport(scores: CoverageScores(scenarios: scenarios, code: twoFunctions, isRedundancy: true), settings: settings)
        let message = try XCTUnwrap(report.issues(file: file, line: 1, subject: "Feature").first?.message)
        XCTAssertEqual(message, "Redundant step. 100% of the code in this step is repeated by the step at line 10. Consider moving it to the Background.")
    }

    func testTheSummaryWithRedundancyGivesTheRedundantScenariosTime() {
        var settings = CoverageSettings()
        settings.isRedundancy = true
        let header = report(Set(0..<10), settings: settings).summary(name: "Arithmetic").components(separatedBy: "\n")[0]
        XCTAssertTrue(header.hasSuffix(", redundancy 50%, about 0.25 s of 0.75 s in redundant scenarios"), header)
    }

    func testTheSummaryWithNoRedundantScenarioLeavesOutTheTime() {
        var settings = CoverageSettings()
        settings.isRedundancy = true
        // Each scenario runs code the other doesn't, so neither is redundant.
        let scenarios = [
            CoverageScores.Scenario(name: "Classifying", line: 19, tags: [], duration: 0.5, regions: [0, 1, 2]),
            CoverageScores.Scenario(name: "Dividing", line: 25, tags: [], duration: 0.25, regions: [0, 3, 4])
        ]
        let report = CoverageReport(scores: CoverageScores(scenarios: scenarios, code: code, isRedundancy: true), settings: settings)
        let header = report.summary(name: "Arithmetic").components(separatedBy: "\n")[0]
        XCTAssertTrue(header.hasSuffix(", redundancy 0%"), header)
    }

    func testSecondsHaveTwoDecimalsBelowOneSecondAndOneAbove() {
        XCTAssertEqual(CoverageReport.seconds(0.042), "0.04 s")
        XCTAssertEqual(CoverageReport.seconds(4.24), "4.2 s")
        XCTAssertEqual(CoverageReport.seconds(12.6), "12.6 s")
    }

    func testALevelIsANumberFrom0To100OrOff() {
        XCTAssertEqual(CoverageLevel(" 70 "), .percent(70))
        XCTAssertEqual(CoverageLevel("no"), .off)
        XCTAssertEqual(CoverageLevel("OFF"), .off)
        XCTAssertNil(CoverageLevel("101"))
        XCTAssertNil(CoverageLevel("high"))
        XCTAssertNil(CoverageLevel(nil))
        let level: CoverageLevel = 60
        XCTAssertEqual(level, .percent(60))
        // The edges: anything else isn't a level, so the default applies.
        XCTAssertEqual(CoverageLevel("0"), .percent(0))
        XCTAssertEqual(CoverageLevel("100"), .percent(100))
        XCTAssertEqual(CoverageLevel("off"), .off)
        XCTAssertEqual(CoverageLevel("false"), .off)
        for text in ["101", "-1", "", "   ", "7 0", "abc", "٧٠", "70%"] {
            XCTAssertNil(CoverageLevel(text), text)
        }
    }

    func testANameIsShortenedToItsTypeFunctionAndParameters() {
        XCTAssertEqual(ReadableName.shortened("Calculator.Calculator.classify(Swift.Int) -> Swift.String"), "Calculator.classify(Int)")
        XCTAssertEqual(ReadableName.shortened("Calculator.Calculator.divide(_: Swift.Int, by: Swift.Int) throws -> Swift.Int"),
                       "Calculator.divide(_: Int, by: Int)")
        XCTAssertEqual(ReadableName.shortened("App.Model.apply((Swift.Int) -> Swift.Int) -> ()"), "Model.apply((Int) -> Int)")
        XCTAssertEqual(ReadableName.shortened("closure #1 (Swift.Int) -> Swift.Int in Calc.Calculator.classify(Swift.Int) -> Swift.String"),
                       "closure in Calculator.classify(Int)")
        XCTAssertEqual(ReadableName.shortened("closure #2 () -> () in closure #1 () -> () in App.Model.load() -> ()"), "closure in Model.load()")
        // Only the standard library's `Swift.`, not the end of a module's name.
        XCTAssertEqual(ReadableName.shortened("CucumberSwift.Cucumber.run(CucumberSwift.Step) -> ()"), "Cucumber.run(CucumberSwift.Step)")
        XCTAssertEqual(ReadableName.of("main"), "main")
    }

    func testARulesIssuesNameTheRuleAndAreAtItsLine() throws {
        let issue = try XCTUnwrap(report([0, 1, 2, 3, 4]).issues(file: file, line: 12, subject: "Rule").first)
        XCTAssertEqual(issue.line, 12)
        XCTAssertTrue(issue.message.hasPrefix("Rule coverage 50%: its scenarios ran 5 of the 10 regions"), issue.message)
    }

    /// The report of a feature whose one scenario ran no measured code, such as a UI test's.
    private func unmeasured(_ settings: CoverageSettings = CoverageSettings()) -> CoverageReport {
        let scenarios = [CoverageScores.Scenario(name: "Tapping", line: 3, tags: [], duration: 1, regions: [])]
        return CoverageReport(scores: CoverageScores(scenarios: scenarios, code: code, isRedundancy: true), settings: settings)
    }

    // A feature whose scenarios ran no measured code passed every check without a word (#638).
    func testScenariosThatRanNoMeasuredCodeGetAWarningWithTheCauseAndWhatToSet() throws {
        let issues = unmeasured().issues(file: file, line: 1, subject: "Feature")
        let issue = try XCTUnwrap(issues.first)
        XCTAssertEqual(issues.count, 1)
        XCTAssertEqual(issue.severity, .warning)
        XCTAssertEqual(issue.kind, .coverage)
        XCTAssertEqual(issue.line, 1)
        XCTAssertEqual(issue.message, "Feature coverage: its scenarios ran no measured code, so it has no scores."
            + " The code under test may run in another process, such as an app under UI test, which CucumberSwift measures only when you"
            + " launch it with Cucumber.coverageEnvironment(forProcess:), or only in your tests' files,"
            + " which CucumberSwift measures only when Cucumber.coverageSources names them. Set Cucumber.coverageSources,"
            + " or CUCUMBER_COVERAGE_SOURCES, to parts of the paths of the files to measure.")
    }

    func testScenariosThatRanNoMeasuredCodeWithSourcesSetNameThem() throws {
        var settings = CoverageSettings()
        settings.sources = ["Sources/Checkout", "Sources/Payments"]
        let issue = try XCTUnwrap(unmeasured(settings).issues(file: file, line: 12, subject: "Rule").first)
        XCTAssertEqual(issue.line, 12)
        XCTAssertEqual(issue.message, "Rule coverage: its scenarios ran no measured code, so it has no scores."
            + " The code under test may run in another process, such as an app under UI test, which CucumberSwift measures only when you"
            + " launch it with Cucumber.coverageEnvironment(forProcess:), or in files whose paths"
            + " contain none of Cucumber.coverageSources: Sources/Checkout, Sources/Payments. Set Cucumber.coverageSources,"
            + " or CUCUMBER_COVERAGE_SOURCES, to parts of the paths of the files to measure.")
    }

    func testScenariosThatRanNoMeasuredCodeGetNoIssueWithBothCoverageLevelsOff() {
        var settings = CoverageSettings()
        settings.warningLevel = .off
        settings.errorLevel = 50
        XCTAssertEqual(unmeasured(settings).issues(file: file, line: 1, subject: "Feature").map(\.severity), [.warning])
        settings.errorLevel = .off
        XCTAssertEqual(unmeasured(settings).issues(file: file, line: 1, subject: "Feature"), [])
    }

    func testTheSummaryOfScenariosThatRanNoMeasuredCodeSaysSo() {
        XCTAssertEqual(unmeasured().summary(name: "Tapping"), "CucumberSwift coverage: Tapping: its scenarios ran no measured code, so it has no scores")
    }
}
