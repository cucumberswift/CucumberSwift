//
//  Cucumber.swift
//  CucumberSwift
//
//  Created by Tyler Thompson on 4/7/18.
//  Copyright © 2018 Tyler Thompson. All rights reserved.
//

import Foundation
import XCTest
// Step definitions use CucumberSwiftExpressions' types, such as `Match` and `CucumberExpression`.
// Re-exporting it means `import CucumberSwift` is enough, also with MemberImportVisibility on.
@_exported import CucumberSwiftExpressions

@objc public class Cucumber: NSObject { // swiftlint:disable:this type_body_length
    /// A step definition's body: synchronous, or async and run to completion by `AsyncStepRunner`.
    private enum StepBody {
        case sync(Step.Execute)
        case async(Step.AsyncExecute)
    }

    @objc public static let shared = Cucumber()

    private static let verboseFlag = Locked(false)

    /// Set to `true` to print each feature, scenario and step, with its result and duration, as it
    /// runs. Set it before the tests start, for example in `setupSteps()`. The `CUCUMBER_VERBOSE`
    /// environment variable and ``StepImplementation/verbose`` turn it on too.
    public static var verboseOutput: Bool {
        get { verboseFlag.snapshot }
        set { verboseFlag.withLock { $0 = newValue } }
    }

    var features = [Feature]()
    var currentStep: Step?
    let runningTestCaseObserver = RunningTestCaseObserver()
    let parallelWorkerObserver = ParallelWorkerObserver()
    /// The test XCTest is running, so a failure can be recorded on it with a location of our choosing.
    var runningTestCase: XCTestCase? { runningTestCaseObserver.testCase }
    var reportName: String = TestBundleFiles.resultsName
    var environment: [String: String] = ProcessInfo.processInfo.environment

    private var reverseOrderForAfterHooks: Bool {
        (Cucumber.shared as? StepImplementation)?.reverseOrderForAfterHooks ?? false
    }

    private var _beforeFeatureHooks = [FeatureHook]()
    var beforeFeatureHooks: [FeatureHook] {
        get {
            _beforeFeatureHooks.sorted()
        } set {
            _beforeFeatureHooks = newValue
        }
    }
    private var _afterFeatureHooks = [FeatureHook]()
    var afterFeatureHooks: [FeatureHook] {
        get {
            reverseOrderForAfterHooks ? _afterFeatureHooks.sorted().reversed() : _afterFeatureHooks.sorted()
        } set {
            _afterFeatureHooks = newValue
        }
    }
    private var _beforeScenarioHooks = [ScenarioHook]()
    var beforeScenarioHooks: [ScenarioHook] {
        get {
            _beforeScenarioHooks.sorted()
        } set {
            _beforeScenarioHooks = newValue
        }
    }
    private var _afterScenarioHooks = [ScenarioHook]()
    var afterScenarioHooks: [ScenarioHook] {
        get {
            reverseOrderForAfterHooks ? _afterScenarioHooks.sorted().reversed() : _afterScenarioHooks.sorted()
        } set {
            _afterScenarioHooks = newValue
        }
    }
    private var _beforeStepHooks = [StepHook]()
    var beforeStepHooks: [StepHook] {
        get {
            _beforeStepHooks.sorted()
        } set {
            _beforeStepHooks = newValue
        }
    }
    private var _afterStepHooks = [StepHook]()
    var afterStepHooks: [StepHook] {
        get {
            reverseOrderForAfterHooks ? _afterStepHooks.sorted().reversed() : _afterStepHooks.sorted()
        } set {
            _afterStepHooks = newValue
        }
    }

    var hookedFeatures       = [Feature]()
    /// The features whose `AfterFeature` hooks have run, so that none finishes twice.
    var finishedFeatures     = [Feature]()
    var hookedScenarios      = [Scenario]()
    /// Whether `BeforeFeature` or `AfterFeature` hooks are running. The current step is set then, but no
    /// scenario is running, so `Scenario.state(_:)` fails.
    private(set) var isRunningFeatureHooks = false
    var failedScenarios      = [Scenario]()
    lazy var reporters: [CucumberTestObserver] = {
        // Always installed, because the reporters are built before `setupSteps()` can set
        // `Cucumber.verboseOutput`. It asks on every line whether it should print.
        // swiftlint:disable trailing_closure
        var observers: [CucumberTestObserver?] = [
            CucumberJSONReporter(),
            VerboseReporter(isEnabled: { [weak self] in self?.isVerbose ?? false }),
            CoverageReporter(isEnabled: { FeatureFlags.isCoverage },
                             coveragePath: { FeatureFlags.coveragePath },
                             settings: { CoverageScoreTests.settings() },
                             record: { [weak self] in CoverageScoreTests.receive($0, in: self?.runningTestCase) })
        ]
        // swiftlint:enable trailing_closure
        observers += (self as? CucumberTestObservable)?.observers ?? []
        return observers.compactMap { $0 }
    }()

