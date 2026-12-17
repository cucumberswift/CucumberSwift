//
//  CucumberTestCase.swift
//  CucumberSwift
//
//  Created by Tyler Thompson on 8/25/18.
//  Copyright © 2018 Tyler Thompson. All rights reserved.
//

import Foundation
import XCTest

open class CucumberTest: XCTestCase {
    static var didRun = false

    private(set) static var hasBeenBuilt = false
    static var featuresLoaded = false

    /// Calls `failStep` for the steps that no step definition matches, so that a replacement of
    /// `failStep` still sees their failures, now that each one fails in its own test.
    private static let missingStepDefinitionReporter: CucumberTest = MissingStepDefinitionReporter()

    #if DEBUG
    static func resetSetUp() {
        hasBeenBuilt = false
        featuresLoaded = false
        ParallelTesting.reset()
        ScenarioRuns.reset()
        CoverageScoreTests.reset()
    }
    #endif

    override public class var defaultTestSuite: XCTestSuite {
        Cucumber.shared.reporters.forEach { $0.testSuiteStarted(at: Date()) }

        // XCTest discovers CucumberTest in both the test bundle and the framework,
        // calling defaultTestSuite for each. Only the first call should return a
        // populated suite. Subsequent calls return an empty suite to prevent double
        // execution of scenarios and hooks, and to avoid "Invalid attempt to start
        // a test run that has already been started".
        guard !hasBeenBuilt else {
            return XCTestSuite(name: String(describing: CucumberTest.self))
        }
        // In a parallel worker XCTest hands CucumberTest and a subclass of it, such as the one a
        // StepImplementation's `bundle` uses, to different workers. Only CucumberTest's own suite runs
        // the checks every run needs, so that they run once.
        if ParallelTesting.scenarioClassesMade && self != CucumberTest.self {
            return XCTestSuite(name: String(describing: CucumberTest.self))
        }

        let bundle = (Cucumber.shared as? StepImplementation)?.bundle
        loadFeaturesIfNeeded()

        hasBeenBuilt = true
        // Report a missing Features folder as a failing test rather than stopping the
        // process, so every other test in the bundle still runs and the reason is shown.
        guard !Cucumber.shared.features.isEmpty else {
            return noFeaturesSuite(bundle: bundle)
        }

        // In a parallel worker without the setting, every scenario would run in every worker, and xcodebuild
        // can crash as two workers record scenarios with the same name (#389). So the run fails with a message
        // that names the setting, and no scenario runs.
        if ParallelWorkerObserver.isMissingSetting() {
            ParallelWorkerObserver.reported.withLock { $0 = true }
            let name = "CucumberSwiftParallelTestingIsOff\(ProcessInfo.processInfo.processIdentifier)"
            return failureSuite(method: "ParallelTestingIsOff", message: ParallelWorkerObserver.message, name: name)
        }

        let suite = XCTestSuite(forTestCaseClass: CucumberTest.self)
        // With experimental parallel testing, each scenario's class was made before XCTest listed the
        // classes to hand to its workers, and runs on its own, so it is not part of this suite.
        generateAlltests(suite, includeScenarios: !ParallelTesting.scenarioClassesMade)
        if ParallelTesting.classesMadeTooLate, let test = classesMadeTooLateTest() {
            suite.addTest(test)
        }
        return suite
    }

    /// A test that fails, saying that parallel testing is on but each scenario's class was made too late
    /// for XCTest to hand it to a worker. Its suite then holds every scenario, which every worker that
    /// builds it runs.
    static func classesMadeTooLateTest(reportFailure: @escaping (String) -> Void = { XCTFail($0) }) -> XCTestCase? {
        let message = "Parallel testing is on, but CucumberSwift made each scenario's class after XCTest built CucumberTest's suite, "
            + "so XCTest can't hand the scenarios to workers one by one. Every scenario is in CucumberTest's suite instead, "
            + "and every worker that builds it runs them all. Turn parallel testing off with `Cucumber.parallelTesting = false`, "
            + "or report the Xcode version and the kind of test target to CucumberSwift."
        let method = TestCaseMethod(withName: "ScenarioClassesMadeTooLate") { reportFailure(message) }
        return TestCaseGenerator.initWith(className: "CucumberSwiftParallelTesting", method: method)
            .map { testCaseClass, methodSelector in
                objc_registerClassPair(testCaseClass)
                return testCaseClass.init(selector: methodSelector)
            }
    }

