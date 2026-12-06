import CucumberSwift
import Foundation
import Testing
import XCTest

extension Cucumber: @retroactive StepImplementation {
    public var bundle: Bundle { Bundle.module }

    public func setupSteps() {
        // No scenario is running in a feature hook, so `Scenario.state(_:)` fails this feature's first step.
        BeforeFeature { feature in
            guard feature.title == "Scenario state in a feature hook" else { return }
            _ = Scenario.state(Basket.init)
        }
        Given("a defined step") { _, _ in }
        And("a data table with a row that is too long") { _, _ in }
        When("an XCTest assertion fails") { _, _ in XCTAssertEqual(1, 2, "XCTAssert failed on purpose") }
        When("an expectation fails") { _, _ in #expect(1 == 2, "expect failed on purpose") }
        When("a requirement fails") { _, _ in try #require(1 == 2, "require failed on purpose") }
        When("an issue is recorded") { _, _ in Issue.record("issue recorded on purpose") }
        Then("the step after a failed assertion never runs") { _, _ in XCTFail("The step after a failed assertion ran") }
        // A regular expression that doesn't compile, in a variable so that it takes the deprecated function
        // for a regular expression in a String, and another that is a Cucumber expression only by its
        // anchors. Each runner must fail at its line, here.
        let unclosedGroup = "an (unclosed group"
        Given(unclosedGroup) { _, _ in }
        When("^an (unclosed anchored group$") { _, _ in }
    }
}

/// A value a scenario keeps with `Scenario.state(_:)`.
final class Basket {
    var cukes = 0
}