    /// Whether to print each feature, scenario and step as it runs.
    var isVerbose: Bool {
        Cucumber.verboseOutput || VerboseReporter.isEnabled(in: environment) || ((Cucumber.shared as? StepImplementation)?.verbose ?? false)
    }

    override public init() {
        super.init()
        XCTestObservationCenter.shared.addTestObserver(self)
        XCTestObservationCenter.shared.addTestObserver(runningTestCaseObserver)
        XCTestObservationCenter.shared.addTestObserver(parallelWorkerObserver)
    }

    init(withString string: String) {
        super.init()
        parseIntoFeatures(string)
    }

    @objc public static func Load() {
        guard let testSuiteInit = class_getClassMethod(XCTestSuite.self, #selector(XCTestSuite.init(forTestCaseWithName:))),
              let swizzledInit = class_getClassMethod(self, #selector(Cucumber.testCaseWith(name:))) else {
            return
        }
        method_exchangeImplementations(testSuiteInit, swizzledInit)
    }

    @objc static func testCaseWith(name: String) -> XCTestSuite? {
        if name == "CucumberTest" {
            return CucumberTest.defaultTestSuite
        }

        guard let className = name.components(separatedBy: "/").first,
              let testCaseClass = Bundle.allBundles.compactMap({
                  $0.classNamed(className)
              }).first else { return nil }

        return XCTestSuite(forTestCaseClass: testCaseClass)
    }

    func readFromFeaturesFolder(in testBundle: Bundle) {
        TestBundleFiles.featureFiles(at: TestBundleFiles.featuresFolder(in: testBundle)).forEach { url in
            if let string = try? String(contentsOf: url, encoding: .utf8) {
                Cucumber.shared.parseIntoFeatures(string, uri: url.absoluteString)
            }
        }
    }

    /// Runs one hook. XCTest can end the test a hook records an expected failure in, as XCUITest does for an
    /// app that fails to launch, so the hook ends there and the scenario goes on (#651): see `TestInterruption`.
    @discardableResult
    func runHook(_ hook: () -> Void) -> Bool {
        TestInterruption.continuingAfterExpectedFailure(in: currentStep?.testCase ?? runningTestCase, hook)
    }

    /// Runs the step hooks for the step, each as `runHook` does.
    func runStepHooks(_ hooks: [StepHook], for step: Step) {
        hooks.forEach { hook in runHook { hook.hook(step) } }
    }

    func setupBeforeHooksFor(_ step: Step) {
        if let feature = step.scenario?.feature,
           !hookedFeatures.contains(where: { $0 === feature }) {
            hookedFeatures.append(feature)
            feature.startDate = Date()
            runFeatureHooks(beforeFeatureHooks, for: feature)
            reporters.forEach { $0.didStart(feature: feature, at: Date()) }
        }
        if let scenario = step.scenario,
           !hookedScenarios.contains(where: { $0 === scenario }) {
            hookedScenarios.append(scenario)
            // A scenario starts before its BeforeScenario hooks, as with the Swift Testing runner, so its coverage and
            // its duration include them.
            scenario.startDate = Date()
            reporters.forEach { $0.didStart(scenario: scenario, at: scenario.startDate) }
            beforeScenarioHooks.forEach { hook in runHook { hook.hook(scenario) } }
        }
    }

    func setupAfterHooksFor(_ step: Step) {
        if let scenario = step.scenario,
           let lastScenarioStep = scenario.steps.last,
           lastScenarioStep === step {
            Cucumber.shared.afterScenarioHooks.forEach { hook in runHook { hook.hook(scenario) } }
            scenario.internalState.removeAll()
            let result: Reporter.Result = (scenario.steps.contains { $0.result == .failed || $0.result == .ambiguous }) ? .failed : .passed
            reporters.forEach { $0.didFinish(scenario: scenario,
                                             result: result,
                                             duration: Measurement(value: Date().timeIntervalSince(scenario.startDate),
                                                                   unit: .seconds))
            }
        }
        guard let feature = step.scenario?.feature else { return }
        // In a parallel run the feature file's last step can run first, or in another worker. A feature then
        // ends in the teardown of its class's last test, with whole features, or else once this worker has
        // run all of its tests (`finishStartedFeatures`).
        if ParallelTesting.defersFeatureEnds {
            if ParallelTesting.isLastStepOfFeatureClass(step) {
                finish(feature)
            }
        } else if let lastStep = feature.scenarios.last(where: { !$0.steps.isEmpty })?.steps.last,
                  lastStep === step {
            finish(feature)
        }
    }

    private func runFeatureHooks(_ hooks: [FeatureHook], for feature: Feature) {
        isRunningFeatureHooks = true
        defer { isRunningFeatureHooks = false }
        hooks.forEach { hook in runHook { hook.hook(feature) } }
    }

    /// Runs the feature's `AfterFeature` hooks and tells the reporters it finished. In a parallel run, only
    /// for a feature this worker started, and once.
    func finish(_ feature: Feature) {
        guard !finishedFeatures.contains(where: { $0 === feature }) else { return }
        if ParallelTesting.defersFeatureEnds {
            guard hookedFeatures.contains(where: { $0 === feature }) else { return }
        }
        finishedFeatures.append(feature)
        runFeatureHooks(afterFeatureHooks, for: feature)
        let result: Reporter.Result = (feature.scenarios.contains { $0.steps.contains { $0.result == .failed || $0.result == .ambiguous } }) ? .failed : .passed
        reporters.forEach { $0.didFinish(feature: feature,
                                         result: result,
                                         duration: Measurement(value: Date().timeIntervalSince(feature.startDate),
                                                               unit: .seconds))
        }
    }

    /// Finishes the feature if it started and hasn't finished. Its last scenario finishes it, so this
    /// matters when a tag left that scenario out, as for the feature's coverage score tests, which need
    /// its scores.
    func finishIfStarted(_ feature: Feature) {
        guard hookedFeatures.contains(where: { $0 === feature }) else { return }
        finish(feature)
    }

    /// In a parallel run, finishes each feature this worker started and hasn't finished, in the order it
    /// started them, once it has run all of its tests. No test is running then, so XCTest records no
    /// failure: an async hook's thrown error is printed instead (`AsyncStepRunner.isOutsideTest`).
    func finishStartedFeatures() {
        guard ParallelTesting.defersFeatureEnds else { return }
        currentStep = nil
        AsyncStepRunner.isOutsideTest = true
        defer { AsyncStepRunner.isOutsideTest = false }
        hookedFeatures.forEach(finish)
    }

    func parseIntoFeatures(_ string: String, uri: String = "") {
        let tokens = Lexer(string, uri: uri).lex()
        features.append(contentsOf: AST.standard.parse(tokens, inFile: uri)
            .map { Feature(with: $0, uri: uri) })
    }

    /// Every step definition that matches the text, from every step it could run on, each counted once,
    /// with the first such step.
    private func matchingDefinitions(keyword: Step.Keyword?, matching: String) -> [(definition: Step.Definition, step: Step)] {
        var matches = [(definition: Step.Definition, step: Step)]()
        let steps = features.flatMap { $0.scenarios.flatMap { $0.steps } }
        for step in steps where keyword.map({ step.keyword.contains($0) }) ?? true {
            for definition in step.matchingDefinitions where definition.matches(matching) {
                if !matches.contains(where: { $0.definition === definition }) {
                    matches.append((definition: definition, step: step))
                }
            }
        }
        return matches
    }

    func executeFirstStep(keyword: Step.Keyword? = nil, matching: String) {
        let matches = matchingDefinitions(keyword: keyword, matching: matching)
        guard let (definition, step) = matches.first else {
            XCTFail("No CucumberSwift expression found that matches step '\(matching)'")
            return
        }
        if matches.count > 1 {
            XCTFail(CucumberTest.ambiguousStepMessage(step: matching, definitions: matches.map(\.definition)))
        } else {
            Self.failOnError(in: currentStep?.testCase) { try definition.execute?(matching, step) }
        }
    }

    /// From inside an async step or hook, runs the first matching step definition and waits for it.
    @MainActor
    func executeFirstStep(keyword: Step.Keyword? = nil, matching: String) async {
        let matches = matchingDefinitions(keyword: keyword, matching: matching)
        guard let (definition, step) = matches.first else {
            XCTFail("No CucumberSwift expression found that matches step '\(matching)'")
            return
        }
        guard matches.count == 1 else {
            XCTFail(CucumberTest.ambiguousStepMessage(step: matching, definitions: matches.map(\.definition)))
            return
        }
        let testCase = currentStep?.testCase
        let failureCount = Self.failureCounter.snapshot
        let failuresBefore = failureCount(testCase)
        do {
            if let executeAsync = definition.executeAsync {
                try await executeAsync(matching, step)
            } else {
                try definition.execute?(matching, step)
            }
        } catch {
            // A failed `try #require` has already failed the test, as in `failOnError`.
            guard Self.reportsError(error, afterFailure: failureCount(testCase) > failuresBefore) else { return }
            XCTFail("ExecuteFirstStep threw error \"\(error)\"")
        }
    }

    private func attachClosureToSteps(keyword: Step.Keyword?,
                                      body: StepBody? = nil,
                                      matchesExpression: @escaping Step.MatchesExpression,
                                      line: Int,
                                      file: StaticString,
                                      executeSelector: Selector? = nil,
                                      executeClass: AnyClass? = nil) {
        let execute: Step.Execute?
        let executeAsync: Step.AsyncExecute?
        switch body {
            case .sync(let body)?:
                execute = body
                executeAsync = nil
            case .async(let body)?:
                execute = AsyncStepRunner.blockingStep(body)
                executeAsync = body
            case nil:
                execute = nil
                executeAsync = nil
        }
        let definition = Step.Definition(file: file, line: line, matches: matchesExpression, execute: execute, executeAsync: executeAsync)
        features
            .flatMap { $0.scenarios.flatMap { $0.steps } }
            .filter { step -> Bool in
                if  let k = keyword,
                    step.keyword.contains(k) {
                    return matchesExpression(step.match)
                } else if keyword == nil {
                    return matchesExpression(step.match)
                }
                return false
            }
            .forEach { step in
                step.matchingDefinitions.append(definition)
                step.result = .undefined
                step.execute = execute
                step.executeAsync = executeAsync
                step.matchesExpression = matchesExpression
                step.sourceLine = line
                step.sourceFile = file
                step.executeSelector = executeSelector
                step.executeClass = executeClass
            }
    }

    func attachClosureToSteps(keyword: Step.Keyword? = nil,
                              regex: String,
                              callback: @escaping (([String], Step) throws -> Void),
                              line: Int,
                              file: StaticString) {
        guard RegularExpression.validate(regex, file: file, line: line) else { return }
        DuplicateStepDefinition.register(pattern: regex, keyword: keyword, file: file, line: line)
        attachClosureToSteps(keyword: keyword,
                             body: .sync { match, step in try callback(match.matches(for: regex), step) },
                             matchesExpression: { str in !str.matches(for: regex).isEmpty },
                             line: line,
                             file: file)
    }

    func attachClosureToSteps(keyword: Step.Keyword? = nil,
                              regex: String,
                              asyncCallback: @escaping @MainActor ([String], Step) async throws -> Void,
                              line: Int,
                              file: StaticString) {
        guard RegularExpression.validate(regex, file: file, line: line) else { return }
        DuplicateStepDefinition.register(pattern: regex, keyword: keyword, file: file, line: line)
        attachClosureToSteps(keyword: keyword,
                             body: .async { match, step in try await asyncCallback(match.matches(for: regex), step) },
                             matchesExpression: { str in !str.matches(for: regex).isEmpty },
                             line: line,
                             file: file)
    }

    func attachClosureToSteps(keyword: Step.Keyword? = nil,
                              expression: CucumberExpression,
                              callback: @escaping ((CucumberSwiftExpressions.Match, Step) throws -> Void),
                              line: Int,
                              file: StaticString) {
        // An anchored or slash-delimited expression is a regular expression. If it will not compile it
        // can never match, and matching it would trap, so report it at the step definition instead.
        if let invalid = expression.invalidRegularExpression {
            RegularExpression.errors.append(.init(message: invalid.description, file: String(file), line: line))
            return
        }
        DuplicateStepDefinition.register(pattern: expression.regex, keyword: keyword, file: file, line: line)
        attachClosureToSteps(keyword: keyword,
                             body: .sync { match, step in try callback(try XCTUnwrap(expression.match(in: match)), step) },
                             matchesExpression: { str in expression.match(in: str) != nil },
                             line: line,
                             file: file)
    }

    func attachClosureToSteps(keyword: Step.Keyword? = nil,
                              expression: CucumberExpression,
                              asyncCallback: @escaping @MainActor (CucumberSwiftExpressions.Match, Step) async throws -> Void,
                              line: Int,
                              file: StaticString) {
        if let invalid = expression.invalidRegularExpression {
            RegularExpression.errors.append(.init(message: invalid.description, file: String(file), line: line))
            return
        }
        DuplicateStepDefinition.register(pattern: expression.regex, keyword: keyword, file: file, line: line)
        attachClosureToSteps(keyword: keyword,
                             body: .async { match, step in try await asyncCallback(try XCTUnwrap(expression.match(in: match)), step) },
                             matchesExpression: { str in expression.match(in: str) != nil },
                             line: line,
                             file: file)
    }

#if compiler(>=5.7) && canImport(_StringProcessing)
    @available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, *)
    func attachClosureToSteps<Output>(keyword: Step.Keyword? = nil,
                                      regex: Regex<Output>,
                                      callback: @escaping ((Regex<Output>.Match, Step) throws -> Void),
                                      line: Int,
                                      file: StaticString) {
        attachClosureToSteps(keyword: keyword,
                             body: .sync { match, step in try callback(try XCTUnwrap(regex.wholeMatch(in: match)), step) },
                             matchesExpression: { str in (try? regex.wholeMatch(in: str)) != nil },
                             line: line,
                             file: file)
    }

