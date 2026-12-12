import CucumberSwift
import XCTest

// The test process drives the app through XCUIApplication. The app is a process of its own, built with code coverage, and
// the test bundle is not. The step definitions don't set `Cucumber.coverage`: CucumberSwift finds the app next to the
// macOS UI test runner, as the `auto` setting does.
nonisolated(unsafe) private var app = XCUIApplication()

extension Cucumber: @retroactive StepImplementation {
    public var bundle: Bundle {
        class ThisBundle {}
        return Bundle(for: ThisBundle.self)
    }

    public func setupSteps() {
        Given("the greeter app is running") { _, _ in
            app = XCUIApplication()
            // The app writes its counters where CucumberSwift reads them.
            app.launchEnvironment.merge(Cucumber.coverageEnvironment(forProcess: "Greeter")) { _, new in new }
            app.launch()
            XCTAssertEqual((app.staticTexts["reply"].value as? String), "Ready")
        }
        When("I tap {string}") { match, _ in
            app.buttons[try match.first(\.string)].click()
        }
        Then("the reply is {string}") { match, _ in
            XCTAssertEqual((app.staticTexts["reply"].value as? String), try match.first(\.string))
        }
        AfterScenario { _ in
            app.terminate()
        }
    }
}
