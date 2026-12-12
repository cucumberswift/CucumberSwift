//
//  CoverageReporter.swift
//  CucumberSwift
//
//  Shared with CucumberSwiftTesting through the Sources/CucumberSwiftTesting/Coverage symlink: both runners
//  have `CucumberTestObserver`, `Scenario` and `Feature` with the same members.
//

import Foundation

/// Writes each scenario's code coverage when ``Cucumber/coverage`` is on, through ``CoverageRecorder``, and
/// reports each feature's scores when it finishes: it prints them, and records a warning or an error on the
/// feature file for a score past its level.
///
/// The runner always installs it, because it builds its observers before `setupSteps()` can turn coverage
/// on. It reads whether coverage is on, and the settings, when the first scenario starts.
final class CoverageReporter: CucumberTestObserver {
    static let processWithCoverageOffMessage = "CucumberSwift coverage: the test launched a process with Cucumber.coverageEnvironment(forProcess:), but"
        + " coverage is off, so the process isn't measured. In auto mode, coverage is on only when the test bundle is built"
        + " with code coverage. Set Cucumber.coverage = true in setupSteps(), or set CUCUMBER_COVERAGE to YES."

    private let isEnabled: () -> Bool
    private let coveragePath: () -> String?
    private let settings: () -> CoverageSettings
    private let record: (CoverageIssue) -> Void
    private let counters: () -> ProfileCounters
    private let output: (String) -> Void
    private(set) var recorder: CoverageRecorder?
    private var readSettings = CoverageSettings()
    /// The line of the `Feature:` that is finishing, which its issues carry.
    private var finishingFeatureLine: Int?
    /// The mutation report, read once, when the first feature with a Mutation score finishes.
    private var mutationReport: Result<MutationReport, MutationReport.ReadError>?
    private var hasAsked = false
    /// Whether a test asked for a process's environment while coverage was off, which measures nothing.
    private var askedForProcessWithCoverageOff = false
    /// The running scenario's steps that finished, and how many of its steps are its Background's.
    private var finishedSteps = 0
    private var backgroundStepCount = 0

    /// The lines of the scenario's steps after its Background, which the examples of a Scenario Outline
    /// share, and no two other scenarios do.
    static func group(of scenario: Scenario) -> String {
        let steps = scenario.steps.dropFirst(scenario.backgroundStepCount)
        guard !steps.isEmpty else { return "line \(scenario.location.line)" }
        return steps.map { "\($0.location.line)" }.joined(separator: ",")
    }

    init(isEnabled: @escaping () -> Bool,
         coveragePath: @escaping () -> String?,
         settings: @escaping () -> CoverageSettings = { CoverageSettings() },
         record: @escaping (CoverageIssue) -> Void = { _ in
             // Without a way to record issues, the scores are only printed.
         },
         counters: @escaping () -> ProfileCounters = { .loaded() },
         output: @escaping (String) -> Void = { print($0) }) {
        self.isEnabled = isEnabled
        self.coveragePath = coveragePath
        self.settings = settings
        self.record = record
        self.counters = counters
        self.output = output
    }

    func testSuiteStarted(at _: Date) {
        // Coverage starts with the first scenario, once `setupSteps()` has set the settings.
    }

    func testSuiteFinished(at _: Date) {
        if askedForProcessWithCoverageOff, recorder == nil {
            output(Self.processWithCoverageOffMessage)
        }
        guard let recorder else { return }
        let manifest = recorder.writeManifest()
        for notice in recorder.notices + recorder.processProblems {
            output("CucumberSwift coverage: \(notice)")
        }
        // TEMPORARY (#632)
        if ProcessInfo.processInfo.environment["CUCUMBER_COVERAGE_DEBUG"] != nil {
            recorder.processDebugReport().forEach { output("CucumberSwift coverage: \($0)") }
        }
        if let problem = recorder.manifest.problem ?? recorder.manifest.scoresProblem.map({ "No scores: \($0)." }) {
            output("CucumberSwift coverage: \(problem)")
        } else if recorder.manifest.ranNoMeasuredCode {
            output(CoverageReport.noMeasuredCodeMessage(sources: readSettings.sources))
        }
        if let manifest {
            output("CucumberSwift coverage: \(recorder.manifest.scenarios.count) scenarios in \(manifest.deletingLastPathComponent().path)")
        }
    }

    func didStart(feature _: Feature, at _: Date) {
        // A feature's scores come from its scenarios, which each start their own measurement.
    }

    /// Starts measuring, with coverage on, once the settings are set: when the first scenario starts, or when a test
    /// asks for ``processEnvironment(name:binariesIn:)`` before it.
    private func startIfNeeded() {
        guard !hasAsked else { return }
        hasAsked = true
        let path = coveragePath()
        if isEnabled(), let folder = CoverageRecorder.coverageFolder(path: path) {
            readSettings = settings()
            recorder = CoverageRecorder(coverageFolder: folder, counters: counters(), settings: readSettings, removesEarlierRuns: path == nil)
        }
    }

    /// The environment to launch a process with, so that CucumberSwift measures the code it runs, as
    /// `Cucumber.coverageEnvironment(forProcess:binariesIn:)` documents. Empty with coverage off.
    func processEnvironment(name: String, binariesIn folders: [URL]) -> [String: String] {
        guard isEnabled() else {
            askedForProcessWithCoverageOff = true
            return [:]
        }
        startIfNeeded()
        return recorder?.processEnvironment(name: name, binariesIn: folders) ?? [:]
    }

