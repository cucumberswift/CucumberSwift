import CucumberSwift
import XCTest

// The test process drives the app through XCUIApplication. The app is a process of its own, built with code coverage, and
// the test bundle is not. The step definitions don't set `Cucumber.coverage`: CucumberSwift finds the app next to the
// macOS UI test runner, as the `auto` setting does.
nonisolated(unsafe) private var app = XCUIApplication()
nonisolated(unsafe) private var launchEnvironment = [String: String]()

extension Cucumber: @retroactive StepImplementation {
    public var bundle: Bundle {
        class ThisBundle {}
        return Bundle(for: ThisBundle.self)
    }

    public func setupSteps() {
        Given("the greeter app is running") { _, _ in
            app = XCUIApplication()
            // The app writes its counters where CucumberSwift reads them.
            launchEnvironment = Cucumber.coverageEnvironment(forProcess: "Greeter")
            print("Greeter's coverage environment: \(launchEnvironment)")
            app.launchEnvironment.merge(launchEnvironment) { _, new in new }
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
            // Shows in the log which raw profiles the app wrote.
            if let file = launchEnvironment["LLVM_PROFILE_FILE"] {
                let folder = URL(fileURLWithPath: file).deletingLastPathComponent().path
                let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
                let sizes = names.map { "\($0) \((try? FileManager.default.attributesOfItem(atPath: folder + "/" + $0)[.size] as? Int) ?? -1) bytes" }
                print("Files in \(folder): \(sizes)")
            }
        }
    }
}