    static func noFeaturesSuite(bundle: Bundle?, reportFailure: @escaping (String) -> Void = { XCTFail($0) }) -> XCTestSuite {
        failureSuite(method: "FoundNoFeatures", message: noFeaturesMessage(bundle: bundle), reportFailure: reportFailure)
    }

    /// A suite with one test, which fails with `message`, in place of the suite that would run the scenarios.
    /// The class and suite are named by `name`: in a parallel run two workers can each run one, and
    /// xcodebuild can crash when two suites with the same name run at once.
    static func failureSuite(method: String, message: String, name: String = "CucumberSwift", reportFailure: @escaping (String) -> Void = { XCTFail($0) }) -> XCTestSuite { // swiftlint:disable:this line_length
        let suite = XCTestSuite(name: name == "CucumberSwift" ? String(describing: CucumberTest.self) : name)
        if let (testCaseClass, methodSelector) = TestCaseGenerator.initWith(className: name,
                                                                            method: TestCaseMethod(withName: method, closure: { reportFailure(message) })) {
            objc_registerClassPair(testCaseClass)
            suite.addTest(testCaseClass.init(selector: methodSelector))
        }
        return suite
    }

    static func noFeaturesMessage(bundle: Bundle?) -> String {
        guard let bundle = bundle else {
            return "CucumberSwift found no features to run, because Cucumber does not conform to StepImplementation in this test bundle. "
                + "Add `extension Cucumber: StepImplementation` with a `bundle` and a `setupSteps()`."
        }
        return "CucumberSwift found no features to run. It looks for a folder named Features (case sensitive) in \(bundle.bundleURL.path), "
            + "the bundle your StepImplementation's `bundle` returns. "
            + "With Swift Package Manager, add `resources: [.copy(\"Features\")]` to your test target and return `Bundle.module`. "
            + "With Bazel, add the folder as `structured_resources` of an `apple_resource_group`, "
            + "with `strip_structured_resources_prefixes` set so that it lands at the bundle's root as Features. "
            + "If you use the DSL, define your features in `setupSteps()`."
    }

    static func generateAlltests(_ rootSuite: XCTestSuite, includeScenarios: Bool = true) {
        let stubsSuite = XCTestSuite(name: "GeneratedSteps")
        var stubTests = [XCTestCase]()
        createTestCaseForStubs(&stubTests)
        stubTests.forEach { stubsSuite.addTest($0) }
        rootSuite.addTest(stubsSuite)

        // With experimental parallel testing, each scenario's class was made before XCTest listed the
        // classes to hand to its workers, and runs on its own, so it is not part of this suite.
        guard includeScenarios else { return }
        if FeatureFlags.isOneTestPerScenario {
            addScenarioTests(to: rootSuite)
            return
        }

        let runs = scenariosToRun()
        for (index, suite) in scenarioSuites(runs).enumerated() {
            rootSuite.addTest(suite)
            if let scores = scoreTests(after: runs[index].feature, next: runs.dropFirst(index + 1).first?.feature) {
                rootSuite.addTest(scores)
            }
        }
    }

    /// With coverage on, the feature's score tests, after its last scenario, which is the one before a
    /// scenario of another feature, `next`, or the last of all.
    static func scoreTests(after feature: Feature, next: Feature?) -> XCTestSuite? {
        guard next !== feature else { return nil }
        let className = generatedTestName(feature.title) + readFeatureScenarioDelimiter() + generatedTestName("Coverage scores")
        return CoverageScoreTests.suite(for: feature, className: className)
    }