    func didStart(scenario: Scenario, at _: Date) {
        startIfNeeded()
        finishedSteps = 0
        backgroundStepCount = scenario.backgroundStepCount
        recorder?.scenarioStarted()
    }

    func didStart(step _: Step, at _: Date) {
        recorder?.stepStarted()
    }

    /// Records a finishing feature's issue, with the line of the feature, which tells apart features that share a file.
    private func emit(_ issue: CoverageIssue) {
        var issue = issue
        issue.featureLine = finishingFeatureLine
        record(issue)
    }

    func didFinish(feature: Feature, result _: Reporter.Result, duration _: Measurement<UnitDuration>) {
        finishingFeatureLine = Int(feature.location.line)
        defer { finishingFeatureLine = nil }
        let detections = reportMutation(of: feature)
        let parts = recorder?.featureFinished(feature: feature.uri,
                                              featureName: feature.title,
                                              line: Int(feature.location.line),
                                              detections: detections) ?? []
        for part in parts {
            let report = CoverageReport.report(part,
                                               featureName: feature.title,
                                               featureLine: Int(feature.location.line),
                                               file: feature.coverageIssueFile,
                                               settings: readSettings)
            output(report.summary)
            report.issues.forEach(emit)
        }
    }

    /// Prints what the feature's Mutation test finds and records its issues, with mutation testing on. It reads the
    /// feature's scenarios from the recorder, so it runs before the recorder finishes the feature. Without a report,
    /// or with one it can't read, the feature gets an error, so that turning mutation testing on never passes silently.
    ///
    /// Returns the mutants each scenario detected, for the redundancy to judge the scenarios by them too, or nil when
    /// the redundancy judges by code alone: with mutation testing off, or without a report that is up to date.
    private func reportMutation(of feature: Feature) -> CoverageScores.Detections? {
        guard readSettings.isMutationTesting, let recorder else { return nil }
        guard recorder.code != nil else {
            output("CucumberSwift mutation: \(feature.title): no Mutation test, because coverage has no scores.")
            return nil
        }
        let line = Int(feature.location.line)
        guard let path = readSettings.mutationReport else {
            let message = "Mutation testing is on, but no mutation report is set. Run `swift run cucumberswift-cli mutation-test`, then set "
                + "Cucumber.mutationReport or CUCUMBER_MUTATION_REPORT to the mutation-report.json it writes to .build/mutation-testing."
            emit(CoverageIssue(severity: .error, message: message, file: feature.coverageIssueFile, line: line, kind: .mutation))
            return nil
        }
        let read = mutationReport ?? MutationReport.read(path: path)
        mutationReport = read
        switch read {
            case .failure(let error):
                let message = "Mutation testing is on, but \(error.message). Run `swift run cucumberswift-cli mutation-test` to write it."
                emit(CoverageIssue(severity: .error, message: message, file: feature.coverageIssueFile, line: line, kind: .mutation))
                return nil
            case .success(let report):
                let code = MutationFindings.CodeLookup(regions: recorder.regions(file:line:column:)) { file in
                    recorder.sourcePath(endingWith: file).flatMap { try? String(contentsOfFile: $0, encoding: .utf8) }
                }
                let findings = MutationFindings.make(report: report,
                                                     scenarios: recorder.scenarios(of: feature.uri, line: line),
                                                     code: code,
                                                     file: feature.coverageIssueFile,
                                                     featureLine: line,
                                                     feature: MutationReport.feature(ofURI: feature.uri))
                record(findings: findings, for: feature)
                guard findings?.isOutOfDate != true else { return nil }
                return CoverageScores.Detections(kills: findings?.kills ?? [:], changes: findings?.changes ?? [:])
        }
    }

    private func record(findings: MutationFindings?, for feature: Feature) {
        guard let findings else {
            output("CucumberSwift mutation: \(feature.title): no mutant in the code its scenarios run")
            return
        }
        guard findings.counted > 0 else {
            output("CucumberSwift mutation: \(feature.title): the mutation report can't score its scenarios, see the error")
            findings.issues.forEach(emit)
            return
        }
        let result = findings.survived == 0 ? "detected all" : "missed \(findings.survived) of"
        output("CucumberSwift mutation: \(feature.title): its scenarios \(result) \(findings.counted) mutants in the code they run")
        findings.issues.forEach(emit)
    }

    func didFinish(scenario: Scenario, result _: Reporter.Result, duration: Measurement<UnitDuration>) {
        recorder?.scenarioFinished(CoverageRecorder.FinishedScenario(feature: scenario.feature?.uri ?? "",
                                                                     featureName: scenario.feature?.title ?? "",
                                                                     line: Int(scenario.location.line),
                                                                     name: scenario.title,
                                                                     tags: scenario.tags,
                                                                     duration: duration.converted(to: .seconds).value,
                                                                     group: Self.group(of: scenario),
                                                                     rule: scenario.rule,
                                                                     featureLine: scenario.feature.map { Int($0.location.line) },
                                                                     issueFile: scenario.feature?.coverageIssueFile))
    }

    func didFinish(step: Step, result _: Reporter.Result, duration _: Measurement<UnitDuration>) {
        // The Background's steps come first, so its last one is the scenario's step at that count.
        recorder?.stepFinished(line: Int(step.location.line), isBackground: finishedSteps < backgroundStepCount)
        finishedSteps += 1
        if finishedSteps == backgroundStepCount {
            recorder?.backgroundFinished()
        }
    }
}
