//
//  CoverageRecorder+Folder.swift
//  CucumberSwift
//
//  Where a run's coverage files go when the coverage folder can't be written.
//

import Foundation

extension CoverageRecorder {
    /// The folder a run writes to, with what to say about it.
    struct RunFolder {
        let folder: URL
        /// Where the files went, when the folder asked for couldn't be made and the fallback was used.
        let notice: String?
        /// Why the folder asked for couldn't be made, when the fallback couldn't be used either.
        let problem: String?
    }

    /// A note for the run's end, when a process was registered and no raw profile reached its folder: the process wasn't
    /// built with code coverage, or Xcode replaced `LLVM_PROFILE_FILE`, as it does for an app that a UI test launches
    /// when the scheme's code coverage option is on.
    var emptyProfilesNote: String? {
        guard let folder = processProfilesFolder,
              (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.isEmpty ?? true else { return nil }
        return "No raw profile reached \(folder.path). A process that wasn't built with code coverage writes none. With code"
            + " coverage turned on in the Xcode scheme, Xcode replaces the LLVM_PROFILE_FILE that"
            + " Cucumber.coverageEnvironment(forProcess:) returns for an app that a UI test launches. Build the process with"
            + " code coverage, and turn that option off in the scheme."
    }

    /// Creates the run's folder, `run-<id>`, in `coverageFolder`. When that fails, as it does for a UI test runner that
    /// is sandboxed and writes only inside its container, it creates the folder in `fallback` instead, and says where
    /// the files went. With no `fallback`, or when the fallback fails too, the problem says why the first folder
    /// couldn't be made.
    static func makeRunFolder(in coverageFolder: URL, runID: String, fallback: URL?) -> RunFolder {
        let wanted = coverageFolder.appendingPathComponent("run-\(runID)")
        let fileManager = FileManager.default
        do {
            try fileManager.createDirectory(at: wanted, withIntermediateDirectories: true)
            return RunFolder(folder: wanted, notice: nil, problem: nil)
        } catch {
            let reason = error.localizedDescription.trimmingCharacters(in: CharacterSet(charactersIn: "."))
            let problem = "Couldn't create \(wanted.path): \(reason)"
            guard let fallback else { return RunFolder(folder: wanted, notice: nil, problem: problem) }
            let used = fallback.appendingPathComponent("run-\(runID)")
            guard (try? fileManager.createDirectory(at: used, withIntermediateDirectories: true)) != nil else {
                return RunFolder(folder: wanted, notice: nil, problem: problem)
            }
            let notice = "\(problem). A test runner that is sandboxed, such as a UI test runner, writes only inside its own"
                + " container. The coverage files went to \(used.path) instead."
            return RunFolder(folder: used, notice: notice, problem: nil)
        }
    }
}
