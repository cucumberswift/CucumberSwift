# Coverage scores of code in another process, with each runner

A plugin, `GreeterPlugin`, built with code coverage, and a host, `GreeterHost`, built without it. The host loads
the plugin and passes each line of its standard input to it. `GreeterXCTests` tests the plugin with CucumberSwift
and XCTest, and `GreeterSwiftTests` with Swift Testing. Both run the same `Greeting` feature: its Background
launches the host once, with the environment that `Cucumber.coverageEnvironment(forProcess:)` returns, and every
scenario sends it lines (#632). Two of its first three scenarios run the same code, so one is redundant. The last four send a line that the host works on 30 ms, 200 ms and 1 s after it replies, as an app does after a UI step returns, and the fourth after its last step, while an AfterScenario hook pauses. Each scenario then waits until after that time, so the work comes between two steps, and the scores credit it to the scenario.

`mise run test-fixtures` runs it with `--enable-code-coverage` (`swift-test-arguments`), and `expected-output`
lists the lines that show each runner scored the plugin's code, which ran only in the host, and left the
Background's code out of the redundancy.

The host is written in C, so that `cSettings` can build it without code coverage. The test targets don't depend on
the plugin, so the test bundle doesn't contain its code. They set `Cucumber.coverageSources`, because CucumberSwift
never measures the files in its own package folder, and this fixture is inside it.

macOS only. Needs Swift 6.1 or later. Run it with `mise run test-fixtures ProcessCoveragePackage`.