    /// A suite for each scenario that will run, holding the tests of the class made for it: one for each step.
    static func scenarioSuites(_ runs: [ScenarioToRun] = scenariosToRun()) -> [XCTestSuite] {
        let delimiter = readFeatureScenarioDelimiter()
        return runs.map { run in
            let (feature, scenario) = (run.feature, run.scenario)
            let className = run.prefix + generatedTestName(feature.title) + delimiter
            let childSuite = XCTestSuite(name: className + generatedTestName(scenario.title))
            var tests = [XCTestCase]()
            createTestCaseFor(className: className, scenario: scenario, tests: &tests)
            tests.forEach { childSuite.addTest($0) }
            return childSuite
        }
    }

    private static func createTestCaseForStubs(_ tests: inout [XCTestCase]) {
        let stubs = StubGenerator.getStubs(for: Cucumber.shared.features)
        let generatedSwift = stubs.map(\.generatedSwift).joined(separator: "\n")

        guard !stubs.isEmpty else { return }
        if let (testCaseClass, methodSelector) = TestCaseGenerator.initWith(className: "Generated Steps", method: TestCaseMethod(withName: "GenerateStepsStubsIfNecessary", closure: {
            XCTContext.runActivity(named: "Pending Steps") { activity in
                let attachment = stubAttachment(named: "GENERATED_Unimplemented_Step_Definitions.swift",
                                                generatedSwift: generatedSwift)
                attachment.lifetime = .keepAlways
                activity.add(attachment)
            }
        })) {
            objc_registerClassPair(testCaseClass)
            tests.append(testCaseClass.init(selector: methodSelector))
        }
    }

    private static func createTestCaseFor(className: String, scenario: Scenario, tests: inout [XCTestCase]) {
        let testCase = TestCaseGenerator.makeClass(className: className.appending(generatedTestName(scenario.title)),
                                                   superclass: StepTestCase.superclass)
        guard let testCase = testCase else { return }
        objc_registerClassPair(testCase)
        addStepTests(to: testCase, for: scenario, tests: &tests)
    }

    /// Adds a test for each of the scenario's steps to the class, each named with `methodNamePrefix` first.
    static func addStepTests(to testCase: XCTestCase.Type, for scenario: Scenario, methodNamePrefix: String = "", tests: inout [XCTestCase]) {
        scenario
            .steps
            .enumerated()
            .lazy
            .compactMap { index, step -> (step: Step, XCTestCase.Type, Selector)? in // swiftlint:disable:this large_tuple
                let method = step.method(at: index, of: scenario.steps.count, methodNamePrefix: methodNamePrefix)
                if let methodSelector = TestCaseGenerator.addTestMethod(testCase: testCase, method: method) {
                    return (step, testCase, methodSelector)
                }
                return nil
            }
            .map { step, testCaseClass, methodSelector -> (Step, XCTestCase) in
                return (step, testCaseClass.init(selector: methodSelector))
            }
            .forEach { step, testCase in
                testCase.addTeardownBlock {
                    (step.executeInstance as? XCTestCase)?.tearDown()
                    step.runAfterStepHooks()
                    Cucumber.shared.setupAfterHooksFor(step)
                    step.endTime = Date()
                }
                step.continueAfterFailure ?= (Cucumber.shared as? StepImplementation)?.continueTestingAfterFailure ?? testCase.continueAfterFailure
                step.testCase = testCase
                StepTestCase.setStep(step, of: testCase)
                testCase.continueAfterFailure = step.continueAfterFailure
                tests.append(testCase)
            }
    }

    override open func invokeTest() {
        guard !Self.didRun else {
            return
        }
        Self.didRun = true
        super.invokeTest()
    }

    // A test case needs at least one test to trigger the observer
    final func testGherkin() {
        let gherkinErrors = Gherkin.errors.snapshot
        XCTAssert(gherkinErrors.isEmpty, "Gherkin language errors found:\n\(gherkinErrors.joined(separator: "\n"))")

        gherkinErrors.forEach {
            XCTFail($0)
        }

        Self.reportInvalidRegularExpressions(RegularExpression.errors.snapshot) { [self] in failStep($0) }
        Self.reportInvalidRegularExpressions(DuplicateStepDefinition.errors) { [self] in failStep($0) }
        Self.reportInvalidRegularExpressions(MisplacedStepDefinition.errors) { [self] in failStep($0) }
        // A step that no step definition matches fails in its own test, or its scenario's, not here.
    }

