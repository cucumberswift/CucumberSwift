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

    // The plugin can't see the features written in the Swift DSL, so their score tests take the features as arguments,
    // in a suite after the "Swift DSL features" test.
    func testFeaturesWrittenInTheSwiftDSLHaveScoreTestsForEachFeature() throws {
        let source = SwiftTestingSource.generate([], dslFeatures: true)
        let features = try XCTUnwrap(source.range(of: "@Test(\"Swift DSL features\""))
        let scores = try XCTUnwrap(source.range(of: "@Suite(\"Swift DSL coverage scores\", .serialized)"))
        XCTAssertLessThan(features.lowerBound, scores.lowerBound)
        for name in SwiftTestingSource.scoreTestNames {
            XCTAssertTrue(source.contains("@Test(\"\(name)\", .enabled("), source)
            XCTAssertTrue(source.contains("func \(name.lowercased())(_ feature: CucumberSwiftTesting.DSLFeatureScore) async {"), source)
        }
        XCTAssertEqual(source.components(separatedBy: "arguments: await CucumberSwiftTesting.Cucumber.shared.dslScoreFeatures()").count - 1, 3)
        XCTAssertFalse(SwiftTestingSource.generate([], dslFeatures: false).contains("Swift DSL coverage scores"))
    }

    // A feature titled like the Swift DSL's suite gets another name, so that the generated code compiles.
    func testAFeatureTitledLikeTheSwiftDSLScoresSuiteGetsAnotherName() {
        let text = """
        Feature: Swift DSL coverage scores
          Scenario: One
            Given an apple
        """
        let source = SwiftTestingSource.generate([.init(path: "/Features/Test.feature", file: FeatureFile(parsing: text, uri: "/Features/Test.feature"))], dslFeatures: true)
        XCTAssertEqual(source.components(separatedBy: "struct SwiftDSLCoverageScores {").count - 1, 1)
        XCTAssertTrue(source.contains("struct SwiftDSLCoverageScores_2 {"))
    }
}
