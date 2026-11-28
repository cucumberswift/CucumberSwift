//
//  RegularExpressionStepDefinitionTests.swift
//  CucumberSwiftTestingTests
//

@testable import CucumberSwiftTesting
import Testing

/// The step definitions with a regular expression in a string, whose closure takes a `[String]`.
extension CucumberTests {
    @available(*, deprecated)
    @Test func theClosureTakesTheWholeMatchAndEachCaptureGroup() async {
        Given("I have (\\d+) (\\w+)") { [self] groups, _ in ran.append(groups.joined(separator: "|")) }
        await Cucumber.shared.run(scenario([step(.given, "I have 5 cukes", line: 3)]))
        #expect(ran == ["I have 5 cukes|5|cukes"])
    }

    @available(*, deprecated)
    @Test func theExpressionMatchesAnywhereWithoutRegardToCaseUnlessItIsAnchored() async {
        Given("CUKES") { [self] groups, _ in ran.append(groups.joined(separator: "|")) }
        Then("^cukes$") { [self] _, _ in ran.append("anchored") }
        And("^cukes$") { [self] _, _ in ran.append("never") }
        await Cucumber.shared.run(scenario([step(.given, "I have 5 cukes", line: 3), step(.then, "cukes", line: 4)]))
        #expect(ran == ["cukes", "anchored"])
    }

    @available(*, deprecated)
    @Test func aGroupThatTakesNoPartInTheMatchIsLeftOut() async {
        Given("a(x)?b") { [self] groups, _ in ran.append(groups.joined(separator: "|")) }
        await Cucumber.shared.run(scenario([step(.given, "ab", line: 3)]))
        #expect(ran == ["ab"])
    }

    @available(*, deprecated)
    @Test func aPatternThatDoesNotCompileIsReportedAtItsLineAndMatchesNothing() async {
        // A string literal would bind to the Cucumber expression overload, as with CucumberSwift.
        let pattern = "(unclosed"
        // Written in `setupSteps()`, which can run while Swift Testing discovers the tests, outside any test:
        // nothing is recorded until the Gherkin test reports it.
        let line = #line + 1
        whileLoadingStepDefinitions { Given(pattern) { _, _ in } }
        await withKnownIssue {
            Cucumber.shared.reportInvalidStepDefinitions()
        } matching: { issue in
            issue.sourceLocation?.line == line
                && issue.sourceLocation?.fileID.hasSuffix("RegularExpressionStepDefinitionTests.swift") == true
                && issue.comments.contains { $0.rawValue == "Invalid regular expression '(unclosed': expected ')'" }
        }
        await withKnownIssue {
            await Cucumber.shared.run(scenario([step(.given, "(unclosed", line: 3)]))
        } matching: { issue in
            issue.sourceLocation?.line == 3
        }
    }

    @Test func anExpressionThatIsAnInvalidRegularExpressionIsReportedAtItsLineAndMatchesNothing() async {
        let line = #line + 1
        whileLoadingStepDefinitions { Given("^(unclosed$") { _, _ in } }
        await withKnownIssue {
            Cucumber.shared.reportInvalidStepDefinitions()
        } matching: { issue in
            issue.sourceLocation?.line == line
                && issue.sourceLocation?.fileID.hasSuffix("RegularExpressionStepDefinitionTests.swift") == true
                && issue.comments.contains { $0.rawValue.contains("^(unclosed$") }
        }
        // It matches nothing, and the step is undefined rather than trapping.
        await withKnownIssue {
            await Cucumber.shared.run(scenario([step(.given, "unclosed", line: 3)]))
        } matching: { issue in
            issue.sourceLocation?.line == 3
        }
    }

    @available(*, deprecated)
    @Test func aStepDefinitionWrittenInAStepFailsThatStepAtItsLine() async {
        // The Gherkin test has already reported, with nothing to report.
        Cucumber.shared.reportInvalidStepDefinitions()
        let pattern = "(unclosed"
        let stringLine = #line + 2
        Given("I write a regular expression") { _, _ in
            Given(pattern) { _, _ in }
        }
        let expressionLine = #line + 2
        Given("I write a Cucumber expression") { _, _ in
            When("^(unclosed$") { _, _ in }
        }
        await withKnownIssue {
            await Cucumber.shared.run(scenario([step(.given, "I write a regular expression", line: 3)]))
        } matching: { issue in
            issue.sourceLocation?.line == stringLine
                && issue.comments.contains { $0.rawValue == "Invalid regular expression '(unclosed': expected ')'" }
        }
        await withKnownIssue {
            await Cucumber.shared.run(scenario([step(.given, "I write a Cucumber expression", line: 3)]))
        } matching: { issue in
            issue.sourceLocation?.line == expressionLine
                && issue.comments.contains { $0.rawValue.contains("^(unclosed$") }
        }
        // Reported in the steps, so the Gherkin test doesn't report them again.
        #expect(Cucumber.shared.invalidDefinitions.isEmpty)
    }

    @Test func validStepDefinitionsReportNothing() {
        Given("^I have (\\d+) cukes$") { _, _ in }
        Given("I have {int} apples") { _, _ in }
        Cucumber.shared.reportInvalidStepDefinitions()
        #expect(Cucumber.shared.invalidDefinitions.isEmpty)
    }

    /// Runs `body` as `setupSteps()` runs.
    private func whileLoadingStepDefinitions(_ body: () -> Void) {
        Cucumber.shared.isLoadingStepDefinitions = true
        defer { Cucumber.shared.isLoadingStepDefinitions = false }
        body()
    }
}