    /// A generated step definition as an attachment. The type must be Swift source, not the bare extension
    /// "swift", which is not a type identifier: Xcode then cannot preview the attachment or open it.
    static func stubAttachment(named name: String, generatedSwift: String) -> XCTAttachment {
        XCTAttachment(uniformTypeIdentifier: "public.swift-source",
                      name: name,
                      payload: generatedSwift.data(using: .utf8),
                      userInfo: nil)
    }

    /// The attachment name for a missing step's stub. Xcode saves each attachment as a file named after it,
    /// so the feature file's full path would overflow the 255-byte file name limit in a deep checkout and
    /// Xcode would drop the attachment. The file's own name and the line locate the step just as well, and
    /// the file's name is shortened, if need be, so the whole name stays within the limit.
    static func stubAttachmentName<Line: CustomStringConvertible>(sourceFile: URL, line: Line) -> String {
        let suffix = ":\(line)"
        var name = sourceFile.lastPathComponent
        while name.utf8.count + suffix.utf8.count > 255 {
            name.removeLast()
        }
        return name + suffix
    }

    /// The failure for a step that no step definition matches. A step definition whose regular expression
    /// will not compile is never attached, so its steps land here too; when there are any, say where they
    /// are, so the consumer does not write a second definition for a step they already defined.
    static func missingStepDefinitionMessage(generatedSwift: String,
                                             invalidRegularExpressions: [RegularExpression.Problem]) -> String {
        let locations = invalidRegularExpressions.compactMap { problem -> String? in
            guard let file = problem.file, let line = problem.line else { return nil }
            return "\(URL(fileURLWithPath: file).lastPathComponent):\(line)"
        }
        let suggestion = "the following Swift code to your step implementation file: \n\(generatedSwift)"
        guard let last = locations.last else {
            return "No CucumberSwift expression found that matches this step. Try adding \(suggestion)"
        }
        let list = locations.count == 1 ? last : locations.dropLast().joined(separator: ", ") + " and " + last
        return "No CucumberSwift expression found that matches this step. If you already wrote a step definition for it, its regular expression may not compile: see \(list). Otherwise, try adding \(suggestion)" // swiftlint:disable:this line_length
    }

    /// The failure for a step that more than one step definition matches. None of them runs, because
    /// CucumberSwift cannot tell which one the step means; the message says where each one is.
    static func ambiguousStepMessage(for step: Step) -> String {
        ambiguousStepMessage(step: "\(step.writtenKeyword) \(step.match)", definitions: step.matchingDefinitions)
    }

    static func ambiguousStepMessage(step: String, definitions: [Step.Definition]) -> String {
        let locations = definitions.map { "\(URL(fileURLWithPath: String($0.file)).lastPathComponent):\($0.line)" }
        let list = locations.count < 2 ? locations.joined() : locations.dropLast().joined(separator: ", ") + " and " + (locations.last ?? "")
        return "Ambiguous step '\(step)': it matches \(locations.count) step definitions, at \(list). Remove all but one of them, or make their patterns more specific." // swiftlint:disable:this line_length
    }

    /// Records an ambiguous step's failure at the step in its feature file, as for a step with no step definition.
    static func ambiguousStepIssue(for step: Step) -> XCTIssue {
        let location = step.location.uri.map { XCTSourceCodeLocation(fileURL: $0, lineNumber: Int(step.location.line)) }
        return XCTIssue(type: .assertionFailure,
                        compactDescription: ambiguousStepMessage(for: step),
                        detailedDescription: nil,
                        sourceCodeContext: location.map { XCTSourceCodeContext(location: $0) } ?? XCTSourceCodeContext(),
                        associatedError: nil,
                        attachments: [])
    }

