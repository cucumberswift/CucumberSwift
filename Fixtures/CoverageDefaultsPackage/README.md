# Coverage scores in a Swift package, with each runner

A library, `Grades`, tested by `GradesXCTests` with CucumberSwift and XCTest, and by `GradesSwiftTests` with
Swift Testing. Both run the same `Grading` feature, which has 3 scenarios: 2 that run the same code, so one is
redundant, and 1 that takes another path. `mise run test-fixtures` runs it with `--enable-code-coverage`
(`swift-test-arguments`), and `expected-output` lists the lines that show each runner scored the feature in its
`Coverage` and `Redundancy` tests and printed its warnings.

Each test target also has `GradingInSwift`, a feature written in the Swift DSL with a Background and two scenarios
that run the same code. Both runners count the Background's code in the feature's coverage and leave it out of each
scenario's own code, as for a feature file, and `forbidden-output` fails the run if either reports the Background's
step as redundant (#647). The XCTest runner scores it in the `Coverage` and `Redundancy` tests of a `Grading in Swift › Coverage scores`
suite. The Swift Testing runner scores it in the same tests of its `Swift DSL coverage scores` suite, one case for
each feature.

Our nightly CI run also runs this package with `xcodebuild test -enableCodeCoverage YES` on an iOS, a tvOS and a
watchOS Simulator and on Mac Catalyst, to show that both runners score a feature there (#526).

The test targets set `Cucumber.coverageSources`, because CucumberSwift never measures the files in its own
package folder, and this fixture is inside it. A project that depends on CucumberSwift doesn't need it.

Needs Swift 6.1 or later. Run it with `mise run test-fixtures CoverageDefaultsPackage`.
