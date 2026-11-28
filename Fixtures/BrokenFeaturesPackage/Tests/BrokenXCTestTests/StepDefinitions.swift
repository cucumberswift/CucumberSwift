import CucumberSwift
import Foundation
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
        Then("the step after a failed assertion never runs") { _, _ in XCTFail("The step after a failed assertion ran") }
    }
}

/// A value a scenario keeps with `Scenario.state(_:)`.
final class Basket {
    var cukes = 0
}