    @available(iOS 16.0, macOS 13.0, tvOS 16.0, watchOS 9.0, *)
    func attachClosureToSteps<Output>(keyword: Step.Keyword? = nil,
                                      regex: Regex<Output>,
                                      asyncCallback: @escaping @MainActor (Regex<Output>.Match, Step) async throws -> Void,
                                      line: Int,
                                      file: StaticString) {
        attachClosureToSteps(keyword: keyword,
                             body: .async { match, step in try await asyncCallback(try XCTUnwrap(regex.wholeMatch(in: match)), step) },
                             matchesExpression: { str in (try? regex.wholeMatch(in: str)) != nil },
                             line: line,
                             file: file)
    }
#endif

    func attachClosureToSteps(keyword: Step.Keyword? = nil,
                              regex: String,
                              class: AnyClass,
                              selector: Selector,
                              line: Int,
                              file: StaticString) {
        guard RegularExpression.validate(regex, file: file, line: line) else { return }
        DuplicateStepDefinition.register(pattern: regex, keyword: keyword, file: file, line: line)
        attachClosureToSteps(keyword: keyword,
                             matchesExpression: { str in !str.matches(for: regex).isEmpty },
                             line: line,
                             file: file,
                             executeSelector: selector,
                             executeClass: `class`)
    }
}

