@testable import CucumberSwiftTesting
import Foundation
import Testing

#if compiler(>=6.3)
extension CucumberTests {
    /// A warning in a step, such as the one XCTest's limited interop mode records for a failed `XCTAssert`,
    /// doesn't fail the step: it passes, the later steps run, and the warning stays on the test (#562).
    @Test(.reportedInFeatureFiles)
    func aWarningInAStepIsAPassedStepInTheReportAndTheLaterStepsRun() async throws {
        let url = reportURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        Cucumber.reportPath = url.path
        Cucumber.shared.reporters = [try #require(CucumberJSONReporter())]
        var ran = [String]()
        Given("a basket") { _, _ in }
        When("I pay by card") { _, _ in Issue.record("the card expires soon", severity: .warning) }
        Then("the order is paid") { _, _ in ran.append("then") }

        await Cucumber.shared.run(parityScenarios()[0])

        let elements = try #require(try readReport(url).first?["elements"] as? [[String: Any]])
        let steps = try #require(elements.first?["steps"] as? [[String: Any]])
        let results = steps.compactMap { $0["result"] as? [String: Any] }
        #expect(results.map { $0["status"] as? String } == ["passed", "passed", "passed"])
        #expect(ran == ["then"])
    }
}
#endif
