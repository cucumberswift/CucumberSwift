# Broken feature files

Feature files with mistakes in them on purpose, run by both runners with the plugins on, to prove that
CucumberSwift reports each problem: `BrokenXCTestTests` runs them with CucumberSwift and XCTest, and
`BrokenSwiftTestingTests` with Swift Testing, through `CucumberSwiftTestingPlugin`. Both apply
`CucumberSwiftLint`.

Each target has the same three files:

- `Broken.feature`: a misspelt keyword, a step that no step definition matches, and a data table row
  with a cell too many. `CucumberSwiftLint` warns about each, and each runner fails the undefined step.
- `Unsupported.feature`: a `# language:` that Gherkin doesn't have. Each runner fails it as a Gherkin
  error. (`CucumberSwiftLint` only checks English feature files.)
- `FeatureHooks.feature`: a `BeforeFeature` hook calls `Scenario.state(_:)`, which needs a running
  scenario. Each runner fails the feature's first step with the same message at that step's line, and
  skips the next one.

- `Assertions.feature`: scenarios whose first step fails an assertion on purpose, with XCTest's `XCTAssert`
  (XCTest runner only), and Swift Testing's `#expect`, `#require` and `Issue.record`. Each runner fails that step
  once, with one issue for a failed `try #require`, and skips the next one. The `environment` file sets
  `SWIFT_TESTING_XCTEST_INTEROP_MODE=complete`, which a Swift Testing assertion needs to fail an XCTest step.
  Under `swift test` with Xcode 26.6, the Swift Testing runner never sees a failed `XCTAssert`, so
  `InteropModesTuist` checks that with `xcodebuild`.

Each target also has a `StepDefinitions.swift` with two step definitions whose regular expression doesn't
compile, one in a `String` and one a Cucumber expression with anchors. Each runner fails at their lines there,
with the same messages. (`CucumberSwiftLint` warns about the second.)

Its tests are meant to fail. `mise run test-fixtures` requires them to, and requires every warning in
`expected-warnings` and every failure in `expected-failures` to appear in the output, and no line of
`forbidden-output`: "An API was misused" there means the runner recorded the failed requirement twice.
Don't fix the feature files: change the expectations when CucumberSwift's messages change.

Needs Swift 6.1 or later. CI's "SwiftPM tests" job doesn't run it; the Fixtures job does, through
`mise run test-fixtures`.
