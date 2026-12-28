//
//  InterruptedHookTests.swift
//  CucumberSwiftTests
//
//  XCUITest ends a test when an app fails to launch, whatever `continueAfterFailure` says, and also when the
//  failure is expected, and the test then passes. In a hook, that left the scenario's first step out, and the
//  steps after it still ran (#651). These tests record an issue marked as XCUITest marks a failed launch.
//

import Foundation
import XCTest
@testable import CucumberSwift

final class InterruptedHookTests: XCTestCase {
    private var events = [String]()
    /// How many times a stall was recorded.
    private var stalls = 0
    /// Every step once, in order, each after its BeforeStep hook.
    private let everyStep = [
        "before a fresh cart", "a fresh cart", "before I add an item", "I add an item",
        "before the cart holds it", "the cart holds it", "after scenario"
    ]
    /// What the step "I add an item" does, which a test may change.
    private var addAnItem: (InterruptedHookTests) throws -> Void = { $0.events.append("I add an item") }

    override func setUpWithError() throws {
        Cucumber.shared.reset()
        Cucumber.shared.failedScenarios.removeAll()
        withoutCoverageReporter {
            Cucumber.shared.reset()
            Cucumber.shared.failedScenarios.removeAll()
        }
        Cucumber.shared.parseIntoFeatures("""
        Feature: Checkout
           Scenario: Pay with a gift card
             Given a fresh cart
             When I add an item
             Then the cart holds it
        """)
        BeforeStep { [self] in events.append("before \($0.match)") }
        Given("a fresh cart") { [self] _, _ in events.append("a fresh cart") }
        When("I add an item") { [self] _, _ in try addAnItem(self) }
        Then("the cart holds it") { [self] _, _ in events.append("the cart holds it") }
        AfterScenario { [self] _ in events.append("after scenario") }
    }

    /// Forgets that the scenario ran, so that the next run of it starts afresh.
    private func resetTheRun(of steps: [Step]) {
        events = []
        steps.forEach { $0.result = .undefined }
        Cucumber.shared.hookedScenarios.removeAll()
        Cucumber.shared.failedScenarios.removeAll()
        ScenarioRuns.reset()
    }

    /// Records an issue that ends the test, as XCUITest does when an app fails to launch.
    private func stall() throws {
        stalls += 1
        let issue = XCTIssue(type: .system, compactDescription: "The launch stalled") as NSObject
        try XCTSkipUnless(issue.responds(to: NSSelectorFromString("setShouldInterruptTest:")), "This XCTest has no issue that ends a test")
        issue.setValue(true, forKey: "shouldInterruptTest")
        perform(NSSelectorFromString("recordIssue:"), with: issue)
    }

    private func expectStall(_ body: () throws -> Void) rethrows {
        let options = XCTExpectedFailure.Options()
        options.isStrict = false
        options.issueMatcher = { $0.compactDescription.contains("The launch stalled") }
        try XCTExpectFailure("The first launch can stall", options: options) { try body() }
    }

    private func stallOnceThenLaunchAgain() {
        BeforeScenario { [self] _ in
            try? expectStall { try stall() }
            events.append("not reached")
        }
        BeforeScenario { [self] _ in events.append("launch again") }
    }

    /// Runs each step as its own test does, on this test: an interruption ends that step's test and not the next's.
    private func runATestPerStep() throws {
        let scenario = try XCTUnwrap(Cucumber.shared.features.first?.scenarios.first)
        for (index, step) in scenario.steps.enumerated() {
            step.testCase = self
            let method = try XCTUnwrap(step.method(at: index, of: scenario.steps.count))
            _ = TestInterruption.interruption(of: method.closure)
            Cucumber.shared.setupAfterHooksFor(step)
        }
    }

    /// Runs the scenario as one test, on this test, which an interruption would end before it checks anything.
    private func runATestPerScenario() throws {
        let scenario = try XCTUnwrap(Cucumber.shared.features.first?.scenarios.first)
        _ = TestInterruption.interruption { _ = CucumberTest.run(scenario, on: self) }
    }

    func testATestPerStepRunsEveryStepAfterAnExpectedStallInAHook() throws {
        stallOnceThenLaunchAgain()
        try runATestPerStep()
        XCTAssertEqual(events, ["launch again"] + everyStep)
    }

    func testATestPerScenarioRunsEveryStepAfterAnExpectedStallInAHook() throws {
        stallOnceThenLaunchAgain()
        try runATestPerScenario()
        XCTAssertEqual(events, ["launch again"] + everyStep)
    }