    /// Fails an ambiguous step on the test XCTest is running, at the step in its feature file. With no
    /// running test known, it fails whatever test is current, without the feature-file location.
    static func recordAmbiguousStep(_ step: Step, on runningTestCase: XCTestCase?) {
        guard let runningTestCase = runningTestCase else {
            XCTFail(ambiguousStepMessage(for: step))
            return
        }
        runningTestCase.record(ambiguousStepIssue(for: step))
    }

    /// The failure for a step that no step definition matches, at the step in its feature file, with the
    /// step definition to add as an attachment.
    static func missingStepDefinitionIssue(for step: Step) -> XCTIssue {
        // The step's own feature, for when the features have been read again since its test was made.
        let generatedSwift = StubGenerator.stub(for: step, in: Cucumber.shared.features)
            ?? step.scenario?.feature.flatMap { StubGenerator.stub(for: step, in: [$0]) }
            ?? ""
        let location = step.location.uri.map { XCTSourceCodeLocation(fileURL: $0, lineNumber: Int(step.location.line)) }
        let attachments = step.location.uri.map {
            [stubAttachment(named: stubAttachmentName(sourceFile: $0, line: step.location.line), generatedSwift: generatedSwift)]
        } ?? []
        return XCTIssue(type: .assertionFailure,
                        compactDescription: missingStepDefinitionMessage(generatedSwift: generatedSwift,
                                                                         invalidRegularExpressions: RegularExpression.errors.snapshot),
                        detailedDescription: nil,
                        sourceCodeContext: location.map { XCTSourceCodeContext(location: $0) } ?? XCTSourceCodeContext(),
                        associatedError: nil,
                        attachments: attachments)
    }

    /// Fails a step that no step definition matches on the test XCTest is running: the step's own test, or
    /// its scenario's.
    static func recordMissingStepDefinition(for step: Step) {
        missingStepDefinitionReporter.failStep(missingStepDefinitionIssue(for: step))
    }

    /// Records one failure for each problem found in the step definitions, such as a regular expression
    /// that will not compile or a duplicate step definition. A problem from a step definition fails at
    /// that step definition, so Xcode marks the consumer's own line. One with no step definition, such
    /// as a `CUCUMBER_TAGS` filter, fails here.
    static func reportInvalidRegularExpressions(_ problems: [RegularExpression.Problem],
                                                file: StaticString = #filePath,
                                                line: Int = #line,
                                                record: (XCTIssue) -> Void) {
        problems.forEach { problem in
            let description: String
            let location: XCTSourceCodeLocation
            if let problemFile = problem.file, let problemLine = problem.line {
                description = problem.message
                location = XCTSourceCodeLocation(fileURL: URL(fileURLWithPath: problemFile), lineNumber: problemLine)
            } else {
                description = "\(problem.message) (in CUCUMBER_TAGS or a pattern CucumberSwift could not trace to a step definition)"
                location = XCTSourceCodeLocation(filePath: String(file), lineNumber: line)
            }
            record(XCTIssue(type: .assertionFailure,
                            compactDescription: description,
                            detailedDescription: nil,
                            sourceCodeContext: .init(location: location),
                            associatedError: nil,
                            attachments: []))
        }
    }

    public dynamic func failStep(_ issue: XCTIssue) {
        record(issue)
    }
}

/// The test case that `failStep` is called on for a step that no step definition matches. It never runs:
/// its suite has no tests, and what it records goes to the test that is running, the step's own or its
/// scenario's.
private final class MissingStepDefinitionReporter: CucumberTest {
    override static var defaultTestSuite: XCTestSuite {
        XCTestSuite(name: String(describing: Self.self))
    }

    override func record(_ issue: XCTIssue) {
        guard let runningTestCase = Cucumber.shared.runningTestCase else { return super.record(issue) }
        runningTestCase.record(issue)
    }
}

