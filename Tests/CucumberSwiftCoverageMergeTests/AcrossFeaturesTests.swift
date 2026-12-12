//
//  AcrossFeaturesTests.swift
//  CucumberSwiftCoverageMergeTests
//
//  cucumberswift-cli coverage merge --across-features (#631).
//

import Foundation
import XCTest
@testable import CucumberSwiftCoverageMerge

final class AcrossFeaturesTests: XCTestCase {
    private struct Spec {
        let feature: String
        let line: Int
        let name: String
        let regions: [Int]
        var background = [Int]()
        var tags = [String]()
        var duration = 1.0
        var group: String?
        var rule: String?
        /// The feature's line, and the file it shares with other features written in the Swift DSL.
        var featureLine = 1
        var file: String?
    }

    private var folder = FileManager.default.temporaryDirectory

    override func setUpWithError() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AcrossFeaturesTests-\(UUID().uuidString)")
        self.folder = folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
    }

    /// Writes one run with `specs`, which measure one function of 8 regions.
    private func writeRun(_ specs: Spec...) throws {
        let records = specs.map { spec in
            CoverageManifest.ScenarioRecord(feature: spec.file ?? "file:///b.xctest/Features/\(spec.feature).feature",
                                            featureName: spec.feature,
                                            line: spec.line,
                                            name: spec.name,
                                            tags: spec.tags,
                                            profiles: [],
                                            duration: spec.duration,
                                            featureLine: spec.featureLine,
                                            issueFile: URL(fileURLWithPath: "/src/\(spec.feature).feature").absoluteString,
                                            coverage: .init(regions: spec.regions,
                                                            backgroundRegions: spec.background,
                                                            steps: [],
                                                            group: spec.group ?? "line \(spec.line)",
                                                            rule: spec.rule,
                                                            ruleLine: spec.rule == nil ? nil : 1))
        }
        let function = CoverageManifest.MeasuredFunction(binary: "MyTests",
                                                         name: "$sf",
                                                         readableName: "f()",
                                                         file: "/src/f.swift",
                                                         line: 1,
                                                         regions: 8,
                                                         spans: nil)
        let manifest = CoverageManifest(run: "a",
                                        startDate: Date(),
                                        binaries: [],
                                        scenarios: records,
                                        measured: [function],
                                        settings: .init(CoverageSettings()))
        let run = folder.appendingPathComponent("run-a")
        try FileManager.default.createDirectory(at: run, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(manifest).write(to: run.appendingPathComponent("manifest.json"))
    }

    private func output(acrossFeatures: Bool) throws -> [String] {
        var lines = [String]()
        _ = try MergedCoverage(folders: [folder]).report(acrossFeatures: acrossFeatures) { lines.append($0) }
        return lines
    }

    func testAScenarioThatAScenarioInAnotherFeatureCoversGetsTheWarningAndOneWithCodeOfItsOwnGetsNone() throws {
        try writeRun(
            Spec(feature: "A", line: 3, name: "add", regions: [0, 1], duration: 2),
            Spec(feature: "B", line: 3, name: "add again", regions: [0, 1], duration: 0.5),
            Spec(feature: "B", line: 7, name: "own code", regions: [4], duration: 1)
        )
        let lines = try output(acrossFeatures: true)
        let warnings = lines.filter { $0.contains(": warning:") && $0.contains("other features") }
        let expected = "/src/B.feature:3: warning: Scenario \"add again\" runs only code that scenarios of other features run, "
            + "such as \"add\" (/src/A.feature:3)"
        XCTAssertEqual(warnings, [expected])
        XCTAssertEqual(lines.last, "Across features: 1 redundant scenario, about 0.50 s of 3.5 s")
    }

    func testTheBackgroundCodeOfTwoFeaturesIsLeftOutOfTheComparison() throws {
        try writeRun(
            Spec(feature: "A", line: 3, name: "one", regions: [7, 0], background: [7]),
            Spec(feature: "B", line: 3, name: "two", regions: [7, 1], background: [7])
        )
        let lines = try output(acrossFeatures: true)
        XCTAssertFalse(lines.contains { $0.contains("other features") && $0.contains("warning") })
        XCTAssertEqual(lines.last, "Across features: 0 redundant scenarios, about 0.00 s of 2.0 s")
    }

    func testABackgroundThatTheOtherFeatureLacksDoesNotKeepAScenarioFromBeingCovered() throws {
        try writeRun(
            Spec(feature: "A", line: 3, name: "add", regions: [0]),
            Spec(feature: "B", line: 3, name: "add with background", regions: [0, 7], background: [7])
        )
        let lines = try output(acrossFeatures: true)
        XCTAssertTrue(lines.contains { $0.contains("/src/B.feature:3: warning: Scenario \"add with background\"") })
        XCTAssertEqual(lines.last, "Across features: 1 redundant scenario, about 1.0 s of 2.0 s")
    }

    func testAScenarioOutlineWhoseExamplesAnotherFeatureCoversGetsOneWarning() throws {
        try writeRun(
            Spec(feature: "A", line: 3, name: "add", regions: [0, 1]),
            Spec(feature: "B", line: 5, name: "outline", regions: [0], group: "outline"),
            Spec(feature: "B", line: 6, name: "outline", regions: [1], group: "outline")
        )
        let lines = try output(acrossFeatures: true)
        XCTAssertEqual(lines.filter { $0.contains("other features") }.count, 1)
        XCTAssertEqual(lines.last, "Across features: 1 redundant scenario, about 2.0 s of 3.0 s")
    }

    func testAScenarioOutlineWithATaggedExampleIsJudgedByItsOtherExamples() throws {
        try writeRun(
            Spec(feature: "A", line: 3, name: "add", regions: [0, 3]),
            Spec(feature: "B", line: 5, name: "outline", regions: [0], group: "outline"),
            Spec(feature: "B", line: 6, name: "outline", regions: [1], tags: ["redundant"], group: "outline")
        )
        let lines = try output(acrossFeatures: true)
        XCTAssertEqual(lines.last, "Across features: 1 redundant scenario, about 1.0 s of 3.0 s")
    }

    func testAScenarioThatScenariosOfOneOtherFeatureCoverTogetherGetsTheWarning() throws {
        try writeRun(
            Spec(feature: "A", line: 3, name: "both", regions: [0, 1]),
            Spec(feature: "B", line: 3, name: "left", regions: [0, 2]),
            Spec(feature: "B", line: 7, name: "right", regions: [1, 2])
        )
        let lines = try output(acrossFeatures: true)
        XCTAssertEqual(lines.filter { $0.contains("other features") }.count, 1)
        XCTAssertTrue(lines.contains { $0.hasPrefix("/src/A.feature:3: warning:") && $0.contains("other features") })
    }

    func testAScenarioOutlineWithAnExampleThatNoOtherFeatureCoversGetsNoWarning() throws {
        try writeRun(
            Spec(feature: "A", line: 3, name: "add", regions: [0, 3]),
            Spec(feature: "B", line: 5, name: "outline", regions: [0], group: "outline"),
            Spec(feature: "B", line: 6, name: "outline", regions: [1], group: "outline"),
            Spec(feature: "B", line: 9, name: "other", regions: [1, 2])
        )
        let lines = try output(acrossFeatures: true)
        XCTAssertEqual(lines.last, "Across features: 0 redundant scenarios, about 0.00 s of 4.0 s")
    }

    func testTwoScenariosOfOneRuleAreComparedWithinTheRuleAndOfTwoRulesAreNot() throws {
        try writeRun(
            Spec(feature: "A", line: 3, name: "first", regions: [0]),
            Spec(feature: "B", line: 3, name: "one", regions: [0], rule: "R"),
            Spec(feature: "B", line: 7, name: "same", regions: [0], rule: "R")
        )
        XCTAssertEqual(try output(acrossFeatures: true).filter { $0.contains("other features") }.count, 1)
        try FileManager.default.removeItem(at: folder.appendingPathComponent("run-a"))
        try writeRun(
            Spec(feature: "A", line: 3, name: "first", regions: [0]),
            Spec(feature: "B", line: 3, name: "one", regions: [0], rule: "R"),
            Spec(feature: "B", line: 7, name: "same", regions: [0], rule: "S")
        )
        XCTAssertEqual(try output(acrossFeatures: true).filter { $0.contains("other features") }.count, 2)
    }

    func testAScenarioTaggedRedundantIsNeitherWarnedAboutNorComparedWith() throws {
        try writeRun(
            Spec(feature: "A", line: 3, name: "tagged", regions: [0], tags: ["redundant"]),
            Spec(feature: "B", line: 3, name: "plain", regions: [0])
        )
        let lines = try output(acrossFeatures: true)
        XCTAssertEqual(lines.last, "Across features: 0 redundant scenarios, about 0.00 s of 2.0 s")
    }

    // #599: features written in the Swift DSL share a file, so only the feature's line tells them apart.
    func testAScenarioThatAScenarioInAnotherFeatureOfTheSameFileCoversGetsTheWarning() throws {
        let file = folder.appendingPathComponent("Shop.swift").absoluteString
        try writeRun(
            Spec(feature: "Shop", line: 3, name: "add", regions: [0, 1], featureLine: 1, file: file),
            Spec(feature: "Shop", line: 3, name: "add again", regions: [0, 1], featureLine: 20, file: file)
        )
        let warnings = try output(acrossFeatures: true).filter { $0.contains("other features") && $0.contains(": warning:") }
        XCTAssertEqual(warnings.count, 1)
        let warning = try XCTUnwrap(warnings.first)
        XCTAssertTrue(warning.contains("Scenario \"add again\""), warning)
    }

    func testAScenarioThatIsRedundantWithinItsOwnFeatureIsLeftToThatFeature() throws {
        try writeRun(
            Spec(feature: "A", line: 3, name: "first", regions: [0]),
            Spec(feature: "B", line: 3, name: "one", regions: [0]),
            Spec(feature: "B", line: 7, name: "same", regions: [0])
        )
        let lines = try output(acrossFeatures: true)
        XCTAssertEqual(lines.filter { $0.contains("other features") }.count, 1)
        XCTAssertEqual(lines.last, "Across features: 1 redundant scenario, about 1.0 s of 3.0 s")
    }

    func testWithTheOptionOffTheOutputIsUnchanged() throws {
        try writeRun(
            Spec(feature: "A", line: 3, name: "add", regions: [0, 1]),
            Spec(feature: "B", line: 3, name: "add again", regions: [0, 1])
        )
        let off = try output(acrossFeatures: false)
        let on = try output(acrossFeatures: true)
        XCTAssertEqual(Array(on.prefix(off.count)), off)
        XCTAssertFalse(off.contains { $0.contains("other features") || $0.hasPrefix("Across features") })
        XCTAssertGreaterThan(on.count, off.count)
    }

    func testTheOptionNeverMakesTheMergeFail() throws {
        try writeRun(
            Spec(feature: "A", line: 3, name: "add", regions: [0]),
            Spec(feature: "B", line: 3, name: "add again", regions: [0])
        )
        XCTAssertEqual(CoverageCommand.run(arguments: ["merge", "--across-features", folder.path]), 0)
        XCTAssertEqual(CoverageCommand.run(arguments: ["merge", "--nope", folder.path]), 2)
    }
}
