# Scoring the code of an app that a macOS UI test launches

A macOS app, Greeter, and a UI test target, GreeterUITests, that runs `Tests/Features` against it with CucumberSwift
and XCUITest. The app runs in a process of its own and is built with code coverage by build settings. The UI test
runner is built without it, and is sandboxed.

The step definitions pass `Cucumber.coverageEnvironment(forProcess:)` to the app and leave `Cucumber.coverage` alone.
`mise run test-fixtures` checks that CucumberSwift still scored the Greeting feature, with more than 0% of the app's
code, so the `auto` setting measured because the app next to the runner is built with code coverage (#632).

The `environment` file sets `CUCUMBER_COVERAGE_SOURCES` to the app's folder, because CucumberSwift never measures the
files in its own checkout, which contains this fixture. It also sets `CUCUMBER_COVERAGE_PATH` to a folder outside the
runner's sandbox. The `ad-hoc-signing` file makes `mise run test-fixtures` sign the fixture ad hoc, so that Xcode
sandboxes the runner. The runner can't create that folder, so CucumberSwift writes the coverage files to the runner's
temporary folder and prints where they went.

Needs the Tuist version pinned in `.mise.toml`. Run every fixture with `mise run test-fixtures`.
