import CucumberSwiftGherkin
@testable import CucumberSwiftTestingGenerator
import XCTest

/// Each feature's Coverage scores suite, which records the feature's coverage issues, as the XCTest runner's does (#510).
final class ScoreTestSourceTests: XCTestCase {
    // The score tests come last in the feature's suite, so that they run after its scenarios, and a scenario named
    // like their suite keeps its name (#510).
    func testEachFeatureEndsWithItsScoreTestsNamedApartFromItsScenarios() throws {
        let text = """
        Feature: Scores
          Scenario: Coverage scores
            Given an apple
        """
        let source = SwiftTestingSource.generate([.init(path: "/Features/Test.feature", file: FeatureFile(parsing: text, uri: "/Features/Test.feature"))])
        let scenario = try XCTUnwrap(source.range(of: "func CoverageScores("))
        let scores = try XCTUnwrap(source.range(of: "@Suite(\"Coverage scores\", .serialized)\n        struct CoverageScores_2 {"))
        XCTAssertLessThan(scenario.lowerBound, scores.lowerBound)
        XCTAssertEqual(SwiftTestingSource.scoreTestNames.map { source.components(separatedBy: "@Test(\"\($0)\"").count - 1 }, [1, 1, 1])
    }
}
