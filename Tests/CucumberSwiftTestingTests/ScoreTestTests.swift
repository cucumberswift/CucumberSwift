//
//  ScoreTestTests.swift
//  CucumberSwiftTestingTests
//
// The tests that record a feature's coverage scores, as the XCTest runner's CoverageScoreTestsTests check its own (#510).
//

import Foundation
import Testing
@testable import CucumberSwiftTesting

// Nested in CucumberTests, which runs one test at a time, because these tests begin and end the suite of
// `Cucumber.shared`, which no other test may use at the same time.
extension CucumberTests {
    @MainActor
    @Suite struct ScoreTestTests {
        private static func issue(_ kind: CoverageIssue.Kind, severity: CoverageIssue.Severity = .warning, file: URL, line: Int = 1, featureLine: Int = 1) -> CoverageIssue {
            CoverageIssue(severity: severity, message: "\(kind) issue", file: file, line: line, kind: kind, featureLine: featureLine)
        }

        /// Whether `recorded` is an issue about the feature file `file`, which only the score issues of these tests are.
        nonisolated private static func isIssue(_ recorded: Issue, in file: URL) -> Bool {
            recorded.sourceLocation?.fileID == "Features/\(file.lastPathComponent)" && "\(recorded.comments)".contains("issue")
        }

        private static func file(_ name: String) -> URL {
            FileManager.default.temporaryDirectory.appendingPathComponent("\(name)-\(UUID().uuidString).feature")
        }

        // Two features written in one Swift file share its URL, and each takes only its own issues.
        @Test func twoFeaturesInOneFileKeepTheirOwnIssuesWhenAScoreTestIsLeftOut() {
            let file = Self.file("Shared")
            var state = CoverageScoreTestState()
            let first = CoverageScoreTestState.key(of: file, line: 1)
            let second = CoverageScoreTestState.key(of: file, line: 11)
            state.start(first)
            state.start(second)
            _ = state.hold(Self.issue(.coverage, severity: .error, file: file, featureLine: 1))
            _ = state.hold(Self.issue(.redundancy, severity: .error, file: file, line: 2, featureLine: 1))
            _ = state.hold(Self.issue(.coverage, file: file, line: 11, featureLine: 11))
            let firstCoverage = state.take(.coverage, of: first, isLast: false)
            let secondRedundancy = state.take(.redundancy, of: second, isLast: true)
            #expect(firstCoverage.map(\.line) == [1])
            #expect(secondRedundancy.isEmpty, "The other feature's redundancy error isn't this feature's")
            #expect(state.take(.coverage, of: second, isLast: false).map(\.line) == [11])
        }

        @Test func aFeaturesIssuesWaitForItsScoreTestsOnlyOnceTheyRun() {
            let file = Self.file("Waiting")
            let key = CoverageScoreTestState.key(of: file, line: 1)
            var state = CoverageScoreTestState()
            let heldBeforeStart = state.hold(Self.issue(.coverage, file: file))
            state.start(key)
            let heldAfterStart = state.hold(Self.issue(.coverage, file: file))
            let heldForAnother = state.hold(Self.issue(.coverage, file: Self.file("Other")))
            #expect(!heldBeforeStart && heldAfterStart && !heldForAnother)
        }

        @Test func eachScoreTestTakesItsOwnKindAndTheLastStopsTheWait() {
            let file = Self.file("Kinds")
            let key = CoverageScoreTestState.key(of: file, line: 1)
            var state = CoverageScoreTestState()
            state.start(key)
            _ = state.hold(Self.issue(.coverage, file: file))
            _ = state.hold(Self.issue(.redundancy, file: file, line: 2))
            _ = state.hold(Self.issue(.redundancy, file: file, line: 3))
            let coverage = state.take(.coverage, of: key, isLast: false)
            let coverageAgain = state.take(.coverage, of: key, isLast: false)
            let redundancy = state.take(.redundancy, of: key, isLast: true)
            let heldAfterLast = state.hold(Self.issue(.coverage, file: file))
            #expect(coverage.map(\.line) == [1])
            #expect(coverageAgain.isEmpty)
            #expect(redundancy.map(\.line) == [2, 3])
            #expect(!state.waiting.contains(key) && !heldAfterLast)
        }

        // A filtered run, or tests in another order, must not drop the issues of a test that runs later.
        @Test func aScoreTestKeepsTheIssuesOfTestsThatHaveNotRun() {
            let file = Self.file("Order")
            let key = CoverageScoreTestState.key(of: file, line: 1)
            var state = CoverageScoreTestState()
            state.start(key)
            _ = state.hold(Self.issue(.coverage, severity: .error, file: file))
            _ = state.hold(Self.issue(.redundancy, file: file, line: 2))
            let redundancy = state.take(.redundancy, of: key, isLast: true)
            let coverage = state.take(.coverage, of: key, isLast: false)
            #expect(redundancy.map(\.line) == [2])
            #expect(coverage.map(\.line) == [1])
        }

