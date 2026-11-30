# XCTest's interop modes with the Swift Testing runner, in one Tuist project

A macOS test target, `InteropSwiftTests`, runs `SwiftTests/Features` with Swift Testing, through the
`CucumberSwiftTesting` product and the `CucumberSwiftTestingPlugin` build tool plugin. Its first step fails an
XCTest assertion, and the next step prints the interop mode it ran with. `LintCheck.feature` shows that
`CucumberSwiftLint` runs on the target, as in every fixture.

`Modes.xctestplan` runs the tests twice, with `SWIFT_TESTING_XCTEST_INTEROP_MODE` set to `complete`, then to
`limited`. CucumberSwift never sets the mode, so the test plan does:

- `complete` reports the failed `XCTAssert` as a failure, which fails its step. The next step never runs, so
  the mode never appears in the output (`forbidden-output`), and the tests fail (`expected-failures`).
- `limited` reports it as a warning, which stays on the test. The step passes, and the next step runs and
  prints `limited` (`expected-output`).

With Xcode 26.6, `swift test` never shows the Swift Testing runner a failed `XCTAssert`, so this fixture runs with
`xcodebuild`. It needs Xcode 26.4 or later, the first Xcode with XCTest's interop mode, and the Tuist version pinned
in `.mise.toml`. Run every fixture with
`mise run test-fixtures`.
