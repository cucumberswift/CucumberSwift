//
//  CoverageScoreTests.swift
//  CucumberSwiftTesting
//
// The tests that record a feature's coverage scores, as the XCTest runner's do: CucumberSwiftTestingPlugin
// generates a suite named "Coverage scores" in each feature's suite, after its scenarios, with a test for
// each kind of issue. Each issue is then recorded in a test that names it, and an error fails that test
// rather than the feature's suite, where Xcode stops the test process when an issue is recorded (#509).

import Foundation
import Testing

/// A test in a feature's `Coverage scores` suite, which records one kind of the feature's issues. Public only
/// so that the generated code, which is compiled into your test target, can use it.
public struct CoverageScoreTest: Sendable {
    /// The `Coverage` test, for the feature's coverage warning or error.
    public static let coverage = Self(kind: .coverage)
    /// The `Redundancy` test, for the feature's redundancy warning or error, and the warnings on its scenarios
    /// that add no coverage of their own.
    public static let redundancy = Self(kind: .redundancy)
    /// The `Mutation` test, for the mutants that the feature's scenarios run and no test detected.
    public static let mutation = Self(kind: .mutation)

    let kind: CoverageIssue.Kind
}

/// A feature written in the Swift DSL, which a test of its `Swift DSL coverage scores` suite is run for. Public only
/// so that the generated code can use it. Its description is the feature's title, which names the test in Xcode.
public struct DSLFeatureScore: Sendable, CustomTestStringConvertible {
    let file: String
    let title: String
    let line: Int

    public var testDescription: String { title }
}

/// The issues that features' score tests record, from when each feature finishes until its tests take them.
struct CoverageScoreTestState {
    /// The features whose score tests have started and not all run, by their feature file's URL.
    private(set) var waiting = Set<String>()
    /// The issues the score tests record, by their feature file's URL.
    private(set) var held = [String: [CoverageIssue]]()

    /// The key of the feature at `line` of `file`: features written in one Swift file share the file.
    static func key(of file: URL?, line: Int?) -> String {
        "\(file?.absoluteString ?? "")#\(line ?? 0)"
    }

    /// Notes that the score tests of the feature at `key` run, so that its issues wait for them.
    mutating func start(_ key: String) {
        waiting.insert(key)
    }

    /// Holds `issue` for its feature's score tests, and returns whether it did: not when its feature has none
    /// running, as when they are left out of the run, or already ran.
    mutating func hold(_ issue: CoverageIssue) -> Bool {
        let key = Self.key(of: issue.file, line: issue.featureLine)
        guard waiting.contains(key) else { return false }
        held[key, default: []].append(issue)
        return true
    }

    /// Takes the feature's issues of `kind`, and keeps the other kinds until their own tests take them, in any
    /// order, or for good when those tests don't run. After the last of the feature's score tests, later issues
    /// of the feature are no longer held.
    mutating func take(_ kind: CoverageIssue.Kind, of key: String, isLast: Bool) -> [CoverageIssue] {
        let all = held[key] ?? []
        held[key] = all.filter { $0.kind != kind }
        if isLast {
            waiting.remove(key)
        }
        return all.filter { $0.kind == kind }
    }

    /// Takes every issue that no score test took, as when the run selects only some of a feature's score tests,
    /// and ends the waiting.
    mutating func drain() -> [CoverageIssue] {
        let rest = held.values.flatMap { $0 }
        held = [:]
        waiting = []
        return rest
    }
}

extension Cucumber {
    /// The coverage scores' settings, read from the static variables, then the environment.
    var scoreSettings: CoverageSettings {
        CoverageSettings.read(environment: environment)
    }

    /// Whether a feature's score test runs: each of them with coverage on, and the `Mutation` test only with
    /// mutation testing on too, as the XCTest runner adds them. Otherwise Swift Testing shows it as skipped.
    /// The generated tests ask when Swift Testing plans the run, after `setupSteps()`.
    public func runsScoreTest(_ test: CoverageScoreTest) -> Bool {
        loadStepDefinitions()
        return CucumberSettings.isCoverage(environment: environment) && (test.kind != .mutation || scoreSettings.isMutationTesting)
    }

    /// Runs a feature's score test, after the feature's scenarios: finishes the feature first, which scores it,
    /// unless it has finished, and records the feature's issues of the test's kind in the test. A feature
    /// finishes only once, so the first score test to run finishes it, as for a run of only some of them.
    public func runScoreTest(_ test: CoverageScoreTest, file: String, title: String, line: Int) async {
        let key = CoverageScoreTestState.key(of: URL(fileURLWithPath: file), line: line)
        scoreTests.start(key)
        await endFeature(file: file, title: title, line: line)
        let kinds = CoverageIssue.Kind.allCases.filter { $0 != .mutation || scoreSettings.isMutationTesting }
        let issues = scoreTests.take(test.kind, of: key, isLast: test.kind == kinds.last)
        issues.forEach { $0.record(asIssue: true) }
    }

    /// Reports the issues that no score test took, as when a run selects only some of a feature's score tests:
    /// printed, or recorded where ``Cucumber/coverageRecordsIssuesInSuites`` is on, as `receive(_:)` does for
    /// a feature with no score tests.
    func reportUntakenScoreIssues(asIssue: Bool, output: (String) -> Void = { print($0) }) {
        scoreTests.drain().forEach { $0.record(asIssue: asIssue, output: output) }
    }

    /// Runs a score test of a feature written in the Swift DSL, as ``runScoreTest(_:file:title:line:)`` does for a
    /// feature file.
    public func runScoreTest(_ test: CoverageScoreTest, feature: DSLFeatureScore) async {
        await runScoreTest(test, file: feature.file, title: feature.title, line: feature.line)
    }

    /// Where the coverage reporter sends a feature's issue: held for the feature's score tests while they run,
    /// or else printed, or recorded in the feature's suite with ``Cucumber/coverageRecordsIssuesInSuites``.
    func receive(_ issue: CoverageIssue) {
        guard !scoreTests.hold(issue) else { return }
        issue.record(asIssue: scoreSettings.recordsIssuesInSuites)
    }
}
