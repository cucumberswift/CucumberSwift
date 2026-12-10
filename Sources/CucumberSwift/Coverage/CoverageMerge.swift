//
//  CoverageMerge.swift
//  CucumberSwift
//
//  Shared with CucumberSwiftTesting through the Sources/CucumberSwiftTesting/Coverage symlink, and with
//  cucumberswift-cli coverage merge through a symlink of this file, so it uses neither runner's types.
//

import Foundation

/// The scores of the scenarios of several runs, scored as one run: the workers of a parallel run, or the
/// shards of a suite that ran on several machines. Each feature and each Rule gets the scores, the summary and
/// the issues that a run of all their scenarios, one at a time, gives them.
struct CoverageMerge {
    /// A run's folder and its manifest.
    struct Run {
        let folder: URL
        let manifest: CoverageManifest
    }

    /// A feature, or one of its Rules, and its scores.
    struct FeatureScores {
        let featureName: String
        let featureLine: Int
        /// The feature file that the runners report the feature's issues on.
        let file: URL?
        let part: CoverageScores.Part
    }

    /// A scenario as the merge scores it.
    struct MergedScenario {
        let feature: String
        let featureName: String
        let featureLine: Int
        let file: URL?
        let rule: ScenarioRule?
        let scenario: CoverageScores.Scenario
    }

    /// The functions of several runs of one build, and how each run's region numbers become the merged ones.
    struct Renumbering: Equatable {
        /// The measured functions of all the runs, each once, in the order the runs list them, with their regions
        /// numbered one after the other.
        let functions: [MeasuredCode.Function]
        /// Where each function's regions are placed, `spans` of the manifest's function: the first run's.
        let spans: [[[Int]]?]
        /// For each run, the merged number of each of its regions, by the region's number in the run.
        let maps: [[Int]]
    }

    /// A feature: its key, and the line of its `Feature:`.
    private struct FeatureID: Hashable, Comparable {
        let key: String
        let line: Int

        static func < (lhs: Self, rhs: Self) -> Bool { (lhs.key, lhs.line) < (rhs.key, rhs.line) }
    }

    /// A function the runs measure, the same in every run of one build.
    private struct FunctionKey: Hashable {
        let binary: String
        let name: String
        let file: String
        /// The function's line, for functions that share a binary, name and file name, which only a line tells apart
        /// whatever order a run lists them in. Nil for the others, so that a function that moved is still one
        /// function, and is refused as another build.
        let line: Int?
        /// Which of the functions with this binary, name, file name and line it is, in the run's order.
        let occurrence: Int
    }

    let runs: [Run]
    let settings: CoverageSettings
    /// Each feature's parts, features in the order of their files' paths.
    let features: [FeatureScores]
    /// How many scenarios were scored.
    let scenarioCount: Int
    /// How many scenarios ran in more than one run, and were scored once.
    let repeatedCount: Int
    /// The measured code of every run, numbered again as one build.
    let code: MeasuredCode
    /// Every scenario that was scored, once, with the regions it ran numbered as ``code`` numbers them.
    let scenarios: [MergedScenario]

