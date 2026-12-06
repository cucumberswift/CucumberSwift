//
//  ProcessProfilesTests.swift
//  CucumberSwiftTests
//
//  The coverage of code that runs in a process the tests launch (#632). A process writes its counters to a raw
//  profile file in continuous mode, so these tests write such files from this bundle's own counters, and read them
//  back as if another process ran this bundle. The tests that need counters need this bundle built with code
//  coverage, and are skipped otherwise.
//

import Foundation
import XCTest
@testable import CucumberSwift

final class ProcessProfilesTests: XCTestCase {
    private var folder = FileManager.default.temporaryDirectory
    private let featureURI = FileManager.default.temporaryDirectory.appendingPathComponent("a.feature").absoluteString

    /// A function for a process's scenario to run.
    private static func greeting(for name: String) -> String {
        if name.isEmpty {
            return "Hello, world!"
        }
        return "Hello, \(name)!"
    }

    override func setUpWithError() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ProcessProfilesTests-\(UUID().uuidString)")
        self.folder = folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
    }

    /// This bundle's binary, with its coverage map.
    private func testBundle() throws -> ProfileCounters.Binary {
        let binaries = ProfileCounters.loaded().binaries
        try XCTSkipIf(binaries.isEmpty, "This bundle wasn't built with code coverage.")
        let found = binaries.first { binary in binary.mapCanBeRead && binary.path.contains(".xctest") }
        return try XCTUnwrap(found)
    }

    /// A raw profile of `binary` with `counts`, laid out as a process writes it in continuous mode: with padding
    /// before the counters, and padded to the next page, so that the next raw profile starts at a page boundary.
    private func continuousProfile(of binary: ProfileCounters.Binary, counts: [UInt8], padding: Int = 64, page: Int = 16_384) -> Data {
        var profile = binary.rawProfile(counters: counts)
        let header = 16 * 8
        let dataSize = profile.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: 3 * 8, as: UInt64.self)) } * 64
        profile.insert(contentsOf: [UInt8](repeating: 0, count: padding), at: header + dataSize)
        profile.withUnsafeMutableBytes { $0.storeBytes(of: UInt64(padding), toByteOffset: 4 * 8, as: UInt64.self) }
        profile.append(contentsOf: [UInt8](repeating: 0, count: (page - profile.count % page) % page))
        return profile
    }

    /// Where the counters of a raw profile from ``continuousProfile(of:counts:padding:page:)`` start.
    private func countersOffset(in profile: Data, padding: Int = 64) -> Int {
        let dataSize = profile.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: 3 * 8, as: UInt64.self)) } * 64
        return 16 * 8 + dataSize + padding
    }

    /// Counters of `binary` that each count `value`.
    private func counts(_ binary: ProfileCounters.Binary, each value: UInt64) -> [UInt8] {
        [UInt64](repeating: value, count: binary.countersSize / 8).withUnsafeBytes { Array($0) }
    }

    func testAProcessWritesToAFileNamedAfterItAndItsProcessID() {
        let processes = ProcessProfiles(folder: folder)
        XCTAssertEqual(processes.profileFile(name: "My/App"), folder.appendingPathComponent("My_App-%p%c.profraw").path)
        XCTAssertEqual(processes.profileFile(name: ""), folder.appendingPathComponent("process-%p%c.profraw").path)
    }

    func testTheBuildFoldersAreXcodesAndThoseThatContainTheTestBundle() {
        let folders = ProcessProfiles.buildFolders(
            binaries: [
                "/nowhere/debug/PackageTests.xctest/Contents/MacOS/PackageTests",
                "/nowhere/Products/Debug/AppUITests-Runner.app/Contents/PlugIns/AppUITests.xctest/Contents/MacOS/AppUITests"
            ],
            environment: ["__XCODE_BUILT_PRODUCTS_DIR_PATHS": "/nowhere/Products/Debug:/nowhere/Products/Debug-iphonesimulator"]
        )
        XCTAssertEqual(Array(folders.prefix(3)).map(\.path), ["/nowhere/Products/Debug", "/nowhere/Products/Debug-iphonesimulator", "/nowhere/debug"])
    }

    func testAProfileIsMatchedToItsBinaryOnDiskAndItsLaunchesAreSummed() throws {
        let binary = try testBundle()
        let processes = ProcessProfiles(folder: folder)
        processes.search([URL(fileURLWithPath: binary.path).deletingLastPathComponent()])
        try continuousProfile(of: binary, counts: counts(binary, each: 1)).write(to: folder.appendingPathComponent("App-1.profraw"))
        try continuousProfile(of: binary, counts: counts(binary, each: 2)).write(to: folder.appendingPathComponent("App-2.profraw"))

        let read = processes.readNewBinaries()

        XCTAssertEqual(processes.problems, [])
        XCTAssertEqual(read.map(\.path), [binary.path])
        XCTAssertEqual(read.first?.uuid, binary.uuid)
        XCTAssertEqual(read.first?.map?.functions.map(\.firstCounter), binary.map?.functions.map(\.firstCounter))
        XCTAssertEqual(read.first?.counts(), counts(binary, each: 3))
    }

    func testAProfileAddedToAFileLaterIsAnotherLaunchOfTheSameBinary() throws {
        let binary = try testBundle()
        let processes = ProcessProfiles(folder: folder)
        processes.search([URL(fileURLWithPath: binary.path).deletingLastPathComponent()])
        let file = folder.appendingPathComponent("App-1.profraw")
        try continuousProfile(of: binary, counts: counts(binary, each: 1)).write(to: file)
        let read = processes.readNewBinaries()
        XCTAssertEqual(read.first?.counts(), counts(binary, each: 1))

        // The process loads the binary again, as a plugin's copy, which adds its raw profile at the next page.
        let handle = try FileHandle(forWritingTo: file)
        handle.seekToEndOfFile()
        handle.write(continuousProfile(of: binary, counts: counts(binary, each: 4)))
        handle.closeFile()

        XCTAssertEqual(processes.readNewBinaries().count, 0)
        XCTAssertEqual(read.first?.counts(), counts(binary, each: 5))
    }

    func testAProfileOfABinaryNotInTheBuildFoldersIsAProblem() throws {
        let binary = try testBundle()
        let processes = ProcessProfiles(folder: folder)
        try continuousProfile(of: binary, counts: binary.counts()).write(to: folder.appendingPathComponent("App-1.profraw"))
        XCTAssertEqual(processes.readNewBinaries().count, 0)
        XCTAssertEqual(processes.problems.count, 1)
        XCTAssertTrue(processes.problems.first?.contains("isn't measured") == true)
    }

    func testWithoutAProcessTheRecorderReportsTheTestProcess() {
        let recorder = CoverageRecorder(coverageFolder: folder, counters: ProfileCounters(binaries: []), runID: "run")
        XCTAssertEqual(recorder.manifest.problem, "No binary in the test process was built with code coverage. Turn on code coverage for the test target.")
    }

    func testTheEnvironmentNamesAFileInTheRunsProcessesFolder() {
        let recorder = CoverageRecorder(coverageFolder: folder, counters: ProfileCounters(binaries: []), runID: "run")
        let environment = recorder.processEnvironment(name: "Host", binariesIn: [])
        let processes = folder.appendingPathComponent("run-run/processes")
        XCTAssertEqual(environment, ["LLVM_PROFILE_FILE": processes.appendingPathComponent("Host-%p%c.profraw").path])
        XCTAssertTrue(FileManager.default.fileExists(atPath: processes.path))
        XCTAssertEqual(recorder.manifest.problem,
                       "No binary in the test process, or in the processes it launched, was built with code coverage."
                           + " Turn on code coverage for the test target, or for the code those processes run.")
    }

    // A test process that isn't built with code coverage, such as a UI test runner, scores the code of the process
    // it launches, which it reads at each step.
    func testTheRecorderScoresTheCodeOfAProcessThatAStepLaunched() throws {
        let binary = try testBundle()
        var settings = CoverageSettings()
        settings.sources = ["ProcessProfilesTests.swift"]
        let recorder = CoverageRecorder(coverageFolder: folder, counters: ProfileCounters(binaries: []), settings: settings, runID: "run")
        let environment = recorder.processEnvironment(name: "App", binariesIn: [URL(fileURLWithPath: binary.path).deletingLastPathComponent()])
        let file = URL(fileURLWithPath: try XCTUnwrap(environment["LLVM_PROFILE_FILE"]).replacingOccurrences(of: "%p%c", with: "42"))

        recorder.scenarioStarted()
        recorder.backgroundFinished()
        recorder.stepStarted()
        // The step launches the process, which writes its counters as they are, and then greets.
        let profile = continuousProfile(of: binary, counts: binary.counts())
        try profile.write(to: file)
        _ = Self.greeting(for: "Ann")
        let handle = try FileHandle(forWritingTo: file)
        handle.seek(toFileOffset: UInt64(countersOffset(in: profile)))
        handle.write(Data(binary.counts()))
        handle.closeFile()
        recorder.stepFinished(line: 9, isBackground: false)
        recorder.scenarioFinished(.init(feature: featureURI, featureName: "A", line: 8, name: "Greet", tags: [], group: "9"))

        let manifest = recorder.manifest
        XCTAssertNil(manifest.problem)
        XCTAssertEqual(manifest.binaries.map(\.path), [binary.path])
        XCTAssertEqual(manifest.measured?.map(\.readableName).contains { $0.contains("greeting") }, true)
        let scenario = try XCTUnwrap(manifest.scenarios.first)
        XCTAssertEqual(scenario.profiles, ["S0001-L8-\(URL(fileURLWithPath: binary.path).lastPathComponent).profraw"])
        XCTAssertFalse(scenario.coverage?.regions.isEmpty ?? true)
        XCTAssertEqual(scenario.coverage?.steps.map(\.line), [9])
        XCTAssertEqual(scenario.coverage?.steps.first?.regions, scenario.coverage?.regions)
    }
}
