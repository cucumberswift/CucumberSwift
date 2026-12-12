# Scoring the code of an app that an iOS UI test launches

An iOS app, Greeter, and a UI test target, GreeterUITests, that runs `Tests/Features` against it with CucumberSwift
and XCUITest. The app runs in a process of its own and is built with code coverage by build settings. The UI test
runner is built without it.

The step definitions pass `Cucumber.coverageEnvironment(forProcess:)` to the app and leave `Cucumber.coverage` alone.
`mise run test-fixtures` checks that CucumberSwift still scored the Greeting feature, with more than 0% of the app's
code, so the `auto` setting measured because the app next to the runner is built with code coverage (#632).

The `environment` file sets `CUCUMBER_COVERAGE_SOURCES` to the app's folder, because CucumberSwift never measures the
files in its own checkout, which contains this fixture.

Runs on the iOS Simulator in `xcodebuild-destination`. Needs the Tuist version pinned in `.mise.toml`.
Run every fixture with `mise run test-fixtures`.