    /// An async hook runs in a task, which XCTest doesn't end at a failure: the hook finishes, and the steps run.
    func testAnAsyncHookThatRecordsAnExpectedStallLeavesNoStepOut() throws {
        BeforeScenario { [self] _ async in
            await Task.yield()
            try? expectStall { try stall() }
            events.append("hook finished")
        }
        BeforeScenario { [self] _ in events.append("launch again") }
        try runATestPerStep()
        XCTAssertEqual(events, ["hook finished", "launch again"] + everyStep)
    }

    /// An expected failure in a step ends that step, which passes as XCTest passes the test, and the steps after it run.
    func testAnExpectedStallInAStepEndsOnlyThatStep() throws {
        addAnItem = { test in
            test.events.append("I add an item")
            try? test.expectStall { try test.stall() }
            test.events.append("not reached")
        }
        let steps = try XCTUnwrap(Cucumber.shared.features.first?.scenarios.first?.steps)
        for perStep in [true, false] {
            resetTheRun(of: steps)
            if perStep { try runATestPerStep() } else { try runATestPerScenario() }
            let layout = perStep ? "a test per step" : "a test per scenario"
            XCTAssertEqual(events, everyStep, "With \(layout)")
            XCTAssertEqual(steps.map(\.result), [.passed, .passed, .passed], "With \(layout)")
        }
    }

    /// An ordinary expected failure ends a test too when `continueAfterFailure` is off, which many UI suites set.
    func testAnExpectedFailureWithContinueAfterFailureOffEndsOnlyTheHook() throws {
        BeforeScenario { [self] _ in
            let options = XCTExpectedFailure.Options()
            options.isStrict = false
            XCTExpectFailure("The cart can fail to empty", options: options) { XCTFail("The cart did not empty") }
            events.append("not reached")
        }
        BeforeScenario { [self] _ in events.append("launch again") }
        let steps = try XCTUnwrap(Cucumber.shared.features.first?.scenarios.first?.steps)
        for perStep in [true, false] {
            resetTheRun(of: steps)
            Cucumber.overrideContinueTestingAfterFailure = false
            continueAfterFailure = false
            addTeardownBlock { [self] in
                continueAfterFailure = true
                Cucumber.overrideContinueTestingAfterFailure = nil
            }
            if perStep { try runATestPerStep() } else { try runATestPerScenario() }
            let layout = perStep ? "a test per step" : "a test per scenario"
            XCTAssertEqual(events, ["launch again"] + everyStep, "With \(layout)")
            XCTAssertEqual(steps.map(\.result), [.passed, .passed, .passed], "With \(layout)")
        }
        continueAfterFailure = true
    }

    /// With no test to count a failure in, an interruption can't be told from one that fails the test, so it ends the test.
    func testAnInterruptionWithNoTestCaseEndsTheTest() throws {
        var reachedAfter = false
        let stallWithNoTestCase = { [self] in
            TestInterruption.continuingAfterExpectedFailure(in: nil) { try? expectStall { try stall() } }
            reachedAfter = true
        }
        let exception = TestInterruption.interruption(of: stallWithNoTestCase)
        XCTAssertNotNil(exception)
        XCTAssertFalse(reachedAfter)
    }

    /// A stall that fails the test ends the test, as XCTest raised: the hooks and steps after it don't run.
    func testAStallThatFailsTheTestEndsIt() throws {
        let original = Cucumber.failureCounter.snapshot
        Cucumber.failureCounter.withLock { $0 = { [weak self] _ in self?.stalls ?? 0 } }
        addTeardownBlock { Cucumber.failureCounter.withLock { $0 = original } }
        BeforeScenario { [self] _ in try? expectStall { try stall() } }
        let scenario = try XCTUnwrap(Cucumber.shared.features.first?.scenarios.first)
        let step = try XCTUnwrap(scenario.steps.first?.method(at: 0, of: 3))

        XCTAssertNotNil(TestInterruption.interruption(of: step.closure), "The test ends where it failed")
        XCTAssertEqual(events, [])
    }

    /// An exception that isn't XCTest ending a test goes on to XCTest, which fails the test for it.
    func testAnotherExceptionIsNotCaught() {
        // Strict, and for this exception only: were it swallowed, nothing would match, and the test would fail.
        let options = XCTExpectedFailure.Options()
        options.issueMatcher = { $0.compactDescription.contains("Not an interruption") }
        XCTExpectFailure("An exception ends the test", options: options)
        _ = TestInterruption.interruption { NSException(name: .genericException, reason: "Not an interruption", userInfo: nil).raise() }
        XCTFail("Not reached: the exception ended the test")
    }
}
