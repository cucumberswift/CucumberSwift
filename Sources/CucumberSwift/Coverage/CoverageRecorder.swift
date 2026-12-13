//
//  CoverageRecorder.swift
//  CucumberSwift
//
//  Shared with CucumberSwiftTesting through the Sources/CucumberSwiftTesting/Coverage symlink. Each runner's
//  coverage reporter calls it with plain values, so it uses neither runner's types.
//

// swiftlint:disable file_length
import Foundation

/// Each feature's ``CoverageMerge/recordedFeatureKey(_:)``, by its URI, so that a run looks for the project's folder of a
/// feature file once.
private final class FeatureKeys {
    static let shared = FeatureKeys()
    private let lock = NSLock()
    private var keys = [String: String]()

    func key(of feature: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        if let key = keys[feature] { return key }
        let key = CoverageMerge.recordedFeatureKey(feature)
        keys[feature] = key
        return key
    }
}

/// Writes each scenario's code coverage to a file, and a manifest of the scenarios that ran, for
/// ``Cucumber/coverage``.
///
/// A run writes everything to a folder of its own, `run-<id>`, inside the coverage folder, so that the
/// folders of several runs, such as the shards of one suite, can be collected in one place and merged.
final class CoverageRecorder {
    typealias Manifest = CoverageManifest
    typealias FeatureRecord = CoverageManifest.FeatureRecord
    typealias Binary = CoverageManifest.Binary
    typealias ScenarioRecord = CoverageManifest.ScenarioRecord
    typealias PartScores = CoverageScores.Part

    /// A scenario that finished, as the runner describes it.
    struct FinishedScenario {
        /// The feature file's URI, as the JSON report gives it.
        var feature: String
        var featureName: String
        var line: Int
        var name: String
        var tags: [String]
        /// How long the scenario took, in seconds.
        var duration: TimeInterval?
        /// The scenario's ``CoverageScores/Scenario/group``.
        var group: String?
        /// The Rule the scenario is in, which is scored on its own.
        var rule: ScenarioRule?
        /// The line of the feature's `Feature:`.
        var featureLine: Int?
        /// The feature file that the runner reports the feature's coverage issues on.
        var issueFile: URL?
    }

    /// A scenario that finished, until its processes' work that follows its last step is counted.
    private struct PendingScenario {
        let finished: FinishedScenario
        let snapshot: ProfileCounters.Snapshot
        let backgroundCounts: [[UInt8]]?
        var stepRuns: [CoverageScores.StepRun]
        /// The counters when its last step ended.
        let lastStepEnd: ProfileCounters.Snapshot?
    }

    /// How long before a run starts the runs it deletes with `removesEarlierRuns` started, at least. The
    /// workers of one parallel run start seconds apart, so none deletes another's folder.
    static let earlierRunAge: TimeInterval = 60 * 60

    let folder: URL
    let runID: String
    private let startDate: Date
    private var counters: ProfileCounters
    /// The processes that the tests launched with ``processEnvironment(name:binariesIn:)``, nil until one does.
    private var processes: ProcessProfiles?
    /// Whether a registered process's binaries are also looked for in the folders where Xcode builds the products. The
    /// tests turn it off, to have a binary that no folder has.
    var searchesBuildFolders = true
    /// Why a process's code isn't measured because the folder for its raw profiles couldn't be created.
    private var processesFolderProblem: String?
    /// Whether the test bundle holds the code under test too, as `swift test` builds it, from the binaries in the
    /// test process.
    private var testBundleHoldsAllCode = false
    private var snapshot: ProfileCounters.Snapshot?
    /// What the counters gained during the running scenario's Background steps.
    private var backgroundCounts: [[UInt8]]?
    private var stepSnapshot: ProfileCounters.Snapshot?
    /// The regions each of the running scenario's steps after its Background ran.
    private var stepRuns = [CoverageScores.StepRun]()
    /// The counters when the running scenario's last step ended, with processes.
    private var lastStepEnd: ProfileCounters.Snapshot?
    /// The counters when the Background finished. What a process does after that, before the first step starts, is
    /// still the Background's.
    private var backgroundEnd: ProfileCounters.Snapshot?
    private var pending: PendingScenario?
    /// The scenarios that finished before any process was registered, and so have no coverage yet: the position of
    /// each in ``scenarios``, and the scenario. A process registered later gives them empty coverage.
    private var withoutCoverage = [(index: Int, finished: FinishedScenario)]()
    /// The counters' reading that ended the scenario written last.
    private var flushedAt: ProfileCounters.Snapshot?
    private var scenarios = [ScenarioRecord]()
    private var features = [FeatureRecord]()
    private var problem: String?
    /// Why the run's folder isn't in the coverage folder that was asked for, when the files went to the fallback folder.
    private let folderNotice: String?
    private let settings: CoverageSettings
    /// The code the scores measure, and how to work out which of it a scenario ran. Nil when no binary
    /// has a coverage map, as ``scoresProblem`` says.
    private(set) var code: MeasuredCode?
    /// The measured functions: the binary each is in, its coverage map entry, and the number of its first region.
    private(set) var functions = [(binary: Int, function: CoverageMap.Function, firstRegion: Int)]()
    /// The functions the scores measure, as the manifest lists them for `cucumberswift-cli coverage merge`.
    private var measured: [CoverageManifest.MeasuredFunction]?
    private(set) var scoresProblem: String?
    /// The scenarios of each feature that hasn't finished, by its URI, for its scores.
    private var featureScenarios = [String: [(rule: ScenarioRule?, scenario: CoverageScores.Scenario)]]()

