//
//  Step.swift
//  CucumberSwift
//
//  Created by Tyler Thompson on 4/7/18.
//  Copyright © 2018 Tyler Thompson. All rights reserved.
//

import Foundation
import XCTest

public class Step: CustomStringConvertible {
    public var description: String {
        "TAGS:\(tags)\n\(writtenKeyword): \(match)"
    }

    public var continueAfterFailure = true {
        willSet {
            testCase?.continueAfterFailure = newValue
        }
    }

    public var canExecute: Bool {
        execute != nil
            || executeSelector != nil
            || executeClass != nil
    }

    public private(set)  var match = ""
    public private(set)  var keyword: Keyword = []
    public internal(set) var tags = [String]()
    public internal(set) var scenario: Scenario?
    public internal(set) var dataTable: DataTable?
    public private(set)  var docString: DocString?
    public private(set)  var location: Lexer.Position
    public internal(set) var testCase: XCTestCase?

    typealias MatchesExpression = ((_ str: String) -> Bool)
    typealias Execute = ((_ match: String, _ steps: Step) throws -> Void)
    typealias AsyncExecute = @MainActor (_ match: String, _ steps: Step) async throws -> Void

    var result: Reporter.Result = .pending
    var execute: Execute?
    /// The body of an async step definition. `execute` then runs it and waits for it to finish.
    var executeAsync: AsyncExecute?
    var executeSelector: Selector?
    var executeClass: AnyClass?
    var executeInstance: NSObject?
    var matchesExpression: MatchesExpression?
    var errorMessage: String = ""
    /// Whether the step's `BeforeStep` hooks ran, so that its `AfterStep` hooks run only if they did. A step that
    /// doesn't run (skipped, after a failure, ambiguous or with no step definition) has no step hooks.
    var ranBeforeStepHooks = false
    var startTime: Date?
    var endTime: Date?
    var executionDuration: Measurement<UnitDuration> {
        // Converting to nanoseconds from seconds has a rounding error, so storing as nanoseconds is actually better.
        guard let start = startTime, let end = endTime else { return Measurement(value: 0, unit: .seconds) }
        if #available(iOS 13.0, macOS 10.15, tvOS 13, *) {
            return Measurement(value: end.timeIntervalSince(start) * 1_000_000_000, unit: .nanoseconds)
        } else {
            return Measurement(value: end.timeIntervalSince(start), unit: .seconds)
        }
    }
    var tokens = [Lexer.Token]()
    var sourceLine: Int?
    var sourceFile: StaticString?
    /// A step definition that matches this step: where it was registered, and what it matches and runs.
    /// One instance per registration, shared by every step it matches, so it can be counted once.
    final class Definition {
        let file: StaticString
        let line: Int
        let matches: MatchesExpression
        let execute: Execute?
        /// The body of an async step definition, which `execute` runs and waits for.
        let executeAsync: AsyncExecute?

        init(file: StaticString, line: Int, matches: @escaping MatchesExpression, execute: Execute?, executeAsync: AsyncExecute? = nil) {
            self.file = file
            self.line = line
            self.matches = matches
            self.execute = execute
            self.executeAsync = executeAsync
        }
    }
    /// Every step definition that matches this step. A step that more than one step definition
    /// matches is ambiguous: it fails and runs none of them.
    var matchingDefinitions = [Definition]()
    var isAmbiguous: Bool { matchingDefinitions.count > 1 }
    /// The language of the feature file the step comes from. Its keyword is named in this language, not in
    /// the one the lexer last read, which is the last feature file's.
    let language: Language
    /// The step's keyword as written in its feature file: `Dado` rather than the language's last form for
    /// it, `Dadas`, and `And` or `But` rather than the keyword it continues, which ``keyword`` also holds.
    /// Readable test names, XCTest activities, reports and messages show it.
    var writtenKeyword: String {
        keyword.written(in: language)
    }
    /// The step's ``keyword`` named in its feature file's language, by the language's last form for it and,
    /// for an `And` or `But` step, by the keyword it continues. Only camel-case test names use it, so that
    /// they keep the names tests already have.
    var keywordText: String {
        keyword.toString(in: language)
    }

    /// A step parsed from a feature file. Steps are built straight after their file is lexed, so the lexer's
    /// language is still that file's.
    init(with node: AST.StepNode, language: Language = Scope.language) {
        self.language = language
        let content = StepNodeContent(node)
        location = content.location
        tokens = content.tokens
        keyword = content.keyword
        match = content.match
        docString = content.docString
        if !content.tableRows.isEmpty {
            dataTable = DataTable(content.tableRows)
        }
    }

    /// A step written in the Swift DSL, whose keywords are English.
    init(with execute: @escaping (([String], Step) -> Void), match: String?, position: Lexer.Position) {
        language = .default
        location = position
        self.match ?= match
        self.execute = { _, step in
            // Steps built this way come from the Swift DSL, which has no regex and therefore no
            // capture groups. Passing "" to `matches(for:)` here used to compile an empty pattern
            // on every execution, which always throws and always yielded [] anyway.
            execute([], step)
        }
    }

    /// A step that runs what `step` runs, with no scenario and no result yet, for a scenario of the Swift DSL
    /// that runs its Background's steps as its own.
    init(copying step: Step) {
        language = step.language
        location = step.location
        match = step.match
        keyword = step.keyword
        tags = step.tags
        dataTable = step.dataTable
        docString = step.docString
        tokens = step.tokens
        sourceLine = step.sourceLine
        sourceFile = step.sourceFile
        continueAfterFailure = step.continueAfterFailure
        execute = step.execute
        executeAsync = step.executeAsync
        executeSelector = step.executeSelector
        executeClass = step.executeClass
        executeInstance = step.executeInstance
        matchesExpression = step.matchesExpression
        matchingDefinitions = step.matchingDefinitions
    }

    func addPrimaryKeyword(_ keyword: Keyword) throws {
        guard Keyword.primaryKeywords.contains(keyword) else {
            throw Keyword.KeywordError.notPrimaryKeyword
        }
        self.keyword = self.keyword.adding(keyword)
    }

    func toJSON() -> [String: Any] {
        [
            "result": ["status": "\(result)", "error_message": errorMessage, "duration": executionDuration.converted(to: .nanoseconds).value],
            "name": "\(match)",
            "keyword": "\(writtenKeyword)"
        ]
    }
}

