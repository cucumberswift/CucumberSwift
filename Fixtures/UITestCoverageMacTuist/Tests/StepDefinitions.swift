import CucumberSwift
import XCTest

// The test process drives the app through XCUIApplication. The app is a process of its own, built with code coverage, and
// the test bundle is not. The step definitions don't set `Cucumber.coverage`: CucumberSwift finds the app next to the
// macOS UI test runner, as the `auto` setting does.
nonisolated(unsafe) private var app = XCUIApplication()

/// What the app shows as its reply, once it shows `expected` or after 5 seconds.
private func reply(waitingFor expected: String? = nil) -> String {
    let deadline = Date().addingTimeInterval(5)
    func current() -> String { (app.staticTexts["reply"].value as? String) ?? "" }
    while let expected, current() != expected, Date() < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
    }
    return current()
}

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
            XCTAssertEqual(reply(waitingFor: "Ready"), "Ready")
        }
        Given("the lint check runs") { _, _ in }
        When("I tap {string}") { match, _ in
            app.buttons[try match.first(\.string)].click()
        }
        Then("the reply is {string}") { match, _ in
            let expected = try match.first(\.string)
            XCTAssertEqual(reply(waitingFor: expected), expected)
        }
        AfterScenario { _ in
            app.terminate()
        }
    }
}
