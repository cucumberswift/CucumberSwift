//
//  CoverageMergeCheckoutFolderTests.swift
//  CucumberSwiftTests
//
//  Runs of one build from different checkout folders merge as one run, whatever the folder of the files they
//  name (#599).
//

import Foundation
import XCTest
@testable import CucumberSwift

final class CoverageMergeCheckoutFolderTests: CoverageMergeTestCase {
    /// A checkout of a project at `checkout` in ``folder``, with `marker` in its root folder, and the path of its
    /// Swift file of a feature written in the Swift DSL.
    func checkout(_ checkout: String, marker: String = "Package.swift") throws -> String {
        let root = folder.appendingPathComponent(checkout)
        let tests = root.appendingPathComponent("Tests/ShopTests")
        try FileManager.default.createDirectory(at: tests, withIntermediateDirectories: true)
        if marker.hasSuffix("proj") || marker.hasSuffix("space") {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(marker), withIntermediateDirectories: true)
        } else {
            try Data().write(to: root.appendingPathComponent(marker))
        }
        let file = tests.appendingPathComponent("BasketFeature.swift")
        try Data().write(to: file)
        return file.path
    }

    // #599
    func testAFeatureInASwiftFileIsKeyedByItsPathFromItsProjectsRootFolder() throws {
        for marker in ["Package.swift", ".git", "Shop.xcodeproj", "Shop.xcworkspace"] {
            let file = try checkout("\(marker)-checkout", marker: marker)
            XCTAssertEqual(CoverageMerge.recordedFeatureKey(file), "Tests/ShopTests/BasketFeature.swift", marker)
            let url = URL(fileURLWithPath: file).absoluteString
            XCTAssertEqual(CoverageMerge.recordedFeatureKey(url), "Tests/ShopTests/BasketFeature.swift", marker)
        }
        // A feature file in a test bundle keeps its key, and so does a file whose path isn't absolute, such as the one
        // that `#file` gives in the Swift 6 language mode, which every checkout gives alike.
        XCTAssertEqual(CoverageMerge.recordedFeatureKey(feature), "MyTests.xctest/Features/Arithmetic.feature")
        XCTAssertEqual(CoverageMerge.recordedFeatureKey("ShopTests/BasketFeature.swift"), "ShopTests/BasketFeature.swift")
    }

    // #599: LLVM names a function that only its file can call after the file's whole path.
    func testAPrivateFunctionInAnotherCheckoutFolderIsTheSameFunction() throws {
        let mangled = "$s4Shop6BasketC4name33_DA61LL2ofSSSi_tFZ"
        XCTAssertEqual(CoverageMerge.stableName("/Users/me/Shop/Sources/Basket.swift:\(mangled)"), "Basket.swift:\(mangled)")
        XCTAssertEqual(CoverageMerge.stableName("$s4Shop6BasketC3addyySiF"), "$s4Shop6BasketC3addyySiF")
        func function(_ checkout: String) -> CoverageManifest.MeasuredFunction {
            .init(binary: "ShopTests",
                  name: "/\(checkout)/Sources/Basket.swift:\(mangled)",
                  readableName: "Basket.name",
                  file: "/\(checkout)/Sources/Basket.swift",
                  line: 3,
                  regions: 2,
                  spans: nil)
        }
        let renumbering = try CoverageMerge.renumber([[function("a")], [function("b/c")]])
        XCTAssertEqual(renumbering.functions.count, 1)
        XCTAssertEqual(renumbering.maps, [[0, 1], [0, 1]])
    }

    // #599
    func testAFeatureInASwiftFileInNoProjectKeepsItsWholePath() {
        let file = folder.appendingPathComponent("loose/BasketFeature.swift").path
        XCTAssertEqual(CoverageMerge.recordedFeatureKey(file), file)
    }

    // #599
    func testAFeatureInASwiftFileFromTwoCheckoutFoldersIsTheSameFeature() throws {
        let first = try checkout("first")
        let second = try checkout("second")
        let merged = try CoverageMerge(runs: [
            run(manifest(Array(scenarios[..<2]), order: functions, uri: first, featureKey: CoverageMerge.recordedFeatureKey(first))),
            run(manifest(Array(scenarios[2...]), order: functions, uri: second, featureKey: CoverageMerge.recordedFeatureKey(second)))
        ])
        XCTAssertEqual(merged.features.map(\.part), serialParts(scenarios))
        XCTAssertEqual(Set(merged.scenarios.map(\.feature)), ["Tests/ShopTests/BasketFeature.swift"])
    }

    // #599: a run from before the key was recorded names the Swift file by its whole path.
    func testARunRecordedBeforeTheFeatureKeyMergesWithANewerRunFromAnotherCheckoutFolder() throws {
        let first = try checkout("first")
        let second = try checkout("second")
        let merged = try CoverageMerge(runs: [
            run(manifest(Array(scenarios[..<2]), order: functions, uri: first)),
            run(manifest(Array(scenarios[2...]), order: functions, uri: second, featureKey: CoverageMerge.recordedFeatureKey(second)))
        ])
        XCTAssertEqual(merged.features.map(\.part), serialParts(scenarios))
    }

    // #599
    func testRunsRecordedBeforeTheFeatureKeyStillMerge() throws {
        let file = try checkout("first")
        let merged = try CoverageMerge(runs: [
            run(manifest(Array(scenarios[..<2]), order: functions, uri: file)),
            run(manifest(Array(scenarios[2...]), order: functions, uri: file))
        ])
        XCTAssertEqual(merged.features.map(\.part), serialParts(scenarios))
    }

    // #599
    func testTwoFeaturesInOneSwiftFileStayApart() throws {
        let file = try checkout("first")
        let key = CoverageMerge.recordedFeatureKey(file)
        let merged = try CoverageMerge(runs: [
            run(manifest(scenarios, order: functions, uri: file, featureKey: key, featureLine: 1)),
            run(manifest(scenarios, order: functions, uri: file, featureKey: key, featureLine: 40))
        ])
        XCTAssertEqual(merged.scenarioCount, 10)
        XCTAssertEqual(merged.repeatedCount, 0)
        XCTAssertEqual(merged.features.map(\.featureLine), [1, 1, 40, 40])
        XCTAssertEqual(merged.features.map(\.part), serialParts(scenarios) + serialParts(scenarios))
    }

    // #599: runs from before the key was recorded can't tell the checkout folders apart, so the merge says to run again.
    func testRunsRecordedBeforeTheFeatureKeyFromTwoCheckoutFoldersSayToRunAgain() throws {
        let first = try checkout("first")
        let second = try checkout("second")
        let merged = try CoverageMerge(runs: [
            run(manifest(Array(scenarios[..<2]), order: functions, uri: first)),
            run(manifest(Array(scenarios[2...]), order: functions, uri: second))
        ])
        XCTAssertEqual(merged.splitSwiftFiles, ["BasketFeature.swift"])
        var lines = [String]()
        _ = merged.report { lines.append($0) }
        XCTAssertEqual(lines.filter { $0.hasPrefix("warning: BasketFeature.swift") }.count, 1)
    }

    func testRunsRecordedBeforeTheFeatureKeyFromOneCheckoutFolderSayNothing() throws {
        let file = try checkout("first")
        let merged = try CoverageMerge(runs: [
            run(manifest(Array(scenarios[..<2]), order: functions, uri: file)),
            run(manifest(Array(scenarios[2...]), order: functions, uri: file))
        ])
        XCTAssertEqual(merged.splitSwiftFiles, [])
    }

    // #599: the same compiled feature with its source checkout there, and not there, has two stored keys.
    func testAWholePathStoredAsTheKeyMergesWithTheKeyFromTheProjectsRootFolder() throws {
        let file = try checkout("first")
        let merged = try CoverageMerge(runs: [
            run(manifest(Array(scenarios[..<2]), order: functions, uri: file, featureKey: CoverageMerge.recordedFeatureKey(file))),
            run(manifest(Array(scenarios[2...]), order: functions, uri: file, featureKey: file))
        ])
        XCTAssertEqual(merged.features.map(\.part), serialParts(scenarios))
    }

    // #599: a path alone can't tell two files of one name in one checkout from one file in two checkouts, so the
    // warning says so.
    func testRunsRecordedBeforeTheFeatureKeyOfFilesWithOneNameAtTwoPathsSayWhatTheyCanNotTell() throws {
        let pairs = [
            ("first/BasketFeature.swift", "second/BasketFeature.swift"),
            ("checkout/Tests/One/Feature.swift", "checkout/Tests/Two/Feature.swift")
        ]
        for (one, two) in pairs {
            let merged = try CoverageMerge(runs: [
                run(manifest(Array(scenarios[..<2]), order: functions, uri: folder.appendingPathComponent(one).path)),
                run(manifest(Array(scenarios[2...]), order: functions, uri: folder.appendingPathComponent(two).path))
            ])
            XCTAssertEqual(merged.splitSwiftFiles, [URL(fileURLWithPath: one).lastPathComponent], one)
            var lines = [String]()
            _ = merged.report { lines.append($0) }
            XCTAssertTrue(lines.contains { $0.contains("If those are one file in different checkout folders") }, one)
        }
    }
}