extension Cucumber {
    /// Counts the failures a test has recorded. Tests replace it, so that a failure counts without failing them.
    static let failureCounter = Locked<(XCTestCase?) -> Int> { $0?.testRun?.totalFailureCount ?? 0 }

    /// Whether `error` is the one a failed `try #require` throws after Swift Testing has recorded its failure:
    /// `ExpectationFailedError`. CucumberSwift doesn't import Testing, so the type is known by its name.
    static func isAlreadyRecorded(_ error: any Error) -> Bool {
        String(reflecting: type(of: error)) == "Testing.ExpectationFailedError"
    }

    /// Runs `body`, and fails `testCase` at `file` and `line` with an error it throws, as `XCTAssertNoThrow`
    /// does, unless Swift Testing has already failed `testCase` for that error. A failed `try #require` then
    /// fails the test once, as a failed `#expect` does. Without XCTest's interop with Swift Testing, which
    /// Xcode 16 lacks, nothing fails the test before the error, so the error still fails it.
    static func failOnError(in testCase: XCTestCase?,
                            file: StaticString = #filePath,
                            line: UInt = #line,
                            _ body: () throws -> Void) {
        let count = failureCounter.snapshot
        failOnError(failureCount: { count(testCase) }, file: file, line: line, body)
    }

    /// Like `failOnError(in:file:line:_:)`, with the test's failures counted by `failureCount`.
    static func failOnError(failureCount: () -> Int, file: StaticString, line: UInt, _ body: () throws -> Void) {
        let failuresBefore = failureCount()
        do {
            try body()
        } catch {
            guard reportsError(error, afterFailure: failureCount() > failuresBefore) else { return }
            XCTAssertNoThrow(try { throw error }(), file: file, line: line)
        }
    }

    /// Whether an error a step or hook threw fails its test: always, unless the error is one Swift Testing
    /// already recorded and the test has failed since the step or hook started.
    static func reportsError(_ error: any Error, afterFailure hasFailed: Bool) -> Bool {
        !(hasFailed && isAlreadyRecorded(error))
    }
}