extension Step {
    func method(at index: Int, of count: Int, methodNamePrefix: String = "") -> TestCaseMethod? {
        let readable = FeatureFlags.isReadableTestNames
        // Readable names show the keyword as written; camel-case names keep the ones tests already have.
        let text = TestNames.stepText(writtenKeyword: writtenKeyword, keywordText: keywordText, match: match, readable: readable)
        return TestCaseMethod(withName: methodNamePrefix + Self.methodName(for: text, at: index, of: count, readable: readable)) {
            // Counted before the guard below, which skips the steps of a scenario that already failed, so
            // that a second start of such a scenario is still seen.
            if let scenario = self.scenario, scenario.steps.first === self {
                ScenarioRuns.recordStartAndCheck(of: scenario)
            }
            guard !Cucumber.shared.failedScenarios.contains(where: { $0 === self.scenario }),
                  !StepTestCase.skippedScenarios.contains(where: { $0.scenario === self.scenario }) else { return }
            let startTime = Date()
            self.startTime = startTime
            Cucumber.shared.currentStep = self
            Cucumber.shared.setupBeforeHooksFor(self)
            self.runBeforeStepHooks()

            func runAndReport() {
                Cucumber.shared.reporters.forEach { $0.didStart(step: self, at: startTime) }
                self.runSkippingScenarioOnXCTSkip()
                self.endTime = Date()
                Cucumber.shared.reporters.forEach { $0.didFinish(step: self, result: self.result, duration: self.executionDuration) }
            }

            #if compiler(>=5)
            XCTContext.runActivity(named: "\(self.writtenKeyword) \(self.match)") { _ in
                runAndReport()
            }
            #else
            _ = XCTContext.runActivity(named: "\(self.writtenKeyword) \(self.match)") { _ in
                runAndReport()
            }
            #endif
        }
    }

    /// Runs the step. One that throws `XCTSkip` skips its scenario: it and the steps after it don't run.
    fileprivate func runSkippingScenarioOnXCTSkip() {
        var skip: XCTSkip?
        Cucumber.failOnError(in: testCase) {
            do {
                try self.run()
            } catch let thrown as XCTSkip {
                skip = thrown
            }
        }
        if let skip = skip {
            recordSkip(skip)
        }
    }

    /// Records that the step threw `XCTSkip`, so the rest of its scenario doesn't run. A step that
    /// already failed stays failed, so the scenario is still reported as failed.
    func recordSkip(_ skip: XCTSkip) {
        if result != .failed && result != .ambiguous {
            result = .skipped
        }
        if let scenario = scenario {
            StepTestCase.skippedScenarios.append((scenario, skip.message ?? "Skipped"))
        }
    }

    /// Runs the `BeforeStep` hooks, but only for a step that runs: not an ambiguous one or one with no step definition.
    fileprivate func runBeforeStepHooks() {
        guard canExecute, !isAmbiguous else { return }
        ranBeforeStepHooks = true
        Cucumber.shared.beforeStepHooks.forEach { $0.hook(self) }
    }

    /// Runs the `AfterStep` hooks, but only for a step whose `BeforeStep` hooks ran.
    func runAfterStepHooks() {
        guard ranBeforeStepHooks else { return }
        ranBeforeStepHooks = false
        Cucumber.shared.afterStepHooks.forEach { $0.hook(self) }
    }

    fileprivate func run() throws {
        if isAmbiguous {
            // Record first: a recorded failure sets the step's result to failed, and this one is ambiguous.
            CucumberTest.recordAmbiguousStep(self, on: Cucumber.shared.runningTestCase)
            errorMessage = CucumberTest.ambiguousStepMessage(for: self)
            result = .ambiguous
            return
        }
        guard canExecute else {
            // The recorded failure fails the scenario, so the steps after this one are skipped.
            CucumberTest.recordMissingStepDefinition(for: self)
            return
        }
        if let `class` = executeClass, let selector = executeSelector {
            executeInstance = (`class` as? NSObject.Type)?.init()
            if let instance = executeInstance,
                instance.responds(to: selector) {
                    (executeInstance as? XCTestCase)?.setUp()
                    instance.perform(selector)
            }
        } else {
            try execute?(self.match, self)
        }
        if execute != nil && result != .failed {
            result = .passed
        }
    }
}
