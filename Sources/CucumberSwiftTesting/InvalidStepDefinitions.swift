//
//  InvalidStepDefinitions.swift
//  CucumberSwiftTesting
//
// A step definition whose regular expression doesn't compile can never match. As in CucumberSwift, the
// runner reports it where it is written, in the test for the feature files.

import Testing

extension Cucumber {
    struct InvalidDefinition {
        let message: String
        let file: String
        let line: Int
    }

    private static func sourceLocation(writtenIn file: String, line: Int) -> SourceLocation {
        SourceLocation(writtenIn: file, line: line, folder: "StepDefinitions")
    }

    /// Reports a step definition whose regular expression doesn't compile, at the line where it is written.
    /// One written while `setupSteps()` runs, or outside any test, waits for the Gherkin test, since an issue
    /// recorded outside a test reaches none. One written anywhere else, such as in a step, fails the running
    /// test now.
    func recordInvalidDefinition(_ message: String, file: String, line: Int) {
        if isLoadingStepDefinitions || Test.current == nil {
            invalidDefinitions.append(.init(message: message, file: file, line: line))
        } else {
            Issue.record(Comment(rawValue: message), sourceLocation: Self.sourceLocation(writtenIn: file, line: line))
        }
    }

    /// Records an issue at each step definition whose regular expression doesn't compile, where it is
    /// written, as CucumberSwift's `testGherkin()` fails there. The generated Gherkin test calls it.
    ///
    /// Call it in a running test: an issue recorded outside one fails no test. It calls `setupSteps()` first
    /// if that hasn't run yet. Each call reports every step definition `setupSteps()` wrote again, so call it
    /// once per run.
    public func reportInvalidStepDefinitions() {
        loadStepDefinitions()
        for definition in invalidDefinitions {
            Issue.record(Comment(rawValue: definition.message),
                         sourceLocation: Self.sourceLocation(writtenIn: definition.file, line: definition.line))
        }
    }
}
