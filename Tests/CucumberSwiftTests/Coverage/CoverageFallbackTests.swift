//
//  CoverageFallbackTests.swift
//  CucumberSwiftTests
//
//  The folder a run uses when the coverage folder can't be made (#632): its cleanup, and the notice the reporter
//  prints.
//

import Foundation
import XCTest
@testable import CucumberSwift

final class CoverageFallbackTests: XCTestCase {
    private var folder = FileManager.default.temporaryDirectory

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("CoverageFallbackTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { [folder] in try? FileManager.default.removeItem(at: folder) }
    }

    /// A file where a coverage folder should be, so that the folder can't be made.
    private func makeBlockedFolder() throws -> URL {
        let file = folder.appendingPathComponent("file")
        try Data().write(to: file)
        return file
    }

    func testARunInTheFallbackFolderDeletesTheRunsThatStartedAnHourBeforeIt() throws {
        let fallback = folder.appendingPathComponent("fallback", isDirectory: true)
        let old = fallback.appendingPathComponent("run-old")
        let recent = fallback.appendingPathComponent("run-recent")
        for url in [old, recent] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        try FileManager.default.setAttributes([.creationDate: Date().addingTimeInterval(-2 * CoverageRecorder.earlierRunAge)],
                                              ofItemAtPath: old.path)
        _ = CoverageRecorder(coverageFolder: try makeBlockedFolder(),
                             counters: ProfileCounters(binaries: []),
                             runID: "new",
                             removesEarlierRuns: true,
                             fallbackFolder: fallback)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: fallback.path).sorted(), ["run-new", "run-recent"])
    }

    func testARunThatFellBackFromAFolderThatWasAskedForDeletesTheFallbackFoldersOldRuns() throws {
        let fallback = folder.appendingPathComponent("fallback", isDirectory: true)
        let old = fallback.appendingPathComponent("run-old")
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.creationDate: Date().addingTimeInterval(-2 * CoverageRecorder.earlierRunAge)],
                                              ofItemAtPath: old.path)
        _ = CoverageRecorder(coverageFolder: try makeBlockedFolder(),
                             counters: ProfileCounters(binaries: []),
                             runID: "new",
                             removesEarlierRuns: false,
                             fallbackFolder: fallback)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: fallback.path).sorted(), ["run-new"])
    }

    func testTheReporterPrintsWhereTheFilesWentWhenTheCoverageFolderCantBeMade() throws {
        let blocked = try makeBlockedFolder()
        var lines = [String]()
        let reporter = CoverageReporter(isEnabled: { true }, coveragePath: { blocked.path }, output: { lines.append($0) })
        let cucumber = Cucumber(withString: """
        Feature: Greeting
            Scenario: Say hello
                Given a friendly user
        """)
        let feature = try XCTUnwrap(cucumber.features.first)
        let scenario = try XCTUnwrap(feature.scenarios.first)
        reporter.testSuiteStarted(at: Date())
        reporter.didStart(feature: feature, at: Date())
        reporter.didStart(scenario: scenario, at: Date())
        let duration = Measurement(value: 1, unit: UnitDuration.seconds)
        reporter.didFinish(scenario: scenario, result: .passed, duration: duration)
        reporter.didFinish(feature: feature, result: .passed, duration: duration)
        reporter.testSuiteFinished(at: Date())
        let notice = try XCTUnwrap(lines.first { $0.contains("The coverage files went to") }, "\(lines)")
        XCTAssertTrue(notice.hasPrefix("CucumberSwift coverage: Couldn't create \(blocked.path)"), notice)
        // The run's folder is in the system's temporary folder, which the test leaves as it found it.
        if let range = notice.range(of: "went to "), let end = notice.range(of: " instead.") {
            try? FileManager.default.removeItem(atPath: String(notice[range.upperBound..<end.lowerBound]))
        }
    }
}
