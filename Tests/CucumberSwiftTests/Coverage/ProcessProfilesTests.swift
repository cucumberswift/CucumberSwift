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
// swiftlint:disable file_length
import XCTest
@testable import CucumberSwift

/// A clock that only moves when `settle` waits, so that a test doesn't depend on how the queues run.
private final class FakeClock {
    let start = Date(timeIntervalSince1970: 1_000)
    private(set) var time = Date(timeIntervalSince1970: 1_000)
    var elapsed: TimeInterval { time.timeIntervalSince(start) }
    func wait(_ seconds: TimeInterval) { time = time.addingTimeInterval(seconds) }
}

private struct FakeSection {
    let segment: String
    let section: String
    let bytes: [UInt8]

    init(_ segment: String, _ section: String, _ bytes: [UInt8]) {
        self.segment = segment
        self.section = section
        self.bytes = bytes
    }
}

// swiftlint:disable:next type_body_length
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

    func testAProcessThatWroteNoProfileIsANoteAboutXcodeReplacingTheFile() throws {
        let recorder = CoverageRecorder(coverageFolder: folder, counters: ProfileCounters(binaries: []), runID: "run")
        XCTAssertNil(recorder.emptyProfilesNote)
        _ = recorder.processEnvironment(name: "Host", binariesIn: [])
        let note = try XCTUnwrap(recorder.emptyProfilesNote)
        XCTAssertTrue(note.hasPrefix("No raw profile reached \(folder.appendingPathComponent("run-run/processes").path)."), note)
        XCTAssertTrue(note.contains("Xcode replaces the LLVM_PROFILE_FILE"), note)
        XCTAssertEqual(recorder.processProblems, [note])
        try Data().write(to: folder.appendingPathComponent("run-run/processes/Host-1.profraw"))
        XCTAssertNil(recorder.emptyProfilesNote)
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

    func testTheProcessEnvironmentIsEmptyWithCoverageOff() {
        let reporter = CoverageReporter(isEnabled: { false }, coveragePath: { self.folder.path })
        XCTAssertEqual(reporter.processEnvironment(name: "App", binariesIn: []), [:])
        XCTAssertNil(reporter.recorder)
    }

    func testTheProcessEnvironmentIsEmptyAfterCoverageIsTurnedOff() {
        var enabled = true
        let reporter = CoverageReporter(isEnabled: { enabled },
                                        coveragePath: { self.folder.path },
                                        counters: { ProfileCounters(binaries: []) })
        XCTAssertFalse(reporter.processEnvironment(name: "App", binariesIn: []).isEmpty)
        enabled = false
        XCTAssertEqual(reporter.processEnvironment(name: "App", binariesIn: []), [:])
    }

    func testTheBuildFoldersIncludeTheFolderOfALoadedTestBundleWithoutCodeCoverage() throws {
        let bundle = try XCTUnwrap(Bundle.allBundles.map(\.bundlePath).first { $0.hasSuffix(".xctest") })
        let folder = URL(fileURLWithPath: bundle).deletingLastPathComponent().resolvingSymlinksInPath()
        XCTAssertTrue(ProcessProfiles.buildFolders(binaries: [], environment: [:]).contains(folder))
    }

    func testAProfileThatMatchedNoBinaryIsReadWhenASearchFolderIsAdded() throws {
        let binary = try testBundle()
        let processes = ProcessProfiles(folder: folder)
        try continuousProfile(of: binary, counts: counts(binary, each: 1)).write(to: folder.appendingPathComponent("App-1.profraw"))
        XCTAssertEqual(processes.readNewBinaries().count, 0)
        XCTAssertEqual(processes.problems.count, 1)

        // The test follows the problem's advice, and a later launch has the same binary.
        processes.search([URL(fileURLWithPath: binary.path).deletingLastPathComponent()])
        try continuousProfile(of: binary, counts: counts(binary, each: 2)).write(to: folder.appendingPathComponent("App-2.profraw"))
        let read = processes.readNewBinaries()

        XCTAssertEqual(read.map(\.path), [binary.path])
        // The first launch's counts are from before the binary was found, so only the later launch's count.
        XCTAssertEqual(read.first?.counts(), counts(binary, each: 2))
        XCTAssertEqual(processes.problems.count, 1)
        XCTAssertTrue(processes.problems[0].contains("before CucumberSwift found its binary"))
        XCTAssertEqual(processes.readNewBinaries().count, 0)
    }

    func testABinaryLoadedHereAndInAProcessIsOneBinaryWithTheSumOfBothCounters() throws {
        let binary = try testBundle()
        var counters = ProfileCounters(binaries: [binary])
        let processes = ProcessProfiles(folder: folder)
        processes.search([URL(fileURLWithPath: binary.path).deletingLastPathComponent()])
        counters.readProcesses(processes)
        try continuousProfile(of: binary, counts: counts(binary, each: 5)).write(to: folder.appendingPathComponent("App-1.profraw"))
        let before = binary.counts()

        XCTAssertTrue(counters.readNewProcessBinaries().isEmpty)

        XCTAssertEqual(counters.binaries.count, 1)
        // The test process keeps counting while it runs, so its counters are at least what they were.
        let sum = counters.binaries[0].counts()
        XCTAssertEqual(sum.count, before.count)
        let words = { (bytes: [UInt8]) in bytes.withUnsafeBytes { Array($0.bindMemory(to: UInt64.self)) } }
        XCTAssertTrue(zip(words(sum), words(before)).allSatisfy { $0 >= $1 + 5 })
        let files = try counters.writeProfiles(named: "S", in: folder, counts: [sum])
        XCTAssertEqual(files.count, 1)
    }

    func testABinaryLoadedHereAndInAProcessMergesAsOneBinaryWithTheRegionsOfBoth() throws {
        let binary = try testBundle()
        var settings = CoverageSettings()
        settings.sources = ["ProcessProfilesTests.swift"]
        let recorder = CoverageRecorder(coverageFolder: folder, counters: ProfileCounters(binaries: [binary]), settings: settings, runID: "run")
        let environment = recorder.processEnvironment(name: "App", binariesIn: [URL(fileURLWithPath: binary.path).deletingLastPathComponent()])
        recorder.scenarioStarted()
        recorder.stepStarted()
        // The process runs every region of the binary, which the test process also has loaded.
        let file = URL(fileURLWithPath: try XCTUnwrap(environment["LLVM_PROFILE_FILE"]).replacingOccurrences(of: "%p%c", with: "42"))
        try continuousProfile(of: binary, counts: counts(binary, each: 1)).write(to: file)
        recorder.stepFinished(line: 9, isBackground: false)
        recorder.scenarioFinished(.init(feature: featureURI, featureName: "A", line: 8, name: "Greet", tags: [], group: "9"))
        let manifest = recorder.manifest
        try XCTUnwrap(recorder.writeManifest())

        let runs = try CoverageMerge.read([folder.appendingPathComponent("run-run")])
        let merged = try CoverageMerge(runs: runs)

        XCTAssertEqual(merged.scenarios.count, 1)
        XCTAssertEqual(merged.code.functions.count, recorder.functions.count)
        XCTAssertEqual(merged.scenarios.first.map { $0.scenario.regions.sorted() }, manifest.scenarios.first?.coverage?.regions)
        XCTAssertFalse(merged.scenarios.first?.scenario.regions.isEmpty ?? true)
    }

    func testAStepThatRegistersAProcessAfterItStartedHasItsCodeInItsRegions() throws {
        let binary = try testBundle()
        var settings = CoverageSettings()
        settings.sources = ["ProcessProfilesTests.swift"]
        let recorder = CoverageRecorder(coverageFolder: folder, counters: ProfileCounters(binaries: []), settings: settings, runID: "run")
        recorder.scenarioStarted()
        recorder.backgroundFinished()
        recorder.stepStarted()
        // The first step to launch a process registers it, after the step has started.
        let environment = recorder.processEnvironment(name: "App", binariesIn: [URL(fileURLWithPath: binary.path).deletingLastPathComponent()])
        let file = URL(fileURLWithPath: try XCTUnwrap(environment["LLVM_PROFILE_FILE"]).replacingOccurrences(of: "%p%c", with: "42"))
        try continuousProfile(of: binary, counts: binary.counts()).write(to: file)
        recorder.stepFinished(line: 9, isBackground: false)
        recorder.scenarioFinished(.init(feature: featureURI, featureName: "A", line: 8, name: "Greet", tags: [], group: "9"))

        let scenario = try XCTUnwrap(recorder.manifest.scenarios.first)
        XCTAssertFalse(scenario.coverage?.steps.first?.regions.isEmpty ?? true)
    }

    func testAScenarioThatFinishedBeforeAnyProcessCodeWasFoundIsStillInTheManifest() throws {
        let binary = try testBundle()
        let recorder = CoverageRecorder(coverageFolder: folder, counters: ProfileCounters(binaries: []), runID: "run")
        let environment = recorder.processEnvironment(name: "App", binariesIn: [URL(fileURLWithPath: binary.path).deletingLastPathComponent()])
        recorder.scenarioStarted()
        recorder.scenarioFinished(.init(feature: featureURI, featureName: "A", line: 8, name: "Early", tags: [], group: "9"))
        // A later scenario launches the process, so that the run has code.
        recorder.scenarioStarted()
        let file = URL(fileURLWithPath: try XCTUnwrap(environment["LLVM_PROFILE_FILE"]).replacingOccurrences(of: "%p%c", with: "42"))
        try continuousProfile(of: binary, counts: binary.counts()).write(to: file)
        recorder.scenarioFinished(.init(feature: featureURI, featureName: "A", line: 12, name: "Late", tags: [], group: "13"))
        // The feature's live scores have the early scenario too, as the manifest has it.
        XCTAssertEqual(recorder.scenarios(of: featureURI, line: 0).map(\.name), ["Early", "Late"])

        let scenarios = recorder.manifest.scenarios
        XCTAssertEqual(scenarios.map(\.name), ["Early", "Late"])
        XCTAssertEqual(scenarios.first?.coverage?.regions, [])
        XCTAssertEqual(scenarios.first?.coverage?.group, "9")
    }

    func testAScenarioThatFinishedBeforeAnyProcessWasRegisteredHasEmptyCoverageOnceOneIs() throws {
        let binary = try testBundle()
        let recorder = CoverageRecorder(coverageFolder: folder, counters: ProfileCounters(binaries: []), runID: "run")
        recorder.scenarioStarted()
        recorder.scenarioFinished(.init(feature: featureURI, featureName: "A", line: 8, name: "Early", tags: [], group: "9"))
        // A later scenario registers the process, and finds its code.
        recorder.scenarioStarted()
        let environment = recorder.processEnvironment(name: "App", binariesIn: [URL(fileURLWithPath: binary.path).deletingLastPathComponent()])
        let file = URL(fileURLWithPath: try XCTUnwrap(environment["LLVM_PROFILE_FILE"]).replacingOccurrences(of: "%p%c", with: "42"))
        try continuousProfile(of: binary, counts: binary.counts()).write(to: file)
        recorder.scenarioFinished(.init(feature: featureURI, featureName: "A", line: 12, name: "Late", tags: [], group: "13"))

        let scenarios = recorder.manifest.scenarios
        XCTAssertEqual(scenarios.map(\.name), ["Early", "Late"])
        XCTAssertEqual(scenarios.first?.coverage?.regions, [])
        XCTAssertEqual(scenarios.first?.coverage?.group, "9")
    }

    func testSettlingWaitsForWorkAProcessDoesAfterAStepReturned() throws {
        let binary = try testBundle()
        let processes = ProcessProfiles(folder: folder)
        processes.search([URL(fileURLWithPath: binary.path).deletingLastPathComponent()])
        let file = folder.appendingPathComponent("App-1.profraw")
        let profile = continuousProfile(of: binary, counts: counts(binary, each: 0))
        try profile.write(to: file)
        // The process has run nothing when the step returns.
        let read = try XCTUnwrap(processes.readNewBinaries().first)
        XCTAssertEqual(read.counts(), counts(binary, each: 0))
        // It then works, as an app does after a UI step: right after the first reading, which the closure orders.
        var writeError: Error?
        let saw = processes.settle(quiet: 0.05, interval: 0.01, limit: 2) {
            do {
                // The earlier calls, which the oldest iOS the package supports also has.
                let handle = try FileHandle(forWritingTo: file)
                handle.seek(toFileOffset: UInt64(self.countersOffset(in: profile)))
                handle.write(Data(self.counts(binary, each: 7)))
                handle.closeFile()
            } catch {
                writeError = error
            }
        }
        XCTAssertNil(writeError)
        XCTAssertTrue(saw)
        XCTAssertEqual(read.counts(), counts(binary, each: 7))
    }

    /// A recorder with a process whose counters the test sets, started on a first step that has run nothing yet.
    private func recorderWithAProcessThatHasRun(nothing binary: ProfileCounters.Binary,
                                                counted setCounts: inout (([UInt8]) -> Void)) throws -> CoverageRecorder {
        var settings = CoverageSettings()
        settings.sources = ["ProcessProfilesTests.swift"]
        let recorder = CoverageRecorder(coverageFolder: folder, counters: ProfileCounters(binaries: []), settings: settings, runID: "run")
        let environment = recorder.processEnvironment(name: "App", binariesIn: [URL(fileURLWithPath: binary.path).deletingLastPathComponent()])
        let file = URL(fileURLWithPath: try XCTUnwrap(environment["LLVM_PROFILE_FILE"]).replacingOccurrences(of: "%p%c", with: "42"))
        let profile = continuousProfile(of: binary, counts: counts(binary, each: 0))
        try profile.write(to: file)
        let offset = countersOffset(in: profile)
        setCounts = { bytes in
            guard let handle = try? FileHandle(forWritingTo: file) else { return }
            handle.seek(toFileOffset: UInt64(offset))
            handle.write(Data(bytes))
            handle.closeFile()
        }
        return recorder
    }

    func testWorkAProcessDoesAfterTheBackgroundCountsTowardTheBackground() throws {
        let binary = try testBundle()
        var setCounts: ([UInt8]) -> Void = { _ in }
        let recorder = try recorderWithAProcessThatHasRun(nothing: binary, counted: &setCounts)
        recorder.scenarioStarted()
        recorder.stepStarted()
        recorder.stepFinished(line: 4, isBackground: true)
        recorder.backgroundFinished()
        // The Background's process works after the Background's last reading, before the first step starts.
        _ = Self.greeting(for: "Ann")
        setCounts(binary.counts())
        recorder.stepStarted()
        recorder.stepFinished(line: 9, isBackground: false)
        recorder.scenarioFinished(.init(feature: featureURI, featureName: "A", line: 8, name: "Greet", tags: [], group: "9"))

        let coverage = try XCTUnwrap(recorder.manifest.scenarios.first?.coverage)
        XCTAssertFalse(coverage.backgroundRegions.isEmpty)
        XCTAssertEqual(coverage.steps.first?.regions, [])
    }

    func testWorkAProcessDoesBeforeItsFirstProfileCanBeReadCountsTowardTheBackground() throws {
        let binary = try testBundle()
        var settings = CoverageSettings()
        settings.sources = ["ProcessProfilesTests.swift"]
        let recorder = CoverageRecorder(coverageFolder: folder, counters: ProfileCounters(binaries: []), settings: settings, runID: "run")
        let environment = recorder.processEnvironment(name: "App", binariesIn: [URL(fileURLWithPath: binary.path).deletingLastPathComponent()])
        let file = URL(fileURLWithPath: try XCTUnwrap(environment["LLVM_PROFILE_FILE"]).replacingOccurrences(of: "%p%c", with: "42"))
        recorder.scenarioStarted()
        recorder.stepStarted()
        recorder.stepFinished(line: 4, isBackground: true)
        // The Background has ended, and no profile of the process it launched can be read yet.
        recorder.backgroundFinished()
        _ = Self.greeting(for: "Ann")
        try continuousProfile(of: binary, counts: binary.counts()).write(to: file)
        recorder.stepStarted()
        recorder.stepFinished(line: 9, isBackground: false)
        recorder.scenarioFinished(.init(feature: featureURI, featureName: "A", line: 8, name: "Greet", tags: [], group: "9"))

        let coverage = try XCTUnwrap(recorder.manifest.scenarios.first?.coverage)
        XCTAssertFalse(coverage.backgroundRegions.isEmpty)
        XCTAssertEqual(coverage.steps.first?.regions, [])
    }

    func testAProcessesFolderThatCantBeCreatedIsReported() throws {
        let recorder = CoverageRecorder(coverageFolder: folder, counters: ProfileCounters(binaries: []), runID: "run")
        // A file where the folder should go.
        try Data().write(to: folder.appendingPathComponent("run-run").appendingPathComponent("processes"))

        XCTAssertEqual(recorder.processEnvironment(name: "App", binariesIn: []), [:])
        XCTAssertEqual(recorder.processProblems.count, 1)
        XCTAssertTrue(recorder.processProblems[0].contains("couldn't create the folder"))
    }

    func testAScenarioThatFinishedBeforeAnyProcessWasRegisteredIsInItsFeatureScoresOnceOneIs() throws {
        let binary = try testBundle()
        var settings = CoverageSettings()
        settings.sources = ["ProcessProfilesTests.swift"]
        let recorder = CoverageRecorder(coverageFolder: folder, counters: ProfileCounters(binaries: []), settings: settings, runID: "run")
        recorder.scenarioStarted()
        recorder.scenarioFinished(.init(feature: featureURI, featureName: "A", line: 8, name: "Early", tags: [], group: "9"))
        recorder.scenarioStarted()
        _ = recorder.processEnvironment(name: "App", binariesIn: [URL(fileURLWithPath: binary.path).deletingLastPathComponent()])

        XCTAssertEqual(recorder.scenarios(of: featureURI, line: 0).map(\.name), ["Early"])
    }

    func testWorkAProcessDoesBetweenTwoStepsCountsTowardTheEarlierStep() throws {
        let binary = try testBundle()
        var setCounts: ([UInt8]) -> Void = { _ in }
        let recorder = try recorderWithAProcessThatHasRun(nothing: binary, counted: &setCounts)
        recorder.scenarioStarted()
        recorder.stepStarted()
        recorder.stepFinished(line: 9, isBackground: false)
        // The step has returned. The process then works, long before the next step starts.
        _ = Self.greeting(for: "Ann")
        setCounts(binary.counts())
        recorder.stepStarted()
        recorder.stepFinished(line: 10, isBackground: false)
        recorder.scenarioFinished(.init(feature: featureURI, featureName: "A", line: 8, name: "Greet", tags: [], group: "9"))

        let steps = try XCTUnwrap(recorder.manifest.scenarios.first?.coverage?.steps)
        XCTAssertEqual(steps.map(\.line), [9, 10])
        XCTAssertFalse(steps[0].regions.isEmpty)
        XCTAssertTrue(steps[1].regions.isEmpty)
    }

    func testWorkAProcessDoesAfterTheLastStepCountsTowardTheScenarioWhenTheNextOneStarts() throws {
        let binary = try testBundle()
        var setCounts: ([UInt8]) -> Void = { _ in }
        let recorder = try recorderWithAProcessThatHasRun(nothing: binary, counted: &setCounts)
        recorder.scenarioStarted()
        recorder.stepStarted()
        recorder.stepFinished(line: 9, isBackground: false)
        recorder.scenarioFinished(.init(feature: featureURI, featureName: "A", line: 8, name: "First", tags: [], group: "9"))
        // The process works after the scenario finished, and before the next one starts.
        _ = Self.greeting(for: "Ann")
        setCounts(binary.counts())
        recorder.scenarioStarted()
        recorder.stepStarted()
        recorder.stepFinished(line: 14, isBackground: false)
        recorder.scenarioFinished(.init(feature: featureURI, featureName: "A", line: 13, name: "Second", tags: [], group: "15"))

        let scenarios = recorder.manifest.scenarios
        XCTAssertEqual(scenarios.map(\.name), ["First", "Second"])
        XCTAssertFalse(scenarios[0].coverage?.regions.isEmpty ?? true)
        XCTAssertFalse(scenarios[0].coverage?.steps.first?.regions.isEmpty ?? true)
        XCTAssertTrue(scenarios[1].coverage?.regions.isEmpty ?? false)
    }

    func testAProcessThatNeverStopsCountingIsReadAtTheLimit() throws {
        let processes = ProcessProfiles(folder: folder)
        let file = folder.appendingPathComponent("App-1.profraw")
        try Data().write(to: file)
        let clock = FakeClock()
        var polls = 0
        var writeError: Error?
        let saw = processes.settle(quiet: 0.05, interval: 0.01, limit: 0.3, now: { clock.time }, sleep: { seconds in
            clock.wait(seconds)
            polls += 1
            // The file grows before every reading.
            do {
                let handle = try FileHandle(forWritingTo: file)
                handle.seekToEndOfFile()
                handle.write(Data([1]))
                handle.closeFile()
            } catch {
                writeError = error
            }
        })
        XCTAssertNil(writeError)
        XCTAssertTrue(saw)
        XCTAssertEqual(clock.elapsed, 0.3, accuracy: 1e-5, "It stops at the limit, though the counters never stop changing")
        XCTAssertGreaterThanOrEqual(polls, 29, "It reads the file at every wait before the limit")
    }

    func testSettlingSeesCountersOfAProfileThatMatchedNoBinaryYet() throws {
        let processes = ProcessProfiles(folder: folder)
        let file = folder.appendingPathComponent("App-1.profraw")
        try fakeProfile(names: [1, 2, 3, 4]).write(to: file)
        // The profile is read and matches no binary, so it is kept, and settling reads its counters from then on.
        XCTAssertEqual(processes.readNewBinaries().count, 0)
        XCTAssertTrue(processes.problems.contains { $0.contains("isn't in") })
        // The file keeps its size, and the profile's first counter changes right after the first reading.
        var writeError: Error?
        let saw = processes.settle(quiet: 0.05, interval: 0.01, limit: 2) {
            do {
                let handle = try FileHandle(forUpdating: file)
                handle.seek(toFileOffset: 192)
                handle.write(Data([9]))
                handle.closeFile()
            } catch {
                writeError = error
            }
        }
        XCTAssertNil(writeError)
        XCTAssertTrue(saw)
        // With nothing changing, it sees no change.
        XCTAssertFalse(processes.settle(quiet: 0.05, interval: 0.01, limit: 2))
    }

    func testSettlingSeesCountersOfAFileNothingHasReadYet() throws {
        let processes = ProcessProfiles(folder: folder)
        let file = folder.appendingPathComponent("App-1.profraw")
        try fakeProfile(names: [1, 2, 3, 4]).write(to: file)
        // Settling reads the file, which nothing has read yet, and a counter in it changes right after the first reading.
        var writeError: Error?
        let saw = processes.settle(quiet: 0.05, interval: 0.01, limit: 2) {
            do {
                // The earlier calls, which the oldest iOS the package supports also has.
                let handle = try FileHandle(forUpdating: file)
                handle.seek(toFileOffset: 192)
                handle.write(Data([9]))
                handle.closeFile()
            } catch {
                writeError = error
            }
        }
        XCTAssertNil(writeError)
        XCTAssertTrue(saw)
        // With nothing changing, it sees no change.
        XCTAssertFalse(processes.settle(quiet: 0.05, interval: 0.01, limit: 2))
    }

    func testASnapshotExtendingAnotherKeepsItsCounters() throws {
        let binary = try testBundle()
        let counters = ProfileCounters(binaries: [binary])
        let base = counters.snapshot()
        // The counters of the test process keep growing while it runs.
        _ = Self.greeting(for: "Ann")
        let extended = counters.snapshot(extending: base)
        XCTAssertEqual(extended.countsForTesting, base.countsForTesting)
        XCTAssertNotEqual(counters.snapshot().countsForTesting, base.countsForTesting)
    }

    func testCodeAProcessRanBeforeItsBinaryWasFoundIsNotCountedTowardALaterScenario() throws {
        let binary = try testBundle()
        var settings = CoverageSettings()
        settings.sources = ["ProcessProfilesTests.swift"]
        let recorder = CoverageRecorder(coverageFolder: folder, counters: ProfileCounters(binaries: []), settings: settings, runID: "run")
        recorder.searchesBuildFolders = false
        let environment = recorder.processEnvironment(name: "App", binariesIn: [])
        recorder.scenarioStarted()
        recorder.stepStarted()
        let file = URL(fileURLWithPath: try XCTUnwrap(environment["LLVM_PROFILE_FILE"]).replacingOccurrences(of: "%p%c", with: "42"))
        try continuousProfile(of: binary, counts: counts(binary, each: 1)).write(to: file)
        recorder.stepFinished(line: 9, isBackground: false)
        recorder.scenarioFinished(.init(feature: featureURI, featureName: "A", line: 8, name: "First", tags: [], group: "9"))
        // The next scenario adds the folder with the binary, and its steps run no code of the process.
        recorder.scenarioStarted()
        _ = recorder.processEnvironment(name: "App", binariesIn: [URL(fileURLWithPath: binary.path).deletingLastPathComponent()])
        recorder.stepStarted()
        recorder.stepFinished(line: 14, isBackground: false)
        recorder.scenarioFinished(.init(feature: featureURI, featureName: "A", line: 13, name: "Second", tags: [], group: "15"))

        let scenarios = recorder.manifest.scenarios
        XCTAssertEqual(scenarios.map(\.name), ["First", "Second"])
        XCTAssertEqual(scenarios.first?.coverage?.regions, [])
        XCTAssertEqual(scenarios.last?.coverage?.regions, [])
        XCTAssertEqual(scenarios.last?.coverage?.steps.first?.regions, [])
        XCTAssertTrue(recorder.processProblems.contains { $0.contains("before CucumberSwift found its binary") })
    }

    func testCodeAProcessRanBeforeItsBinaryWasFoundIsNotCountedTowardALaterInterval() throws {
        let processes = ProcessProfiles(folder: folder.appendingPathComponent("p", isDirectory: true))
        try FileManager.default.createDirectory(at: processes.folder, withIntermediateDirectories: true)
        let file = processes.folder.appendingPathComponent("App-1.profraw")
        let names: [UInt8] = [1, 2, 3, 4]
        // The process has counted 5 before any folder has its binary.
        try fakeProfile(names: names, counter: 5).write(to: file)
        XCTAssertEqual(processes.readNewBinaries().count, 0)
        try writeExecutable(machO(sections: [FakeSection("__DATA", "__llvm_prf_names", names)]), named: "App")
        processes.search([folder])
        let binary = try XCTUnwrap(processes.readNewBinaries().first)

        // What it counted before then belongs to no interval that is open now, and the run says so.
        XCTAssertEqual(binary.counts(), [UInt8](repeating: 0, count: 8))
        XCTAssertTrue(processes.problems.contains { $0.contains("before CucumberSwift found its binary") })
        // What it counts afterwards does.
        try fakeProfile(names: names, counter: 6).write(to: file)
        XCTAssertEqual(binary.counts(), [1, 0, 0, 0, 0, 0, 0, 0])
    }

    func testAProfileWhoseBaselineCantBeReadIsTriedAgainAtTheNextReading() throws {
        let processes = ProcessProfiles(folder: folder.appendingPathComponent("p", isDirectory: true))
        try FileManager.default.createDirectory(at: processes.folder, withIntermediateDirectories: true)
        let file = processes.folder.appendingPathComponent("App-1.profraw")
        let names: [UInt8] = [1, 2, 3, 4]
        let profile = fakeProfile(names: names, counter: 5)
        try profile.write(to: file)
        XCTAssertEqual(processes.readNewBinaries().count, 0)
        try writeExecutable(machO(sections: [FakeSection("__DATA", "__llvm_prf_names", names)]), named: "App")
        // The file is cut short before the search finds the binary, so that the baseline can't be read.
        try profile.prefix(countersOffset(in: profile, padding: 0) + 4).write(to: file)
        processes.search([folder])
        XCTAssertEqual(processes.readNewBinaries().count, 0)
        XCTAssertTrue(processes.problems.contains { $0.contains("counters that can't be read") })

        // The runtime has written the rest, and no folder is added: the next reading tries the profile again.
        try profile.write(to: file)
        let binary = try XCTUnwrap(processes.readNewBinaries().first)
        XCTAssertEqual(binary.counts(), [UInt8](repeating: 0, count: 8))
        XCTAssertFalse(processes.problems.contains { $0.contains("counters that can't be read") })
    }

    func testALaunchWhoseCountersDifferInSizeFromTheKnownBinaryIsReported() throws {
        let processes = ProcessProfiles(folder: folder.appendingPathComponent("p", isDirectory: true))
        try FileManager.default.createDirectory(at: processes.folder, withIntermediateDirectories: true)
        let names: [UInt8] = [1, 2, 3, 4]
        try writeExecutable(machO(sections: [FakeSection("__DATA", "__llvm_prf_names", names)]), named: "App")
        processes.search([folder])
        try fakeProfile(names: names).write(to: processes.folder.appendingPathComponent("App-1.profraw"))
        XCTAssertEqual(processes.readNewBinaries().count, 1)
        let larger = ProfileCounters.Binary.rawProfile(version: ProfileCounters.supportedVersion,
                                                       data: [UInt8](repeating: 0, count: 64),
                                                       counters: [UInt8](repeating: 0, count: 16),
                                                       bitmap: [],
                                                       names: names,
                                                       countersDelta: 64,
                                                       bitmapDelta: 0,
                                                       namesAddress: 0)
        try larger.write(to: processes.folder.appendingPathComponent("App-2.profraw"))
        XCTAssertEqual(processes.readNewBinaries().count, 0)
        XCTAssertTrue(processes.problems.contains { $0.contains("differ in size") })
    }

    func testAPollThatTheLimitInterruptsDoesNotReadTheRestOfTheFiles() throws {
        let processes = ProcessProfiles(folder: folder)
        // The clock stands still until the files appear, and then moves a quarter of a second each time it is read: the first poll
        // starts before the limit and the limit passes while it reads the files.
        var time = Date(timeIntervalSince1970: 1_000)
        var step = 0.0
        var writeError: Error?
        let now = { () -> Date in
            time = time.addingTimeInterval(step)
            return time
        }
        let appear = {
            // Twenty files that nothing has read appear after the first reading.
            do {
                for index in 0..<20 { try self.fakeProfile(names: [UInt8(index)]).write(to: self.folder.appendingPathComponent("App-\(index).profraw")) }
            } catch {
                writeError = error
            }
            step = 0.25
        }
        processes.settle(quiet: 5, interval: 0.01, limit: 3, now: now, sleep: { _ in }, afterFirstReading: appear)
        XCTAssertNil(writeError)
        XCTAssertGreaterThan(processes.readFileCount, 0, "The poll started")
        XCTAssertLessThan(processes.readFileCount, 20, "The poll stopped at the limit")
        // The files it left are read by the next call.
        _ = processes.readNewBinaries()
        XCTAssertEqual(processes.readFileCount, 20)
    }

    func testAProcessThatIsQuietIsReadAfterTheQuietTimeAndBeforeTheLimit() throws {
        let processes = ProcessProfiles(folder: folder)
        let clock = FakeClock()
        let saw = processes.settle(quiet: 0.05, interval: 0.01, limit: 5, now: { clock.time }, sleep: clock.wait)
        XCTAssertFalse(saw)
        XCTAssertGreaterThanOrEqual(clock.elapsed, 0.05 - 1e-9, "It waits for the quiet time")
        XCTAssertLessThan(clock.elapsed, 0.05 + 0.011, "It doesn't wait for the limit")
    }

    func testAProfileWhoseHeaderNamesMoreRecordsThanTheFileHoldsIsIgnored() throws {
        let processes = ProcessProfiles(folder: folder.appendingPathComponent("p", isDirectory: true))
        try FileManager.default.createDirectory(at: processes.folder, withIntermediateDirectories: true)
        for (index, word) in [3, 5, 9].enumerated() {
            var bytes = [UInt8](fakeProfile(names: [1, 2, 3, 4]))
            // A count that the file can't hold, and that overflows when it is multiplied by the size of a record.
            withUnsafeBytes(of: UInt64(Int.max / 8).littleEndian) { bytes.replaceSubrange((word * 8)..<(word * 8 + 8), with: $0) }
            try Data(bytes).write(to: processes.folder.appendingPathComponent("App-\(index).profraw"))
        }
        // It doesn't end the run, and it doesn't read a binary.
        XCTAssertEqual(processes.readNewBinaries().count, 0)
    }

    func testAProfileOfAnotherFormatVersionDoesNotAddToABinaryWithTheSameNamesInEitherOrder() throws {
        let names: [UInt8] = [1, 2, 3, 4]
        try writeExecutable(machO(sections: [FakeSection("__DATA", "__llvm_prf_names", names)]), named: "App")
        for unsupportedFirst in [false, true] {
            let processes = ProcessProfiles(folder: folder.appendingPathComponent("p\(unsupportedFirst)", isDirectory: true))
            try FileManager.default.createDirectory(at: processes.folder, withIntermediateDirectories: true)
            processes.search([folder])
            let supported = processes.folder.appendingPathComponent("App-1.profraw")
            let unsupported = processes.folder.appendingPathComponent("App-2.profraw")
            if unsupportedFirst {
                try fakeProfile(names: names, version: 11, counter: 100).write(to: unsupported)
                XCTAssertEqual(processes.readNewBinaries().count, 0)
                try fakeProfile(names: names, counter: 4).write(to: supported)
                let binary = try XCTUnwrap(processes.readNewBinaries().first)
                XCTAssertEqual(binary.counts().first, 4)
            } else {
                try fakeProfile(names: names, counter: 4).write(to: supported)
                let binary = try XCTUnwrap(processes.readNewBinaries().first)
                try fakeProfile(names: names, version: 11, counter: 100).write(to: unsupported)
                XCTAssertEqual(processes.readNewBinaries().count, 0)
                XCTAssertEqual(binary.counts().first, 4, "The counters of version 11 are not added")
            }
            XCTAssertTrue(processes.problems.contains { $0.contains("version 11") })
        }
    }

    func testABuildWithTheSameNamesButOtherFunctionsIsNotTheBinaryOfAProfile() throws {
        let names: [UInt8] = [1, 2, 3, 4]
        // A record whose function hash is not the profile's, in a binary with the same names and counters.
        var otherRecord = [UInt8](repeating: 0, count: 64)
        otherRecord[8] = 7
        let other = [FakeSection("__DATA", "__llvm_prf_names", names), FakeSection("__DATA", "__llvm_prf_data", otherRecord)]
        try writeExecutable(machO(sections: other), named: "Other")
        let processes = ProcessProfiles(folder: folder.appendingPathComponent("p", isDirectory: true))
        try FileManager.default.createDirectory(at: processes.folder, withIntermediateDirectories: true)
        processes.search([folder])
        try fakeProfile(names: names).write(to: processes.folder.appendingPathComponent("App-1.profraw"))
        XCTAssertEqual(processes.readNewBinaries().count, 0)
        XCTAssertTrue(processes.problems.contains { $0.contains("isn't in") })

        // The build whose records are the profile's is found, whatever the addresses in its records are.
        var ownRecord = [UInt8](repeating: 0, count: 64)
        ownRecord[32] = 9
        let more = folder.appendingPathComponent("more", isDirectory: true)
        try FileManager.default.createDirectory(at: more, withIntermediateDirectories: true)
        let app = more.appendingPathComponent("App")
        let own = [FakeSection("__DATA", "__llvm_prf_names", names), FakeSection("__DATA", "__llvm_prf_data", ownRecord)]
        try machO(sections: own).write(to: app)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: app.path)
        processes.search([more])
        XCTAssertEqual(processes.readNewBinaries().first?.path.hasSuffix("/App"), true)
    }

    func testAProfileWhoseNamesAnEarlierUnmatchedProfileHasButWhoseFunctionsDifferIsSearchedFor() throws {
        let names: [UInt8] = [1, 2, 3, 4]
        let processes = ProcessProfiles(folder: folder.appendingPathComponent("p", isDirectory: true))
        try FileManager.default.createDirectory(at: processes.folder, withIntermediateDirectories: true)
        processes.search([folder])
        // The first profile has no build in the folders.
        try fakeProfile(names: names).write(to: processes.folder.appendingPathComponent("App-1.profraw"))
        XCTAssertEqual(processes.readNewBinaries().count, 0)
        // The second has the same names and other functions, and its build is in another folder.
        var record = [UInt8](repeating: 0, count: 64)
        record[8] = 7
        let second = ProfileCounters.Binary.rawProfile(version: ProfileCounters.supportedVersion,
                                                       data: record,
                                                       counters: [1, 0, 0, 0, 0, 0, 0, 0],
                                                       bitmap: [],
                                                       names: names,
                                                       countersDelta: 64,
                                                       bitmapDelta: 0,
                                                       namesAddress: 0)
        try second.write(to: processes.folder.appendingPathComponent("App-2.profraw"))
        let more = folder.appendingPathComponent("more", isDirectory: true)
        try FileManager.default.createDirectory(at: more, withIntermediateDirectories: true)
        let app = more.appendingPathComponent("Second")
        try machO(sections: [FakeSection("__DATA", "__llvm_prf_names", names), FakeSection("__DATA", "__llvm_prf_data", record)]).write(to: app)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: app.path)
        processes.search([more])
        XCTAssertEqual(processes.readNewBinaries().first?.path.hasSuffix("/Second"), true)
    }

    func testABinaryWithoutDataRecordsIsNotTheBinaryOfAProfileAndALaterOneIs() throws {
        let names: [UInt8] = [1, 2, 3, 4]
        // A binary with the profile's names, whose records can't be checked, which sorts first.
        let withoutRecords = folder.appendingPathComponent("a", isDirectory: true)
        try FileManager.default.createDirectory(at: withoutRecords, withIntermediateDirectories: true)
        let first = withoutRecords.appendingPathComponent("First")
        var bare = machO(sections: [FakeSection("__DATA", "__llvm_prf_names", names)])
        // The default data section is the last section: leave its name unreadable.
        let nameOffset = 32 + 152 + 72
        bare.replaceSubrange(nameOffset..<(nameOffset + 16), with: [UInt8](repeating: 0x41, count: 16))
        try bare.write(to: first)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: first.path)
        let valid = folder.appendingPathComponent("b", isDirectory: true)
        try FileManager.default.createDirectory(at: valid, withIntermediateDirectories: true)
        let second = valid.appendingPathComponent("Second")
        try machO(sections: [FakeSection("__DATA", "__llvm_prf_names", names)]).write(to: second)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: second.path)

        let processes = ProcessProfiles(folder: folder.appendingPathComponent("p", isDirectory: true))
        try FileManager.default.createDirectory(at: processes.folder, withIntermediateDirectories: true)
        processes.search([withoutRecords, valid])
        try fakeProfile(names: names).write(to: processes.folder.appendingPathComponent("App-1.profraw"))
        XCTAssertEqual(processes.readNewBinaries().first?.path.hasSuffix("/Second"), true)
    }

    func testABinaryWhoseDataSectionDeclaresMoreBytesThanTheFileHoldsIsSkipped() throws {
        let names: [UInt8] = [1, 2, 3, 4]
        // The second section's size is the largest 64-bit number, which doesn't fit in an Int.
        let records = [UInt8](repeating: 0, count: 64)
        let sections = [FakeSection("__DATA", "__llvm_prf_names", names), FakeSection("__DATA", "__llvm_prf_data", records)]
        var bad = machO(sections: sections)
        let sizeOffset = 32 + 152 + 72 + 40
        bad.replaceSubrange(sizeOffset..<(sizeOffset + 8), with: [UInt8](repeating: 0xFF, count: 8))
        let badFolder = folder.appendingPathComponent("bad", isDirectory: true)
        try FileManager.default.createDirectory(at: badFolder, withIntermediateDirectories: true)
        let url = badFolder.appendingPathComponent("Bad")
        try bad.write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        try writeExecutable(machO(sections: [FakeSection("__DATA", "__llvm_prf_names", names)]), named: "App")

        let processes = ProcessProfiles(folder: folder.appendingPathComponent("p", isDirectory: true))
        try FileManager.default.createDirectory(at: processes.folder, withIntermediateDirectories: true)
        processes.search([badFolder, folder])
        try fakeProfile(names: names).write(to: processes.folder.appendingPathComponent("App-1.profraw"))
        // It doesn't end the run, and it finds the valid binary.
        XCTAssertEqual(processes.readNewBinaries().first?.path.hasSuffix("/App"), true)
    }

    func testALaunchWhoseFunctionsDifferFromTheKnownBinaryIsNotAddedToIt() throws {
        let names: [UInt8] = [1, 2, 3, 4]
        let processes = ProcessProfiles(folder: folder.appendingPathComponent("p", isDirectory: true))
        try FileManager.default.createDirectory(at: processes.folder, withIntermediateDirectories: true)
        try writeExecutable(machO(sections: [FakeSection("__DATA", "__llvm_prf_names", names)]), named: "App")
        processes.search([folder])
        try fakeProfile(names: names, counter: 3).write(to: processes.folder.appendingPathComponent("App-1.profraw"))
        let binary = try XCTUnwrap(processes.readNewBinaries().first)
        var record = [UInt8](repeating: 0, count: 64)
        record[8] = 5
        let other = ProfileCounters.Binary.rawProfile(version: ProfileCounters.supportedVersion,
                                                      data: record,
                                                      counters: [100, 0, 0, 0, 0, 0, 0, 0],
                                                      bitmap: [],
                                                      names: names,
                                                      countersDelta: 64,
                                                      bitmapDelta: 0,
                                                      namesAddress: 0)
        try other.write(to: processes.folder.appendingPathComponent("App-2.profraw"))
        XCTAssertEqual(processes.readNewBinaries().count, 0)
        XCTAssertEqual(binary.counts().first, 3)
        XCTAssertTrue(processes.problems.contains { $0.contains("differ from another binary") })
    }

    func testBinariesWithTheSameFileNameAreExportedToFilesOfTheirOwn() throws {
        for order in [["App-2", "App", "App"], ["App", "App-2", "App"]] {
            try exportBinaries(named: order)
        }
    }

    private func exportBinaries(named executables: [String]) throws {
        let folder = self.folder.appendingPathComponent(executables.joined(separator: "+"), isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let processes = ProcessProfiles(folder: folder.appendingPathComponent("p", isDirectory: true))
        try FileManager.default.createDirectory(at: processes.folder, withIntermediateDirectories: true)
        // In one order the third gets the second's name with its index, which the first already has.
        let names: [[UInt8]] = [[1, 2, 3, 4], [5, 6, 7, 8], [9, 10, 11, 12]]
        for (index, (executable, names)) in zip(executables, names).enumerated() {
            let apps = folder.appendingPathComponent("app\(index)", isDirectory: true)
            try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
            let url = apps.appendingPathComponent(executable)
            try machO(sections: [FakeSection("__DATA", "__llvm_prf_names", names)]).write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            processes.search([apps])
            try fakeProfile(names: names, counter: 1).write(to: processes.folder.appendingPathComponent("App-\(index).profraw"))
        }
        var counters = ProfileCounters(binaries: [])
        let before = counters.snapshot()
        counters.readProcesses(processes)
        XCTAssertEqual(counters.readNewProcessBinaries().count, 3)
        let exported = try counters.writeProfiles(named: "S0001-L1", in: folder, since: before)
        XCTAssertEqual(Set(exported).count, 3, "No file overwrites another")
        for file in exported { XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent(file).path)) }
    }

    func testTheProcessEnvironmentStartsTheRecorderBeforeTheFirstScenarioAndItsProblemsArePrinted() throws {
        var lines = [String]()
        let reporter = CoverageReporter(isEnabled: { true },
                                        coveragePath: { self.folder.path },
                                        counters: { ProfileCounters(binaries: []) },
                                        output: { lines.append($0) })
        let environment = reporter.processEnvironment(name: "App", binariesIn: [])
        let recorder = try XCTUnwrap(reporter.recorder)
        XCTAssertEqual(environment["LLVM_PROFILE_FILE"], recorder.folder.appendingPathComponent("processes/App-%p%c.profraw").path)
        // A process wrote a profile of a binary that isn't in any build folder.
        let profile = ProfileCounters.Binary.rawProfile(version: ProfileCounters.supportedVersion,
                                                        data: [UInt8](repeating: 0, count: 64),
                                                        counters: [UInt8](repeating: 0, count: 8),
                                                        bitmap: [],
                                                        names: [1, 2, 3, 4],
                                                        countersDelta: 64,
                                                        bitmapDelta: 0,
                                                        namesAddress: 0)
        try profile.write(to: recorder.folder.appendingPathComponent("processes/App-1.profraw"))
        recorder.scenarioStarted()
        reporter.testSuiteFinished(at: Date())
        XCTAssertTrue(lines.contains { $0.contains("CucumberSwift coverage: a process that the tests launched has a binary built with code coverage that isn't in") })
        XCTAssertTrue(lines.contains { $0.contains("No binary in the test process, or in the processes it launched, was built with code coverage.") })
    }

    // MARK: - Files the runtime is still writing, and binaries CucumberSwift can't read

    /// A profile of a binary with `names`, as a process writes it.
    private func fakeProfile(names: [UInt8], version: UInt64 = ProfileCounters.supportedVersion, counter: UInt8 = 0) -> Data {
        ProfileCounters.Binary.rawProfile(version: version,
                                          data: [UInt8](repeating: 0, count: 64),
                                          counters: [counter, 0, 0, 0, 0, 0, 0, 0],
                                          bitmap: [],
                                          names: names,
                                          countersDelta: 64,
                                          bitmapDelta: 0,
                                          namesAddress: 0)
    }

    /// A 64-bit Mach-O file with one segment for each of `sections`.
    private func machO(sections given: [FakeSection]) -> Data {
        // A binary built with code coverage has data records, which the profile's must match.
        var sections = given
        if !sections.contains(where: { $0.section == "__llvm_prf_data" }) {
            sections.append(FakeSection("__DATA", "__llvm_prf_data", [UInt8](repeating: 0, count: 64)))
        }
        func little<T: FixedWidthInteger>(_ value: T) -> [UInt8] { withUnsafeBytes(of: value.littleEndian) { Array($0) } }
        func name(_ text: String) -> [UInt8] { Array(text.utf8) + [UInt8](repeating: 0, count: 16 - text.utf8.count) }
        let commandSize = 72 + 80
        var data = Data(little(UInt32(0xFEED_FACF)) + little(UInt32(0)) + little(UInt32(0)) + little(UInt32(1))
                        + little(UInt32(sections.count)) + little(UInt32(commandSize * sections.count)) + little(UInt32(0)) + little(UInt32(0)))
        var offset = 32 + commandSize * sections.count
        var contents = Data()
        for fake in sections {
            let (segment, section, bytes) = (fake.segment, fake.section, fake.bytes)
            data.append(contentsOf: little(UInt32(0x19)) + little(UInt32(commandSize)) + name(segment) + little(UInt64(0)) + little(UInt64(0))
                        + little(UInt64(offset)) + little(UInt64(bytes.count)) + little(UInt32(0)) + little(UInt32(0))
                        + little(UInt32(1)) + little(UInt32(0)))
            data.append(contentsOf: name(section) + name(segment) + little(UInt64(0)) + little(UInt64(bytes.count))
                        + little(UInt32(offset)) + [UInt8](repeating: 0, count: 28))
            contents.append(contentsOf: bytes)
            offset += bytes.count
        }
        return data + contents
    }

    private func writeExecutable(_ data: Data, named name: String) throws {
        let url = folder.appendingPathComponent(name)
        try data.write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    func testAProfileThatIsStillBeingWrittenIsReadWhenItIsComplete() throws {
        let processes = ProcessProfiles(folder: folder.appendingPathComponent("p", isDirectory: true))
        try FileManager.default.createDirectory(at: processes.folder, withIntermediateDirectories: true)
        let profile = fakeProfile(names: [1, 2, 3, 4])
        let file = processes.folder.appendingPathComponent("App-1.profraw")
        try profile.prefix(200).write(to: file)
        XCTAssertEqual(processes.readNewBinaries().count, 0)
        XCTAssertEqual(processes.problems.count, 1)
        XCTAssertTrue(processes.problems[0].contains("App-1.profraw"))
        XCTAssertTrue(processes.problems[0].contains("ends with a raw profile that is incomplete at 200 bytes"))
        try profile.write(to: file)
        XCTAssertEqual(processes.readNewBinaries().count, 0)
        XCTAssertEqual(processes.problems.count, 1, "The complete profile is of a binary that isn't in a build folder.")
        XCTAssertFalse(processes.problems[0].contains("incomplete"))
    }

    func testAFileThatEndsInPartOfAHeaderIsReportedUntilItIsComplete() throws {
        let processes = ProcessProfiles(folder: folder.appendingPathComponent("p", isDirectory: true))
        try FileManager.default.createDirectory(at: processes.folder, withIntermediateDirectories: true)
        let profile = fakeProfile(names: [1, 2, 3, 4])
        let file = processes.folder.appendingPathComponent("App-1.profraw")
        try profile.prefix(64).write(to: file)
        XCTAssertEqual(processes.readNewBinaries().count, 0)
        XCTAssertEqual(processes.problems.count, 1)
        XCTAssertTrue(processes.problems[0].contains("App-1.profraw"), processes.problems[0])
        XCTAssertTrue(processes.problems[0].contains("incomplete at 64 bytes"), processes.problems[0])
        try profile.write(to: file)
        XCTAssertEqual(processes.readNewBinaries().count, 0)
        XCTAssertFalse(processes.problems.contains { $0.contains("incomplete") }, "\(processes.problems)")
    }

    func testAFileShorterThanTheMagicNumberIsReportedUntilItGrows() throws {
        let processes = ProcessProfiles(folder: folder.appendingPathComponent("p", isDirectory: true))
        try FileManager.default.createDirectory(at: processes.folder, withIntermediateDirectories: true)
        let file = processes.folder.appendingPathComponent("App-1.profraw")
        try Data().write(to: file)
        XCTAssertEqual(processes.readNewBinaries().count, 0)
        XCTAssertTrue(processes.problems.first?.contains("incomplete at 0 bytes") == true, "\(processes.problems)")
        try Data([1, 2, 3]).write(to: file)
        XCTAssertEqual(processes.readNewBinaries().count, 0)
        XCTAssertEqual(processes.problems.count, 1)
        XCTAssertTrue(processes.problems[0].contains("incomplete at 3 bytes"), "\(processes.problems)")
        try fakeProfile(names: [1, 2, 3, 4]).write(to: file)
        XCTAssertEqual(processes.readNewBinaries().count, 0)
        XCTAssertFalse(processes.problems.contains { $0.contains("incomplete") }, "\(processes.problems)")
    }

    func testThreeBytesOfTheNextProfileAfterACompleteOneAreReportedUntilItIsComplete() throws {
        let processes = ProcessProfiles(folder: folder.appendingPathComponent("p", isDirectory: true))
        try FileManager.default.createDirectory(at: processes.folder, withIntermediateDirectories: true)
        let profile = fakeProfile(names: [1, 2, 3, 4])
        var data = profile + Data(repeating: 0, count: 4_096 - profile.count)
        let file = processes.folder.appendingPathComponent("App-1.profraw")
        try (data + Data([0x81, 0x72, 0x66])).write(to: file)
        _ = processes.readNewBinaries()
        XCTAssertTrue(processes.problems.contains { $0.contains("incomplete at 4099 bytes") }, "\(processes.problems)")
        data += profile
        try data.write(to: file)
        _ = processes.readNewBinaries()
        XCTAssertFalse(processes.problems.contains { $0.contains("incomplete") }, "\(processes.problems)")
    }

    func testTheRecorderReportsAnEmptyProfileFileAtTheEndOfTheSuite() throws {
        let recorder = CoverageRecorder(coverageFolder: folder, counters: ProfileCounters(binaries: []), runID: "run")
        recorder.searchesBuildFolders = false
        let environment = recorder.processEnvironment(name: "App", binariesIn: [])
        recorder.scenarioStarted()
        recorder.stepStarted()
        let file = URL(fileURLWithPath: try XCTUnwrap(environment["LLVM_PROFILE_FILE"]).replacingOccurrences(of: "%p%c", with: "42"))
        try Data().write(to: file)
        recorder.stepFinished(line: 9, isBackground: false)
        XCTAssertTrue(recorder.processProblems.contains { $0.contains("App-42.profraw") && $0.contains("incomplete at 0 bytes") }, "\(recorder.processProblems)")
    }

    func testAnIncompleteProfileNoteDoesNotRemoveAMissingBinaryNoteWhoseFolderNamesTheSameWords() throws {
        let processes = ProcessProfiles(folder: folder.appendingPathComponent("p", isDirectory: true))
        try FileManager.default.createDirectory(at: processes.folder, withIntermediateDirectories: true)
        processes.search([folder.appendingPathComponent("a folder is incomplete at", isDirectory: true)])
        try fakeProfile(names: [1, 2, 3, 4]).write(to: processes.folder.appendingPathComponent("App-1.profraw"))
        XCTAssertEqual(processes.readNewBinaries().count, 0)
        XCTAssertTrue(processes.problems.contains { $0.contains("isn't in") && $0.contains("is incomplete at") }, "\(processes.problems)")
    }

    func testAProfileAfterAnEmptyPageIsStillFound() throws {
        let processes = ProcessProfiles(folder: folder.appendingPathComponent("p", isDirectory: true))
        try FileManager.default.createDirectory(at: processes.folder, withIntermediateDirectories: true)
        try (Data(count: 4_096) + fakeProfile(names: [1, 2, 3, 4])).write(to: processes.folder.appendingPathComponent("App-1.profraw"))
        XCTAssertEqual(processes.readNewBinaries().count, 0)
        XCTAssertEqual(processes.problems.count, 1)
    }

    func testAFileThatCantBeOpenedIsReported() throws {
        let processes = ProcessProfiles(folder: folder.appendingPathComponent("p", isDirectory: true))
        try FileManager.default.createDirectory(at: processes.folder, withIntermediateDirectories: true)
        let file = processes.folder.appendingPathComponent("App-1.profraw")
        try fakeProfile(names: [1, 2, 3, 4]).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        XCTAssertEqual(processes.readNewBinaries().count, 0)
        XCTAssertEqual(processes.problems.count, 1)
        XCTAssertTrue(processes.problems[0].contains("App-1.profraw"))
        XCTAssertTrue(processes.problems[0].contains("can't be read"))
    }

    func testAProfileOfAnotherFormatVersionIsAProblem() throws {
        let processes = ProcessProfiles(folder: folder.appendingPathComponent("p", isDirectory: true))
        try FileManager.default.createDirectory(at: processes.folder, withIntermediateDirectories: true)
        try fakeProfile(names: [1, 2, 3, 4], version: 11).write(to: processes.folder.appendingPathComponent("App-1.profraw"))
        XCTAssertEqual(processes.readNewBinaries().count, 0)
        XCTAssertEqual(processes.problems.count, 1)
        XCTAssertTrue(processes.problems[0].contains("profile format is version 11"))
    }

    func testABinaryWithoutACoverageMapIsFoundButHasNoMap() throws {
        let processes = ProcessProfiles(folder: folder.appendingPathComponent("p", isDirectory: true))
        try FileManager.default.createDirectory(at: processes.folder, withIntermediateDirectories: true)
        let names: [UInt8] = [1, 2, 3, 4]
        try fakeProfile(names: names).write(to: processes.folder.appendingPathComponent("App-1.profraw"))
        try writeExecutable(machO(sections: [FakeSection("__DATA", "__llvm_prf_names", names)]), named: "App")
        processes.search([folder])
        let binary = try XCTUnwrap(processes.readNewBinaries().first)
        XCTAssertEqual(URL(fileURLWithPath: binary.path).lastPathComponent, "App")
        XCTAssertEqual(binary.mapProblem, "App has no coverage map")
    }

    func testABinaryWhoseCoverageMapCantBeDecodedHasNoMap() throws {
        let processes = ProcessProfiles(folder: folder.appendingPathComponent("p", isDirectory: true))
        try FileManager.default.createDirectory(at: processes.folder, withIntermediateDirectories: true)
        let names: [UInt8] = [1, 2, 3, 4]
        try fakeProfile(names: names).write(to: processes.folder.appendingPathComponent("App-1.profraw"))
        let garbage = [UInt8](repeating: 0, count: 16)
        try writeExecutable(machO(sections: [
            FakeSection("__DATA", "__llvm_prf_names", names),
            FakeSection("__LLVM_COV", "__llvm_covmap", garbage),
            FakeSection("__LLVM_COV", "__llvm_covfun", garbage)
        ]), named: "App")
        processes.search([folder])
        let binary = try XCTUnwrap(processes.readNewBinaries().first)
        XCTAssertNil(binary.map)
        XCTAssertTrue(binary.mapProblem?.hasPrefix("App: ") == true)
    }

    func testTheEnvironmentIsEmptyWhenTheProcessesFolderCantBeCreated() throws {
        let recorder = CoverageRecorder(coverageFolder: folder, counters: ProfileCounters(binaries: []), runID: "run")
        try Data().write(to: folder.appendingPathComponent("run-run/processes"))
        XCTAssertEqual(recorder.processEnvironment(name: "App", binariesIn: []), [:])
    }

    // MARK: - Mach-O files

    func testAMachFileReadsItsUUIDAndSectionsFromDisk() throws {
        let binary = try testBundle()
        let file = try XCTUnwrap(MachFile(url: URL(fileURLWithPath: binary.path)))
        let slice = try XCTUnwrap(file.slices.first)
        XCTAssertEqual(slice.uuid, binary.uuid)
        XCTAssertNotNil(slice.section(segment: "__LLVM_COV", name: "__llvm_covmap"))
        XCTAssertNil(slice.section(segment: "__LLVM_COV", name: "__missing"))
        XCTAssertNil(slice.section(segment: "__OTHER", name: "__llvm_covmap"))
    }

    func testASegmentCommandThatEndsTheFileEarlyHasNoSections() throws {
        func little(_ value: UInt32) -> [UInt8] { withUnsafeBytes(of: value.littleEndian) { Array($0) } }
        // One load command that is only the 8-byte command header, as an incomplete file ends.
        let header = little(0xFEED_FACF) + little(0) + little(0) + little(1) + little(1) + little(8) + little(0) + little(0)
        try writeExecutable(Data(header + little(0x19) + little(8)), named: "Truncated")
        let slice = try XCTUnwrap(MachFile(url: folder.appendingPathComponent("Truncated"))?.slices.first)
        XCTAssertNil(slice.section(segment: nil, name: "__llvm_prf_names"))
        XCTAssertNil(slice.section(segment: "__DATA", name: "__llvm_prf_names"))
    }

    func testAUniversalFileHasASliceForEachMachOImageInIt() throws {
        let binary = try testBundle()
        let image = try Data(contentsOf: URL(fileURLWithPath: binary.path))
        func bigEndian(_ value: UInt64, bytes: Int) -> [UInt8] {
            (0..<bytes).map { UInt8(truncatingIfNeeded: value >> UInt64(8 * (bytes - 1 - $0))) }
        }
        for is64 in [false, true] {
            let entrySize = is64 ? 32 : 20
            let offset = 16_384
            var universal = Data(bigEndian(is64 ? 0xCAFE_BABF : 0xCAFE_BABE, bytes: 4) + bigEndian(5, bytes: 4))
            // One Mach-O image, and entries that point outside the file, with the largest values that fit in the entry.
            let largest: UInt64 = is64 ? UInt64.max : UInt64(UInt32.max)
            let entries: [(UInt64, UInt64)] = [(UInt64(offset), UInt64(image.count)), (1 << 30, 64), (largest, 32), (UInt64(Int.max), 32), (16, largest)]
            for (entryOffset, size) in entries {
                universal.append(contentsOf: bigEndian(0, bytes: 8)) // cpu type and subtype
                universal.append(contentsOf: bigEndian(entryOffset, bytes: is64 ? 8 : 4))
                universal.append(contentsOf: bigEndian(size, bytes: is64 ? 8 : 4))
                universal.append(contentsOf: [UInt8](repeating: 0, count: entrySize - 8 - (is64 ? 16 : 8)))
            }
            universal.append(contentsOf: [UInt8](repeating: 0, count: offset - universal.count))
            universal.append(image)
            let url = folder.appendingPathComponent("universal-\(is64)")
            try universal.write(to: url)
            XCTAssertEqual(MachFile(url: url)?.slices.count, 1)
            XCTAssertEqual(MachFile(url: url)?.slices.first?.uuid, binary.uuid)
        }
    }

    func testAFileThatIsNotMachOIsNotAMachFile() throws {
        let text = folder.appendingPathComponent("notes.txt")
        try Data("not a binary at all".utf8).write(to: text)
        XCTAssertNil(MachFile(url: text))
        XCTAssertNil(MachFile(url: folder.appendingPathComponent("missing")))
    }

    func testTheCandidatesAreTheExecutablesInTheFoldersWithoutDebugSymbols() throws {
        let fileManager = FileManager.default
        let app = folder.appendingPathComponent("Build/App.app/Contents/MacOS")
        let symbols = folder.appendingPathComponent("Build/App.app.dSYM/Contents/Resources/DWARF")
        for directory in [app, symbols] { try fileManager.createDirectory(at: directory, withIntermediateDirectories: true) }
        for path in [app.appendingPathComponent("App"), symbols.appendingPathComponent("App"), folder.appendingPathComponent("Build/data.json")] {
            try Data([1, 2, 3]).write(to: path)
            try fileManager.setAttributes([.posixPermissions: path.pathExtension == "json" ? 0o644 : 0o755], ofItemAtPath: path.path)
        }
        let found = MachFile.candidates(in: [folder, folder.appendingPathComponent("nowhere")]).map(\.lastPathComponent)
        XCTAssertEqual(found, ["App"])
    }
}