    /// The coverage folder: `path` when given, else `_cucumberCoverage` in the folder that Bazel keeps a
    /// test's outputs in (`TEST_UNDECLARED_OUTPUTS_DIR`) when the test runs under Bazel, else in the documents
    /// folder, which on a Simulator is inside the Simulator.
    static func coverageFolder(path: String?, environment: [String: String] = ProcessInfo.processInfo.environment) -> URL? {
        if let path { return URL(fileURLWithPath: path, isDirectory: true) }
        if let outputs = environment["TEST_UNDECLARED_OUTPUTS_DIR"], !outputs.isEmpty {
            return URL(fileURLWithPath: outputs, isDirectory: true).appendingPathComponent("_cucumberCoverage", isDirectory: true)
        }
        return (try? FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: false))?
            .appendingPathComponent("_cucumberCoverage", isDirectory: true)
    }

    /// Deletes the folders of the runs in `coverageFolder` that were created more than ``earlierRunAge``
    /// before `date`.
    static func removeRuns(in coverageFolder: URL, before date: Date) {
        let fileManager = FileManager.default
        let folders = (try? fileManager.contentsOfDirectory(at: coverageFolder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        for folder in folders where folder.lastPathComponent.hasPrefix("run-") {
            guard let created = try? folder.resourceValues(forKeys: [.creationDateKey]).creationDate,
                  created < date.addingTimeInterval(-earlierRunAge) else { continue }
            try? fileManager.removeItem(at: folder)
        }
    }

    /// The code `scenario`, in `rule`, ran, as the manifest records it.
    static func coverage(of scenario: CoverageScores.Scenario, rule: ScenarioRule?) -> CoverageManifest.ScenarioCoverage {
        CoverageManifest.ScenarioCoverage(regions: scenario.regions.sorted(),
                                          backgroundRegions: scenario.backgroundRegions.sorted(),
                                          steps: scenario.steps.map { .init(line: $0.line, regions: $0.regions.sorted()) },
                                          group: scenario.group,
                                          rule: rule?.title,
                                          ruleLine: rule?.line)
    }

    /// Where a feature's scenarios are kept: by its URI and the line of its `Feature:`, because features written
    /// in the Swift DSL can share one file, and so one URI.
    static func bucket(of feature: String, line: Int?) -> String {
        "\(feature)#\(line ?? 0)"
    }

    /// The run's folder, `run-<id>` inside `coverageFolder`, which this creates. With `removesEarlierRuns`,
    /// it first deletes the folders that earlier runs left there, as in the default coverage folder, which
    /// nothing else empties. A folder that you set may collect several runs to merge, and is left as it is.
    /// A run that falls back to the fallback folder always deletes that folder's earlier runs, because
    /// the folder is CucumberSwift's own.
    init(coverageFolder: URL,
         counters: ProfileCounters = .loaded(),
         settings: CoverageSettings = CoverageSettings(),
         runID: String = UUID().uuidString,
         startDate: Date = Date(),
         removesEarlierRuns: Bool = false,
         fallbackFolder: URL? = FileManager.default.temporaryDirectory.appendingPathComponent("_cucumberCoverage", isDirectory: true)) {
        if removesEarlierRuns {
            Self.removeRuns(in: coverageFolder, before: startDate)
        }
        let made = Self.makeRunFolder(in: coverageFolder, runID: runID, fallback: fallbackFolder)
        // The fallback folder is CucumberSwift's own, so a run that uses it deletes its earlier runs even when
        // the folder that couldn't be made was one that you set. Nothing else empties it.
        if made.notice != nil, let fallbackFolder {
            Self.removeRuns(in: fallbackFolder, before: startDate)
        }
        self.folder = made.folder
        self.problem = made.problem
        self.folderNotice = made.notice
        self.runID = runID
        self.startDate = startDate
        self.counters = counters
        self.settings = settings
        // When the test bundle is the only binary, it holds the code under test too, as `swift test` builds it.
        let mapped = counters.binaries.filter { $0.mapCanBeRead }
        testBundleHoldsAllCode = !mapped.isEmpty && mapped.allSatisfy { $0.path.contains(".xctest/") }
        scoresProblem = settings.scoresOffReason
        measureCode(of: 0..<counters.binaries.count)
    }

    /// The environment to launch a process with, so that the code it runs is measured: `LLVM_PROFILE_FILE` set to a
    /// file in the run's `processes` folder, named after `name`. The binaries of the process are searched for in the
    /// build folders, and in `folders`.
    func processEnvironment(name: String, binariesIn folders: [URL]) -> [String: String] {
        #if !canImport(MachO)
        // Continuous mode, and the binaries that CucumberSwift reads, are Apple platforms' only.
        return [:]
        #else
        guard problem == nil else { return [:] }
        if processes == nil {
            let created = ProcessProfiles(folder: folder.appendingPathComponent("processes", isDirectory: true))
            do {
                try FileManager.default.createDirectory(at: created.folder, withIntermediateDirectories: true)
            } catch {
                processesFolderProblem = "CucumberSwift couldn't create the folder for the raw profiles of the processes the tests"
                    + " launch (\(created.folder.path)): \(error.localizedDescription). Their code isn't measured."
                return [:]
            }
            if searchesBuildFolders { created.search(ProcessProfiles.buildFolders(binaries: counters.binaries.map(\.path))) }
            processes = created
            counters.readProcesses(created)
            // The scenarios that finished before this one ran no code of a process, as far as anyone knows.
            for (index, finished) in withoutCoverage {
                scenarios[index].coverage = emptyCoverage(of: finished)
                featureScenarios[Self.bucket(of: finished.feature, line: finished.featureLine), default: []].append((finished.rule, emptyScenario(of: finished)))
            }
            withoutCoverage = []
        }
        processes?.search(folders)
        return processes.map { ["LLVM_PROFILE_FILE": $0.profileFile(name: name)] } ?? [:]
        #endif
    }

    /// Adds the binaries that the processes the tests launched loaded since the last call, and measures their code.
    private func readProcesses() {
        guard processes != nil, problem == nil else { return }
        let added = counters.readNewProcessBinaries()
        if !added.isEmpty {
            measureCode(of: added)
        }
    }

    /// Numbers the regions of the functions the scores measure, from each of the binaries at `indices` with a
    /// coverage map, after those of the binaries before them. A run that doesn't score, as
    /// ``CoverageSettings/scoresOffReason`` says, still measures them, for `cucumberswift-cli coverage merge`.
    private func measureCode(of indices: Range<Int>) {
        #if canImport(Compression)
        let mapped = indices.filter { counters.binaries[$0].map != nil }
        guard !mapped.isEmpty else {
            if code == nil {
                scoresProblem = indices.compactMap { counters.binaries[$0].mapProblem }.first ?? scoresProblem
            }
            return
        }
        if code == nil {
            scoresProblem = settings.scoresOffReason
        }
        var measured = code?.functions ?? []
        var listed = self.measured ?? []
        for index in mapped {
            let binary = counters.binaries[index]
            for function in binary.map?.functions ?? [] where !function.regions.isEmpty {
                guard MeasuredCode.isMeasured(file: function.file,
                                              binary: binary.path,
                                              sources: settings.sources,
                                              testBundleHoldsAllCode: testBundleHoldsAllCode) else { continue }
                let first = measured.last?.regions.upperBound ?? 0
                measured.append(MeasuredCode.Function(name: ReadableName.of(function.name),
                                                      file: function.file,
                                                      line: function.line,
                                                      regions: first..<first + function.regions.count))
                functions.append((index, function, first))
                listed.append(CoverageManifest.MeasuredFunction(binary: URL(fileURLWithPath: binary.path).lastPathComponent,
                                                                name: function.name,
                                                                readableName: ReadableName.of(function.name),
                                                                file: function.file,
                                                                line: function.line,
                                                                regions: function.regions.count,
                                                                spans: function.regions.map { [$0.lineStart, $0.columnStart, $0.lineEnd, $0.columnEnd] }))
            }
        }
        code = MeasuredCode(functions: measured)
        self.measured = listed
        #else
        scoresProblem = "this platform can't read coverage maps"
        #endif
    }

    /// The regions that `counts`, from ``ProfileCounters/differences(since:)``, ran.
    func regions(ran counts: [[UInt8]]) -> Set<Int> {
        var ran = Set<Int>()
        #if canImport(Compression)
        for (binary, function, firstRegion) in functions where binary < counts.count {
            counts[binary].withUnsafeBytes { counts in
                // A function that didn't run has no region that ran.
                guard let entry = function.regions.first, function.value(entry.counter, counts: counts) > 0 else { return }
                for (index, region) in function.regions.enumerated() where function.value(region.counter, counts: counts) > 0 {
                    ran.insert(firstRegion + index)
                }
            }
        }
        #endif
        return ran
    }

    func scenarioStarted() {
        // The scenario that finished before this one gets the work its processes did since, as the counters now are.
        flushedAt = nil
        flushPending(settles: false)
        let flushed = flushedAt
        readProcesses()
        // The reading that ended the scenario before this one starts this one. A binary found since has the counters
        // that it has now.
        snapshot = problem == nil ? (flushed.map(counters.snapshot(extending:)) ?? counters.snapshot()) : nil
        backgroundCounts = nil
        stepSnapshot = nil
        stepRuns = []
        lastStepEnd = nil
        backgroundEnd = nil
    }

    func stepStarted() {
        readProcesses()
        // A process can keep working after the step that started the work returns. Nothing else runs between two
        // steps, so what the counters gained since the previous step ended counts toward that step.
        // One reading ends the gap and starts the step, so that no counter's change falls between the two.
        var start: ProfileCounters.Snapshot?
        if let end = backgroundEnd, let counts = backgroundCounts {
            let advanced = counters.advance(since: end)
            backgroundCounts = ProfileCounters.combined(counts, advanced.gain)
            start = advanced.end
            backgroundEnd = nil
        }
        if let end = lastStepEnd, let last = stepRuns.last, code != nil {
            let advanced = counters.advance(since: end)
            stepRuns[stepRuns.count - 1] = CoverageScores.StepRun(line: last.line,
                                                                  regions: last.regions.union(regions(ran: advanced.gain)))
            start = advanced.end
        }
        lastStepEnd = nil
        // Always, because a step can launch a process, and so add the code to measure, while it runs: the process's
        // counters then count as gained since this snapshot, which has none of them.
        stepSnapshot = problem == nil ? (start ?? counters.snapshot()) : nil
    }

    /// Notes the regions the step at `line` ran, unless it is one of the Background's.
    func stepFinished(line: Int, isBackground: Bool) {
        guard let snapshot = stepSnapshot else { return }
        stepSnapshot = nil
        guard !isBackground else { return }
        readProcesses()
        // One reading ends the step and starts the gap after it.
        let advanced = counters.advance(since: snapshot)
        stepRuns.append(CoverageScores.StepRun(line: line, regions: regions(ran: advanced.gain)))
        lastStepEnd = processes == nil ? nil : advanced.end
    }

    /// Notes the code the running scenario ran so far: its Background steps, which have just finished.
    /// The redundancy leaves that code out.
    func backgroundFinished() {
        readProcesses()
        // Even before any binary is known: a process the Background launched can have its first profile read at the
        // first step, and what it counted since the scenario started is the Background's.
        guard let snapshot else { return }
        let advanced = counters.advance(since: snapshot)
        backgroundCounts = advanced.gain
        backgroundEnd = processes == nil ? nil : advanced.end
    }

    /// Notes that the scenario finished. With processes, the scenario is written at the next boundary, so that the
    /// work its processes do after its last step counts toward it: see ``flushPending(settles:)``.
    func scenarioFinished(_ finished: FinishedScenario) {
        guard let snapshot, problem == nil else { return }
        self.snapshot = nil
        pending = PendingScenario(finished: finished,
                                  snapshot: snapshot,
                                  backgroundCounts: backgroundCounts,
                                  stepRuns: stepRuns,
                                  lastStepEnd: lastStepEnd)
        lastStepEnd = nil
        if processes == nil { flushPending(settles: false) }
    }

    /// Writes what the finished scenario covered, and keeps it for its feature's scores. The work its processes did
    /// since its last step ended counts toward that step and the scenario. A scenario is named after its position in
    /// the run and its line, such as `S0003-L12`, so that its files sort in the order the scenarios ran.
    ///
    /// The next scenario starting is the boundary. With `settles`, which is for the end of a feature or the run,
    /// when no scenario follows, it first waits for the processes' counters to stop changing.
    private func flushPending(settles: Bool) {
        guard var scenario = pending else { return }
        pending = nil
        if settles { counters.settleProcesses() }
        readProcesses()
        // One reading ends the last step's gap and the scenario, and starts the next scenario, so that no counter's
        // change falls between them.
        let reading = counters.snapshot()
        flushedAt = reading
        if let end = scenario.lastStepEnd, let last = scenario.stepRuns.last, code != nil {
            scenario.stepRuns[scenario.stepRuns.count - 1] = CoverageScores.StepRun(
                line: last.line, regions: last.regions.union(regions(ran: counters.differences(from: end, to: reading))))
        }
        let finished = scenario.finished
        let fileName = String(format: "S%04d-L%d", scenarios.count + 1, finished.line)
        let counts = counters.differences(from: scenario.snapshot, to: reading)
        let scored = code.map { _ in
            CoverageScores.Scenario(name: finished.name,
                                    line: finished.line,
                                    tags: finished.tags,
                                    duration: finished.duration ?? 0,
                                    regions: regions(ran: counts),
                                    group: finished.group)
                .with(backgroundRegions: scenario.backgroundCounts.map(regions(ran:)) ?? [])
                .with(steps: scenario.stepRuns)
        }
        do {
            let profiles = try counters.writeProfiles(named: fileName, in: folder, counts: counts)
            scenarios.append(ScenarioRecord(
                feature: finished.feature,
                featureName: finished.featureName,
                line: finished.line,
                name: finished.name,
                tags: finished.tags,
                profiles: profiles,
                duration: finished.duration,
                featureLine: finished.featureLine,
                issueFile: finished.issueFile?.absoluteString,
                coverage: scored.map { Self.coverage(of: $0, rule: finished.rule) } ?? noCodeYet(finished),
                featureKey: FeatureKeys.shared.key(of: finished.feature)
            ))
            if scored == nil, processes == nil { withoutCoverage.append((scenarios.count - 1, finished)) }
        } catch {
            problem = "Couldn't write the scenario's coverage: \(error)"
            return
        }
        // A scenario that finished before any process's code was found is in the feature's scores with no regions, as it is
        // in the manifest, so that the two agree.
        if let inFeature = scored ?? (processes == nil ? nil : emptyScenario(of: finished)) {
            featureScenarios[Self.bucket(of: finished.feature, line: finished.featureLine), default: []].append((finished.rule, inFeature))
        }
    }

    /// The scores of the feature at `feature`, its URI, from the scenarios of it that ran: one for its
    /// scenarios outside a Rule, first, then one for each Rule, in the order of their lines. Empty when the
    /// run has no scores, or none of the feature's scenarios ran.
    /// With `detections`, the redundancy also judges the scenarios by the mutants they detect.
    func featureFinished(feature: String, featureName: String, line: Int, detections: CoverageScores.Detections? = nil) -> [PartScores] {
        flushPending(settles: true)
        guard let ran = featureScenarios.removeValue(forKey: Self.bucket(of: feature, line: line)),
              problem == nil, settings.scoresOffReason == nil, let code else { return [] }
        let parts = CoverageScores.parts(of: ran, code: code, isRedundancy: settings.isRedundancy, detections: detections)
        for part in parts {
            features.append(FeatureRecord(feature: feature,
                                          featureName: featureName,
                                          line: line,
                                          rule: part.rule?.title,
                                          ruleLine: part.rule?.line,
                                          scores: part.scores))
        }
        return parts
    }

    /// Writes `manifest.json` in the run's folder. Returns its URL, or nil if it couldn't be written.
    @discardableResult
    func writeManifest() -> URL? {
        let url = folder.appendingPathComponent("manifest.json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(manifest), (try? data.write(to: url)) != nil else { return nil }
        return url
    }
}

// What the run writes to its manifest, and what it reports as wrong with it.
extension CoverageRecorder {
    var manifest: Manifest {
        flushPending(settles: true)
        let problem = self.problem ?? noBinaryProblem
        return Manifest(
            run: runID,
            startDate: startDate,
            binaries: counters.binaries.map { Binary(path: $0.path, uuid: $0.uuid) },
            scenarios: problem == nil ? scenarios : [],
            features: features,
            problem: problem,
            scoresProblem: problem == nil ? scoresProblem : nil,
            measured: problem == nil ? measured : nil,
            settings: CoverageManifest.Settings(settings)
        )
    }

    /// Why no profile was written when no binary was built with code coverage: none in the test process, and none in
    /// the processes the tests launched.
    private var noBinaryProblem: String? {
        guard counters.binaries.isEmpty else { return nil }
        if let version = counters.unsupportedVersions.first {
            return "The profile format of this test process is version \(version), and CucumberSwift writes version \(ProfileCounters.supportedVersion), the one of Xcode 26."
        }
        if processes != nil {
            return "No binary in the test process, or in the processes it launched, was built with code coverage."
                + " Turn on code coverage for the test target, or for the code those processes run."
        }
        return "No binary in the test process was built with code coverage. Turn on code coverage for the test target."
    }

    /// Why some code that the processes the tests launched ran isn't measured.
    var processProblems: [String] {
        (processes?.problems ?? []) + [processesFolderProblem, emptyProfilesNote].compactMap { $0 }
    }

    /// The folder for the raw profiles of the processes the tests launched, nil until one is registered.
    var processProfilesFolder: URL? {
        processes?.folder
    }

    /// What the reporter prints about where the files went, when the run's folder had to be made in the fallback folder.
    var notices: [String] {
        [folderNotice].compactMap { $0 }
    }
}

// What the Mutation test reads while a feature runs.
extension CoverageRecorder {
    /// The scenarios of the feature at `feature`, its URI, and `line`, that ran so far, with the regions each ran.
    func scenarios(of feature: String, line: Int) -> [CoverageScores.Scenario] {
        flushPending(settles: true)
        return featureScenarios[Self.bucket(of: feature, line: line)]?.map(\.scenario) ?? []
    }
}

// The empty coverage of a scenario that ran no code of a process.
extension CoverageRecorder {
    /// A scenario that finished before any process's code was found has no code to score, but `coverage merge`
    /// still lists it, with no regions, so that it counts in the merged scenarios. Nil without processes.
    private func noCodeYet(_ finished: FinishedScenario) -> CoverageManifest.ScenarioCoverage? {
        guard processes != nil else { return nil }
        return emptyCoverage(of: finished)
    }

    private func emptyCoverage(of finished: FinishedScenario) -> CoverageManifest.ScenarioCoverage {
        Self.coverage(of: emptyScenario(of: finished), rule: finished.rule)
    }

    private func emptyScenario(of finished: FinishedScenario) -> CoverageScores.Scenario {
        CoverageScores.Scenario(name: finished.name,
                                line: finished.line,
                                tags: finished.tags,
                                duration: finished.duration ?? 0,
                                regions: [],
                                group: finished.group)
    }
}
