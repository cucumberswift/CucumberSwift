//
//  ExpectedFailureScopeTests.swift
//  CucumberSwiftTests
//
//  A test that XCTest ended at an expected failure goes on in CucumberSwift (#651). These tests check what the
//  expected failure covers once the scenario goes on after it: a real failure after the stall must not be
//  swallowed by the expectation the stall was recorded in. Each failure is recorded in a scope of its own, and
//  an observer reads which expectation took each one, by the reason it was given, so no test fails for
//  the failures it provokes.
//

import Foundation
import XCTest
@testable import CucumberSwift

/// Which expectation, by its reason, took each failure that XCTest saw as expected, and the ones it saw as failures.
private final class FailureObserver: NSObject, XCTestObservation {
    private(set) var expected = [(failure: String, reason: String)]()
    private(set) var unexpected = [String]()

    func testCase(_ testCase: XCTestCase, didRecord expectedFailure: XCTExpectedFailure) {
        expected.append((expectedFailure.issue.compactDescription, expectedFailure.failureReason ?? ""))
    }

    func testCase(_ testCase: XCTestCase, didRecord issue: XCTIssue) {
        unexpected.append(issue.compactDescription)
    }
}

final class ExpectedFailureScopeTests: XCTestCase {
    private static let layouts = [(name: "a test per step", perStep: true), (name: "a test per scenario", perStep: false)]
    private static let stallReason = "The first launch can stall"
    private static let realReason = "A real failure comes later"
    private static let wholeTestReason = "The whole test expects a failure"
    private let observer = FailureObserver()

    override func setUpWithError() throws {
        XCTestObservationCenter.shared.addTestObserver(observer)
        addTeardownBlock { [observer] in XCTestObservationCenter.shared.removeTestObserver(observer) }
        withoutCoverageReporter {
            Cucumber.shared.reset()
            Cucumber.shared.failedScenarios.removeAll()
            Cucumber.overrideContinueTestingAfterFailure = nil
        }
    }

    /// Parses the scenario and defines its steps, each doing what `steps` says, and runs it as a test per step
    /// or a test per scenario on this test.
    private func run(perStep: Bool, steps: [String: () -> Void] = [:], hooks: () -> Void) throws {
        Cucumber.shared.reset()
        Cucumber.shared.failedScenarios.removeAll()
        Cucumber.shared.parseIntoFeatures("""
        Feature: Checkout
           Scenario: Pay with a gift card
             Given a fresh cart
             When I add an item
             Then the cart holds it
        """)
        Given("a fresh cart") { _, _ in steps["a fresh cart"]?() }
        When("I add an item") { _, _ in steps["I add an item"]?() }
        Then("the cart holds it") { _, _ in steps["the cart holds it"]?() }
        hooks()
        let scenario = try XCTUnwrap(Cucumber.shared.features.first?.scenarios.first)
        // The expectation for a failure that comes later. It starts before the scenario does, so the expectation
        // of a stall is inside it: of the two, the stall's is the one a failure reaches first, if it still stands.
        let options = XCTExpectedFailure.Options()
        options.isStrict = false
        options.issueMatcher = { $0.compactDescription.contains("A real failure") }
        XCTExpectFailure(Self.realReason, options: options) { runScenario(scenario, perStep: perStep) }
    }

    private func runScenario(_ scenario: Scenario, perStep: Bool) {
        if perStep {
            for (index, step) in scenario.steps.enumerated() {
                step.testCase = self
                step.method(at: index, of: scenario.steps.count)?.closure()
                Cucumber.shared.setupAfterHooksFor(step)
            }
        } else {
            _ = CucumberTest.run(scenario, on: self)
        }
    }

    /// Records an issue that ends the test, as XCUITest does when an app fails to launch.
    private func stall() {
        let issue = XCTIssue(type: .system, compactDescription: "The launch stalled") as NSObject
        issue.setValue(true, forKey: "shouldInterruptTest")
        perform(NSSelectorFromString("recordIssue:"), with: issue)
    }

    /// The first launch stalls in a hook, in the closure form of `XCTExpectFailure`, with no matcher.
    private func stallInTheClosureForm() {
        BeforeScenario { [self] _ in
            XCTExpectFailure(Self.stallReason) { stall() }
        }
    }

    private func reason(of failure: String) -> String? {
        observer.expected.first { $0.failure.contains(failure) }?.reason
    }

    // After the stall, the next hook's failure is taken by an expectation of its own, not by the stall's.
    func testAFailureInTheNextHookIsNotTakenByTheStallsExpectation() throws {
        for layout in Self.layouts {
            try run(perStep: layout.perStep) {
                stallInTheClosureForm()
                BeforeScenario { [self] _ in XCTFail("A real failure in the next hook") }
            }
            XCTAssertEqual(reason(of: "A real failure in the next hook"), Self.realReason, "With \(layout.name)")
            XCTAssertEqual(reason(of: "The launch stalled"), Self.stallReason, "With \(layout.name)")
        }
    }

    // And so is a failure in a later step.
    func testAFailureInALaterStepIsNotTakenByTheStallsExpectation() throws {
        for layout in Self.layouts {
            try run(perStep: layout.perStep, steps: ["the cart holds it": { [self] in XCTFail("A real failure in a later step") }]) {
                stallInTheClosureForm()
            }
            XCTAssertEqual(reason(of: "A real failure in a later step"), Self.realReason, "With \(layout.name)")
        }
    }

    // The form without a closure expects a failure in the whole test, by design, so what XCTest does is recorded here:
    // it takes the failures that come after the stall.
    func testTheFormWithoutAClosureTakesWhatComesAfterTheStall() throws {
        for layout in Self.layouts {
            try run(perStep: layout.perStep, steps: ["I add an item": { XCTFail("A real failure in a later step") }]) {
                BeforeScenario { [self] _ in
                    XCTExpectFailure(Self.wholeTestReason)
                    stall()
                }
            }
            XCTAssertEqual(reason(of: "The launch stalled"), Self.wholeTestReason, "With \(layout.name)")
            XCTAssertEqual(reason(of: "A real failure in a later step"), Self.wholeTestReason, "With \(layout.name)")
            XCTAssertTrue(observer.unexpected.isEmpty, "With \(layout.name): \(observer.unexpected)")
        }
    }
}