    /// The folders of the runs in `folders`: each folder that has a `manifest.json`, and each `run-<id>`
    /// folder with one directly inside the others.
    static func runFolders(in folders: [URL]) -> [URL] {
        let fileManager = FileManager.default
        func isRun(_ folder: URL) -> Bool {
            fileManager.fileExists(atPath: folder.appendingPathComponent("manifest.json").path)
        }
        return folders.flatMap { folder -> [URL] in
            if isRun(folder) { return [folder] }
            let contents = (try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            return contents.filter { $0.lastPathComponent.hasPrefix("run-") && isRun($0) }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
        }
    }

    /// The runs in `folders`, as ``runFolders(in:)`` finds them.
    static func read(_ folders: [URL]) throws -> [Run] {
        for folder in folders {
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue else {
                throw MergeError.unreadable(folder.path, "it isn't a folder that exists")
            }
            do {
                _ = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            } catch {
                throw MergeError.unreadable(folder.path, "its contents can't be listed: \(error.localizedDescription)")
            }
        }
        if let incomplete = incompleteRunFolders(in: folders).first { throw MergeError.incomplete(incomplete.path) }
        let runFolders = runFolders(in: folders)
        guard !runFolders.isEmpty else { throw MergeError.noRuns(folders.map(\.path)) }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try runFolders.map { folder in
            do {
                let manifest = try decoder.decode(CoverageManifest.self, from: Data(contentsOf: folder.appendingPathComponent("manifest.json")))
                guard manifest.version == CoverageManifest.currentVersion else {
                    throw MergeError.unreadable(folder.path, "its version is \(manifest.version), and this reads version \(CoverageManifest.currentVersion)")
                }
                return Run(folder: folder, manifest: manifest)
            } catch let error as MergeError {
                throw error
            } catch {
                throw MergeError.unreadable(folder.path, "\(error)")
            }
        }
    }

    /// The part of a feature file's URI that names the same file in every run: its path inside the test
    /// bundle, from the bundle's name, when it is in one, which is somewhere else in each Simulator. Otherwise
    /// the whole URI. The bundle's name keeps apart two bundles' files at the same path.
    static func featureKey(_ uri: String) -> String {
        guard let range = uri.range(of: ".xctest/", options: .backwards) else { return uri }
        let before = uri[..<range.lowerBound]
        let start = before.lastIndex(of: "/").map { before.index(after: $0) } ?? before.startIndex
        return String(uri[start...])
    }

    /// The names of the Swift files that runs from before CucumberSwift recorded the key name by different whole paths,
    /// as from different checkout folders. Their features score apart until the runs are recorded again. A file is the
    /// same file in another checkout when its folder's name, its name, and the feature's name and line are the same.
    var splitSwiftFiles: [String] {
        let key = Self.featureKeys(of: runs)
        var paths = [String: Set<String>]()
        for record in runs.flatMap({ $0.manifest.scenarios }) where record.featureKey == nil {
            guard let path = Self.absolutePath(key(record)), path.hasSuffix(".swift") else { continue }
            let url = URL(fileURLWithPath: path)
            let same = "\(url.deletingLastPathComponent().lastPathComponent)/\(url.lastPathComponent)\u{0}\(record.featureName)\u{0}\(record.featureLine ?? 1)"
            paths[same, default: []].insert(path)
        }
        return Set(paths.filter { $0.value.count > 1 }.keys.map { String($0.prefix { $0 != "\u{0}" }.split(separator: "/").last ?? "") })
            .sorted()
    }

    /// The `run-<id>` folders among `folders`, and directly inside them, that have files but no
    /// `manifest.json`: runs that stopped before they finished. A folder with nothing in it isn't one.
    static func incompleteRunFolders(in folders: [URL]) -> [URL] {
        let fileManager = FileManager.default
        func isIncomplete(_ folder: URL) -> Bool {
            guard folder.lastPathComponent.hasPrefix("run-"),
                  !fileManager.fileExists(atPath: folder.appendingPathComponent("manifest.json").path) else { return false }
            // A run folder that can't be listed isn't known to be empty.
            return !((try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? ["?"]).isEmpty
        }
        return folders.flatMap { folder -> [URL] in
            if isIncomplete(folder) { return [folder] }
            let contents = (try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            return contents.filter(isIncomplete).sorted { $0.lastPathComponent < $1.lastPathComponent }
        }
    }

    /// The levels that every run in `runs` checked its scores against. Throws when a run has no code coverage to
    /// score, or checked other levels than the first.
    private static func commonSettings(of runs: [Run]) throws -> CoverageSettings {
        guard let first = runs.first else { throw MergeError.noRuns([]) }
        for run in runs {
            guard run.manifest.problem == nil, run.manifest.measured != nil, run.manifest.settings != nil else {
                let reason = run.manifest.problem ?? run.manifest.scoresProblem
                    ?? "its manifest is from a version of CucumberSwift that doesn't record what the scores need"
                throw MergeError.notMeasured(run.folder.path, reason)
            }
            guard run.manifest.settings == first.manifest.settings else {
                throw MergeError.differentSettings(first.folder.path, run.folder.path)
            }
        }
        return first.manifest.settings?.coverageSettings ?? CoverageSettings()
    }

    /// The scenarios of `runs`, each once, with the regions they ran numbered by `maps`, ``Renumbering/maps``.
    private static func scenarios(of runs: [Run], maps: [[Int]]) -> (scenarios: [MergedScenario], repeated: Int) {
        var seen = Set<[String]>()
        var scenarios = [MergedScenario]()
        var repeated = 0
        let featureKey = featureKeys(of: runs)
        for (run, map) in zip(runs, maps) {
            func number(_ regions: [Int]) -> Set<Int> {
                Set(regions.compactMap { map.indices.contains($0) ? map[$0] : nil })
            }
            for record in run.manifest.scenarios {
                guard let coverage = record.coverage else { continue }
                let key = featureKey(record)
                guard seen.insert([key, "\(record.featureLine ?? 1)", "\(record.line)", record.name]).inserted else {
                    repeated += 1
                    continue
                }
                let scenario = CoverageScores.Scenario(name: record.name,
                                                       line: record.line,
                                                       tags: record.tags,
                                                       duration: record.duration ?? 0,
                                                       regions: number(coverage.regions),
                                                       group: coverage.group)
                    .with(backgroundRegions: number(coverage.backgroundRegions))
                    .with(steps: coverage.steps.map { CoverageScores.StepRun(line: $0.line, regions: number($0.regions)) })
                scenarios.append(MergedScenario(feature: key,
                                                featureName: record.featureName,
                                                featureLine: record.featureLine ?? 1,
                                                file: record.issueFile.flatMap(URL.init(string:)),
                                                rule: coverage.rule.map { ScenarioRule(title: $0, line: coverage.ruleLine ?? 0) },
                                                scenario: scenario))
            }
        }
        return (scenarios, repeated)
    }

    /// What names a function in every run of one build: its binary, name and file name. A file's folder is where
    /// it was built, which differs between machines.
    private static func identity(of function: CoverageManifest.MeasuredFunction) -> String {
        "\(function.binary)\u{0}\(stableName(function.name))\u{0}\(URL(fileURLWithPath: function.file).lastPathComponent)"
    }

    /// A function's name in a coverage map, without the folder of its file. The name of a function that only its
    /// file can call, such as a private one, starts with the file's path, `/Users/me/Shop/Sources/Basket.swift:$s…`,
    /// which is somewhere else in each checkout folder (#599).
    static func stableName(_ name: String) -> String {
        guard let colon = name.firstIndex(of: ":"), name[..<colon].contains("/") else { return name }
        return URL(fileURLWithPath: String(name[..<colon])).lastPathComponent + name[colon...]
    }

    /// Numbers the regions of the functions that `runs` measured again, as one build. Every run numbers its own
    /// regions, so a function is the same one in two runs when its binary, name, file name and place among the
    /// functions with those three are. Throws ``MergeError/differentBuilds(_:)`` when the same function has a
    /// different number of regions, or other regions at other places, in two runs.
    static func renumber(_ runs: [[CoverageManifest.MeasuredFunction]]) throws -> Renumbering {
        var functions = [MeasuredCode.Function]()
        var spans = [[[Int]]?]()
        var numbers = [FunctionKey: (regions: Range<Int>, line: Int, spans: [[Int]]?)]()
        var maps = [[Int]]()
        // How many functions of one run share an identity, at most, in any run, so that every run tells a function
        // apart by line, or none does.
        let sharing = runs.reduce(into: [String: Int]()) { most, run in
            most.merge(Dictionary(run.map { (identity(of: $0), 1) }, uniquingKeysWith: +), uniquingKeysWith: max)
        }
        for run in runs {
            var occurrences = [String: Int]()
            var map = [Int]()
            for function in run {
                let id = Self.identity(of: function)
                let line = sharing[id, default: 0] > 1 ? function.line : nil
                let slot = "\(id)\u{0}\(line.map(String.init) ?? "")"
                let key = FunctionKey(binary: function.binary,
                                      name: Self.stableName(function.name),
                                      file: URL(fileURLWithPath: function.file).lastPathComponent,
                                      line: line,
                                      occurrence: occurrences[slot, default: 0])
                // Two functions that nothing tells apart can swap places between runs.
                if line != nil, occurrences[slot, default: 0] > 0 { throw MergeError.ambiguous(function.readableName) }
                occurrences[slot, default: 0] += 1
                let regions: Range<Int>
                if let known = numbers[key] {
                    // The same build has the same regions at the same places, which a changed function can keep the
                    // count of.
                    let sameSpans = known.spans == nil || function.spans == nil || known.spans == function.spans
                    guard known.regions.count == function.regions, known.line == function.line, sameSpans else {
                        throw MergeError.differentBuilds(function.readableName)
                    }
                    regions = known.regions
                } else {
                    let start = functions.last?.regions.upperBound ?? 0
                    regions = start..<start + function.regions
                    numbers[key] = (regions, function.line, function.spans)
                    functions.append(MeasuredCode.Function(name: function.readableName, file: function.file, line: function.line, regions: regions))
                    spans.append(function.spans)
                }
                map += Array(regions)
            }
            maps.append(map)
        }
        return Renumbering(functions: functions, spans: spans, maps: maps)
    }

    init(runs: [Run]) throws {
        self.runs = runs
        let settings = try Self.commonSettings(of: runs)
        self.settings = settings
        let renumbering = try Self.renumber(runs.map { $0.manifest.measured ?? [] })
        let code = MeasuredCode(functions: renumbering.functions)
        self.code = code
        let merged = Self.scenarios(of: runs, maps: renumbering.maps)
        scenarios = merged.scenarios
        scenarioCount = merged.scenarios.count
        repeatedCount = merged.repeated

        // Features written in the Swift DSL can share one file, and so one key.
        let byFeature = Dictionary(grouping: merged.scenarios) { FeatureID(key: $0.feature, line: $0.featureLine) }
        features = byFeature.keys.sorted().flatMap { key -> [FeatureScores] in
            let scenarios = byFeature[key] ?? []
            guard let first = scenarios.first else { return [] }
            let parts = CoverageScores.parts(of: scenarios.map { ($0.rule, $0.scenario) }, code: code, isRedundancy: settings.isRedundancy)
            return parts.map { FeatureScores(featureName: first.featureName, featureLine: first.featureLine, file: first.file, part: $0) }
        }
    }

    /// Prints each feature's and each Rule's summary, and its issues, as a compiler prints a warning or an
    /// error, with the feature file and line. Returns whether an issue is an error.
    func report(output: (String) -> Void) -> Bool {
        let repeated = repeatedCount == 0 ? "" : ", \(CoverageReport.count(repeatedCount, "scenario")) that ran again scored once"
        output("CucumberSwift coverage: \(CoverageReport.count(scenarioCount, "scenario")) from \(CoverageReport.count(runs.count, "run")) scored as one run\(repeated)")
        var hasError = false
        for name in splitSwiftFiles {
            output("warning: \(name) was recorded in more than one checkout folder by a CucumberSwift that didn't record "
                + "where a feature is from its project's root, so its features score apart. Run its tests again to merge them.")
        }
        for feature in features {
            let report = CoverageReport.report(feature.part,
                                               featureName: feature.featureName,
                                               featureLine: feature.featureLine,
                                               file: feature.file,
                                               settings: settings)
            output(report.summary)
            for issue in report.issues {
                hasError = hasError || issue.severity == .error
                output("\(issue.file?.path ?? ""):\(max(issue.line, 1)): \(issue.severity == .warning ? "warning" : "error"): \(issue.message)")
            }
        }
        return hasError
    }
}

// The key that names a feature in every run, whatever the checkout folder of a run (#599).
extension CoverageMerge {
    /// The files whose folder is a project's root folder.
    static let projectRootMarkers = ["Package.swift", ".git"]
    /// The extensions of the folders whose parent is a project's root folder.
    static let projectRootExtensions: Set<String> = ["xcodeproj", "xcworkspace"]

    /// What names a feature in every run, as a run records it: its ``featureKey(_:)``, or for a file outside a test
    /// bundle, such as the Swift file of a feature written in the Swift DSL, its path from the project's root folder:
    /// the nearest folder above it with a `Package.swift`, an Xcode project or workspace, or a `.git`. That path is
    /// the same in every checkout folder. A file in no project keeps its whole path.
    static func recordedFeatureKey(_ uri: String) -> String {
        let key = featureKey(uri)
        guard key == uri, let path = absolutePath(uri) else { return key }
        let fileManager = FileManager.default
        var folder = URL(fileURLWithPath: path).deletingLastPathComponent()
        while folder.path != "/" {
            let names = (try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? []
            if names.contains(where: { projectRootMarkers.contains($0) || projectRootExtensions.contains(URL(fileURLWithPath: $0).pathExtension) }) {
                return String(path.dropFirst(folder.path.count).drop { $0 == "/" })
            }
            folder.deleteLastPathComponent()
        }
        return key
    }

    /// The path of `uri` when it is an absolute path or a `file:` URL.
    private static func absolutePath(_ uri: String) -> String? {
        if uri.hasPrefix("/") { return uri }
        guard let url = URL(string: uri), url.isFileURL else { return nil }
        return url.path
    }

    /// The key of each feature that `runs` ran. A run from before CucumberSwift recorded the key names a file outside a
    /// test bundle by its whole path, as does a run whose source file wasn't in a project's folder. That path ends with
    /// the key that other runs record for the file, so those runs still merge.
    static func featureKeys(of runs: [Run]) -> (CoverageManifest.ScenarioRecord) -> String {
        let recorded = Set(runs.flatMap { $0.manifest.scenarios.compactMap(\.featureKey) }.filter { absolutePath($0) == nil })
        return { record in
            let key = record.featureKey ?? featureKey(record.feature)
            guard let path = absolutePath(key) else { return key }
            return recorded.filter { path.hasSuffix("/\($0)") }.max { $0.count < $1.count } ?? key
        }
    }
}

extension CoverageMerge {
    enum MergeError: Error, Equatable, CustomStringConvertible {
        case noRuns([String])
        case unreadable(String, String)
        case notMeasured(String, String)
        case differentBuilds(String)
        case differentSettings(String, String)
        case incomplete(String)
        case ambiguous(String)

        var description: String {
            switch self {
                case .noRuns(let folders):
                    "no run folder, run-<id> with a manifest.json, in \(folders.joined(separator: ", "))"
                case .unreadable(let folder, let reason):
                    "can't read the manifest of \(folder): \(reason)"
                case .notMeasured(let folder, let reason):
                    "\(folder) has no code coverage to score: \(reason)"
                case .differentBuilds(let function):
                    "the runs measured different builds: \(function) has other regions in each. Merge only the runs of one build."
                case .differentSettings(let first, let other):
                    "\(other) checks the scores against other levels, or measures other sources, than \(first). Set the same for every run."
                case .ambiguous(let function):
                    "\(function) can't be told from another function with the same name, file name and line, so the runs can't be matched. Merge only the runs of one build."
                case .incomplete(let folder):
                    "\(folder) has files but no manifest.json, so its run stopped before it finished. Run it again, or leave it out."
            }
        }
    }
}