        // A run that selects only some score tests leaves the issues of the others to be printed at the end of the suite.
        @Test func theIssuesOfScoreTestsThatDidNotRunAreDrained() {
            let file = Self.file("Filtered")
            let key = CoverageScoreTestState.key(of: file, line: 1)
            var state = CoverageScoreTestState()
            state.start(key)
            _ = state.hold(Self.issue(.coverage, severity: .error, file: file))
            _ = state.hold(Self.issue(.redundancy, file: file, line: 2))
            let redundancy = state.take(.redundancy, of: key, isLast: true)
            let rest = state.drain()
            #expect(redundancy.map(\.line) == [2])
            #expect(rest.map(\.kind) == [.coverage])
            #expect(state.drain().isEmpty && state.waiting.isEmpty)
        }

        // The issues that no score test took are printed, or recorded with `coverageRecordsIssuesInSuites`.
        @Test func theIssuesNoScoreTestTookArePrintedOrRecordedWithTheSuiteSetting() async {
            let file = Self.file("Untaken")
            let cucumber = Cucumber.shared
            defer { cucumber.scoreTests = CoverageScoreTestState() }
            let issue = Self.issue(.coverage, severity: .error, file: file)
            cucumber.scoreTests.start(CoverageScoreTestState.key(of: file, line: 1))
            _ = cucumber.scoreTests.hold(issue)
            var printed = [String]()
            cucumber.reportUntakenScoreIssues(asIssue: false) { printed.append($0) }
            #expect(printed == [issue.printedLine])

            cucumber.scoreTests.start(CoverageScoreTestState.key(of: file, line: 1))
            _ = cucumber.scoreTests.hold(issue)
            printed = []
            await withKnownIssue {
                cucumber.reportUntakenScoreIssues(asIssue: true) { printed.append($0) }
            } matching: { Self.isIssue($0, in: file) }
            #expect(printed.isEmpty)
        }

        // The end of the suite records the issues that no score test took when the suite setting is on.
        @Test func theEndOfTheSuiteRecordsUntakenScoreIssuesWithTheSuiteSetting() async {
            let file = Self.file("EndOfSuite")
            let cucumber = Cucumber.shared
            let environment = cucumber.environment
            let dsl = cucumber.dsl
            // Another test's leftover DSL definitions would be reported again by `endSuite()`.
            cucumber.dsl = DSLFeatures()
            defer {
                cucumber.environment = environment
                cucumber.dsl = dsl
                cucumber.scoreTests = CoverageScoreTestState()
            }
            cucumber.environment["CUCUMBER_COVERAGE_RECORDS_ISSUES_IN_SUITES"] = "YES"
            cucumber.beginSuite()
            cucumber.scoreTests.start(CoverageScoreTestState.key(of: file, line: 1))
            _ = cucumber.scoreTests.hold(Self.issue(.coverage, severity: .error, file: file))
            await withKnownIssue {
                await cucumber.endSuite()
            } matching: { Self.isIssue($0, in: file) }
            #expect(cucumber.scoreTests.held.isEmpty)
        }

        // A feature's error fails its score test of that kind, and a warning is printed too, as the XCTest runner does.
        @Test func aScoreTestRecordsItsFeaturesHeldIssues() async {
            let file = Self.file("Recorded")
            let cucumber = Cucumber.shared
            defer { cucumber.scoreTests = CoverageScoreTestState() }
            cucumber.scoreTests.start(CoverageScoreTestState.key(of: file, line: 1))
            cucumber.receive(Self.issue(.coverage, severity: .error, file: file))
            cucumber.receive(Self.issue(.redundancy, file: file))
            await withKnownIssue {
                await cucumber.runScoreTest(.coverage, file: file.path, title: "Recorded", line: 1)
            } matching: { Self.isIssue($0, in: file) }
            #expect(cucumber.scoreTests.held[CoverageScoreTestState.key(of: file, line: 1)]?.map(\.kind) == [.redundancy])
        }

        @Test func aWarningRecordedInATestIsPrintedToo() {
            var lines = [String]()
            let issue = Self.issue(.redundancy, file: Self.file("Printed"))
            // A warning doesn't fail this test either.
            issue.record(asIssue: true) { lines.append($0) }
            #expect(lines == [issue.printedLine])
        }
    }
}
