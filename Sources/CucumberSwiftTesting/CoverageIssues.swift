//
//  CoverageIssues.swift
//  CucumberSwiftTesting
//

import Foundation
import Testing

extension Feature {
    /// Where a coverage issue about the feature goes: its feature file where you edit it, as the step
    /// failures do.
    var coverageIssueFile: URL? {
        URL(fileURLWithPath: sourcePath)
    }
}

extension CoverageIssue {
    /// Prints the issue with its feature file and line, as a compiler prints a warning, and records
    /// nothing: for a feature whose score tests don't run, such as one of the Swift DSL, or a run that leaves
    /// them out. Its scores are then reported after the feature's last scenario, where no test is running,
    /// and Xcode stops the test process when a suite records an issue (#509). An error doesn't fail a test then.
    ///
    /// With `asIssue`, it records the issue instead, and an error fails the test or the suite that is
    /// running. A warning doesn't fail it, and is printed too, as the XCTest runner prints it, because the
    /// test output shows a recorded warning only with the test. A feature's score tests record their issues so,
    /// and the feature's suite does with ``Cucumber/coverageRecordsIssuesInSuites`` on. Swift Testing before
    /// Swift 6.3 can't record a warning, so it only prints it.
    func record(asIssue: Bool = false, output: (String) -> Void = { print($0) }) {
        if severity == .warning || !asIssue {
            output(printedLine)
        }
        guard asIssue else { return }
        let location = SourceLocation(fileID: "Features/\(file?.lastPathComponent ?? "")",
                                      filePath: file?.path ?? "",
                                      line: max(line, 1),
                                      column: 1)
        #if compiler(>=6.3)
        Issue.record(Comment(rawValue: message), severity: severity == .warning ? .warning : .error, sourceLocation: location)
        #else
        if severity == .error {
            Issue.record(Comment(rawValue: message), sourceLocation: location)
        }
        #endif
    }
}
