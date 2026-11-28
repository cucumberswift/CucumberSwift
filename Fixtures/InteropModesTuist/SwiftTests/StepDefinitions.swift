//
//  StepDefinitions.swift
//  InteropSwiftTests
//
//  Step definitions run with Swift Testing, through CucumberSwiftTesting. The first fails an XCTest assertion,
//  which XCTest reports to Swift Testing as the interop mode says: a failure, a warning, or nothing.
//

import CucumberSwiftTesting
import Foundation
import Testing
import XCTest

extension Cucumber: @retroactive StepImplementation {
    public func setupSteps() {
        Given("a defined step") { _, _ in
            // Nothing to set up. LintCheck.feature needs a defined step before its misspelt line.
        }
        When("an XCTest assertion fails") { _, _ in XCTAssertEqual(1, 2, "XCTAssert failed on purpose") }
        Then("the step after the XCTest assertion prints the interop mode") { _, _ in
            let mode = ProcessInfo.processInfo.environment["SWIFT_TESTING_XCTEST_INTEROP_MODE"] ?? "unset"
            print("The step after the XCTest assertion ran with SWIFT_TESTING_XCTEST_INTEROP_MODE=\(mode)")
        }
    }
}
