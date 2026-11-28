import CucumberSwiftTesting
import Testing

extension Cucumber: @retroactive StepImplementation {
    public func setupSteps() {
        // No scenario is running in a feature hook, so `Scenario.state(_:)` fails this feature's first step.
        BeforeFeature { feature in
            guard feature.title == "Scenario state in a feature hook" else { return }
            _ = Scenario.state(Basket.init)
        }
        Given("a defined step") { _, _ in }
        And("a data table with a row that is too long") { _, _ in }
        When("a requirement fails") { _, _ in try #require(1 == 2, "require failed on purpose") }
        Then("the step after a failed assertion never runs") { _, _ in Issue.record("The step after a failed assertion ran") }
    }
}

/// A value a scenario keeps with `Scenario.state(_:)`.
final class Basket {
    var cukes = 0
}
