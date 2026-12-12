# Measuring code coverage

Score each feature's scenarios on how much of your code they test, and how much of it they test more than once.

## Overview

CucumberSwift measures the code that each scenario runs, and scores each feature when its last scenario finishes. Build the test target with code coverage, and CucumberSwift measures it:

```bash
swift test --enable-code-coverage
```

In Xcode, turn on the **Code Coverage** option of the scheme or test plan.

With Bazel, run `bazel coverage`, as <doc:Running-Tests-With-Bazel#Measure-code-coverage> shows.

The `CUCUMBER_COVERAGE` environment variable and `Cucumber.coverage` default to `auto`, which is `nil` for `Cucumber.coverage`. With `auto`, CucumberSwift measures coverage when the test binary is built with code coverage, and does nothing, with no message, when it isn't. In an Xcode UI test runner, whose app is named after its test target, such as `GreeterUITests-Runner.app`, `auto` also measures when an app that the tests launch was built with code coverage. CucumberSwift looks in the folder that contains the runner, and in the folders of the other apps installed on the iOS Simulator that runs it, at the app's executable and at the dylibs and frameworks inside the app. Set the variable to `YES` or `true` to always measure, and print the cause at the end of the run if the target has no code coverage. Set it to `NO` or `false` to never measure.

CucumberSwift prints each feature's scores when the feature finishes:

```
CucumberSwift coverage: Arithmetic: 71% of the code its scenarios ran (15 of 21 regions in 6 functions), 58% of all measured code
    Share  Own regions      Time  Scenario
      12%            2     0.10s  Adding two numbers (line 4)
      12%            2     0.02s  Subtracting a larger number (line 9)
      29%            6     0.01s  Dividing by zero (line 14)
      19%            4     0.02s  Classifying a small number (line 19)
```

A feature whose coverage is at or below 80% gets a warning on its `Feature:` line, with the functions whose code no scenario ran. Xcode shows the warning in the feature file, and `swift test` and `xcodebuild test` print it with the feature file and line:

```
/path/to/Features/Arithmetic.feature:1: warning: Feature coverage 71%: its scenarios ran 15 of the 21 regions in the 6 functions they entered (warning at or below 80%). Not run: Calculator.classify(Int), 5 regions, entered by the scenario at line 19; Calculator.divide(_: Int, by: Int), 1 region, entered by the scenario at line 14.
```

A warning doesn't fail a test. To fail the features with low coverage, set an error level, as <doc:#Fail-a-test-on-low-coverage> shows. Xcode's and `swift test`'s own coverage report for the whole run is unchanged.

### Find the issues in your tests

Each runner records a feature's issues in tests of its own, which run after the feature's scenarios. Their suite is named `Coverage scores`, and has two tests:

- `Coverage`, for the coverage warning or error.
- `Redundancy`, for the redundancy warning or error, and the warnings on the scenarios that add no coverage of their own.

The XCTest runner names the suite after the feature, such as `Checkout › Coverage scores`. The Swift Testing runner puts the `Coverage scores` suite inside the feature's suite. Both runners score a feature that you write in the Swift DSL, too. The XCTest runner names its suite after the feature, such as `Grading in Swift › Coverage scores`. The Swift Testing runner has one suite for all of those features, named `Swift DSL coverage scores`, because the plugin can't read them when the tests build. Each of its tests runs once for each feature, and Xcode lists each case under the feature's title. An error fails its test, and the scenarios pass or fail on their own steps. Each runner also prints each warning with its feature file and line. Swift Testing before Swift 6.3 can't record a warning, so the Swift Testing runner only prints it there.

With coverage off, the Swift Testing runner shows the `Coverage scores` tests as skipped, and the XCTest runner has no `Coverage scores` suite. With parallel testing, the XCTest runner scores nothing while it runs, because a feature can end after its worker's last test, where an error couldn't fail a test. <doc:#Merge-parallel-and-sharded-runs> scores the workers' runs together after the tests. The Swift Testing runner runs scenarios one at a time while coverage is on, as <doc:#Limits> describes.

### Set it in code

Set `Cucumber.coverage` to `true` or `false` in `setupSteps()`. It wins over the environment variable:

```swift
extension Cucumber: StepImplementation {
    public var bundle: Bundle { Bundle(for: MyFeatureTests.self) }

    public func setupSteps() {
        Cucumber.coverage = true
        // Your steps
    }
}
```

## Read a feature's scores

A feature's coverage is measured by how much of the code under test that its scenarios executed, as a percentage of the code in the covered functions. A scenario that calls `classify(_:)` with one number runs one of its cases, so the feature's coverage drops until another scenario runs the other cases, or this one does. Code in a function that no scenario entered doesn't lower the feature's coverage. The summary's second percentage counts all the code instead.

CucumberSwift counts code in regions, as Xcode's coverage report does. A region is a stretch of code that always runs as a whole, such as the body of an `if`.

Each scenario's share is its part of the feature's coverage, and the shares add up to it. A region that one scenario ran counts in full for that scenario. A region that several scenarios ran is split evenly between them. **Own regions** is the number of regions that no other scenario ran, and **Time** is how long the scenario took. A scenario with a large share and a short time tests a lot for its cost. A scenario with no own regions runs only code that other scenarios run too.

A scenario's regions include the code that its `BeforeScenario` and `AfterScenario` hooks run, and its time includes the time they take. The code that `BeforeFeature` and `AfterFeature` hooks run counts toward no scenario, because those hooks run once for the whole feature. Both the XCTest and Swift Testing runners count hooks this way.

The coverage message names up to 3 functions with code that no scenario ran, the most first, and the lines of the scenarios that entered each one. To raise the coverage, extend one of those scenarios or add a scenario that takes the other path.

### Score each Rule on its own

CucumberSwift scores the scenarios in each `Rule:` apart from the rest of the feature, and reports the Rule's scores on its `Rule:` line:

```gherkin
Feature: Arithmetic
  Scenario: Adding two numbers
    Given a calculator
    When I add 2 and 3
    Then the display shows "5"

  Rule: Numbers have names
    Scenario: Naming seven
      Given a calculator
      When I classify 7
      Then the display shows "small"
```

The feature's scores here count only "Adding two numbers", and the Rule's only "Naming seven". A feature with Rules can then have a coverage warning on one Rule and none on another. The summary names the Rule after its feature, such as `Arithmetic › Numbers have names`.

## Set the levels

Set each level to a percentage, or to `.off` for no warning or no error. A feature gets a coverage warning or error when its coverage, rounded to a whole percentage, is at or below the level, and a redundancy warning or error when its redundancy is at or above the level. Each setting has an environment variable too, which takes a number from 0 to 100, or `NO`. The first example's comments give each setting's environment variable and default, and a line that sets a default is commented out. <doc:Finding-Redundant-Scenarios> explains the redundancy and its levels.

### Use the defaults

The defaults warn and never fail a test. A warning at 80% coverage points to the features that leave code untested, and a warning at 30% redundancy points to the scenarios that repeat code. Neither score fails by default, because a feature can repeat code on purpose, such as to test boundary values, and an existing suite can take time to reach a coverage level. A build with code coverage uses every default below without any setting, so each line here is commented out:

```swift
public func setupSteps() {
    // Cucumber.coverage = nil                 // CUCUMBER_COVERAGE, default auto
    // Cucumber.coverageWarningLevel = 80      // CUCUMBER_COVERAGE_WARNING_LEVEL, default 80
    // Cucumber.coverageErrorLevel = .off      // CUCUMBER_COVERAGE_ERROR_LEVEL, default off
    // Cucumber.redundancy = true              // CUCUMBER_REDUNDANCY, default on
    // Cucumber.redundancyWarningLevel = 30    // CUCUMBER_REDUNDANCY_WARNING_LEVEL, default 30
    // Cucumber.redundancyErrorLevel = .off    // CUCUMBER_REDUNDANCY_ERROR_LEVEL, default off
    // Cucumber.redundantStepWarningLevel = 50 // CUCUMBER_REDUNDANT_STEP_WARNING_LEVEL, default 50
    // Your steps
}
```

### Fail a test on low coverage

Coverage only warns by default. Setting the coverage error level makes each runner fail a feature's `Coverage` test when the feature's coverage is at or below the level. With 50, a feature fails when its scenarios miss most of the code they enter, as CucumberSwift 6.8.0 did by default:

```swift
public func setupSteps() {
    Cucumber.coverageErrorLevel = 50
    // Your steps
}
```

> Note: The Swift Testing runner prints the errors of a feature whose `Coverage scores` tests don't run, such as when a run selects only some tests, and they fail no test. To record them in the test or suite that is running, set `Cucumber.coverageRecordsIssuesInSuites` to `true` in `setupSteps()`, or the environment variable `CUCUMBER_COVERAGE_RECORDS_ISSUES_IN_SUITES` to `YES`. Xcode stops the test process when a suite records an issue, so use this setting with `swift test`.

## Choose the code to measure

CucumberSwift measures your app's own code by default, so you don't need to set anything. It measures every source file built with code coverage, except 3 kinds of files:

- Your dependencies' files, such as the packages that SwiftPM and Xcode check out, and the files in `Pods` and `Carthage`.
- CucumberSwift's own files.
- Your tests' files.

Your tests' files are the test bundle's when your app or framework has a binary of its own, as in an Xcode project. With `swift test`, the test bundle contains all the code, so CucumberSwift leaves out the files in a `Tests` folder instead.

Set `Cucumber.coverageSources` only to measure fewer files, such as one module of a large app. It measures only the files whose path contains one of its strings:

```swift
public func setupSteps() {
    Cucumber.coverage = true
    Cucumber.coverageSources = ["Sources/Checkout", "Sources/Payments"]
    // Your steps
}
```

The environment variable `CUCUMBER_COVERAGE_SOURCES` takes the strings separated by commas.

## Code in another process

CucumberSwift measures the code of a process that your tests launch, such as an app under UI test, or a host app that loads a plugin built with code coverage. Launch the process with the environment that `Cucumber.coverageEnvironment(forProcess:)` returns. In a UI test, add it to the app's launch environment:

@TabNavigator {
@Tab("Swift Package Manager") {
<!-- swift-example: steps -->
```swift
#Given("the app is running") {
    let app = XCUIApplication()
    app.launchEnvironment.merge(Cucumber.coverageEnvironment(forProcess: "MyApp")) { _, new in new }
    app.launch()
}
```
}
@Tab("Carthage") {
<!-- swift-example: steps -->
```swift
Given("the app is running") { _, _ in
    let app = XCUIApplication()
    app.launchEnvironment.merge(Cucumber.coverageEnvironment(forProcess: "MyApp")) { _, new in new }
    app.launch()
}
```
}
}

For a process that you start with `Process`, merge the environment into the process's `environment` in the same way.

An app that an Xcode UI test launches needs build settings that turn on code coverage, `OTHER_SWIFT_FLAGS = -profile-generate -profile-coverage-mapping` and `OTHER_LDFLAGS = -fprofile-instr-generate`, with the scheme's code coverage option off. With that option on, Xcode sets `LLVM_PROFILE_FILE` in the app's environment to a file of its own, and replaces the one in `launchEnvironment`. Build the app into the folder that contains the UI test runner, as Xcode does, or install it on the iOS Simulator that runs the runner. Then the `auto` setting measures it, and the step definitions need no other setting. For an app that is in neither place, set `Cucumber.coverage = true` in `setupSteps()`. The run prints one line at its end when no raw profile reached the `processes` folder.

Build the code that the process runs with code coverage. The process itself doesn't need code coverage. A host app built without it can load a plugin built with it, and CucumberSwift measures the plugin. Call `coverageEnvironment(forProcess:)` in a step or a hook. It returns an empty environment when coverage is off, and the process then runs with its usual environment.

The environment sets `LLVM_PROFILE_FILE` to a file in the run's `processes` folder, named after the process and its process ID. The binaries in the process that were built with code coverage write their counters to that file while the process runs. CucumberSwift reads the file when each step starts and when it finishes. A process can run for several scenarios. CucumberSwift scores each scenario by the code that the process ran during it, so you don't need to relaunch the process for each scenario.

CucumberSwift finds the process's binaries in the folder that contains the test bundle, and in the folders where Xcode builds the products. Pass any other folder to `binariesIn:`. A binary that isn't in those folders isn't measured, and the run prints a line at its end with the folders it searched.

The scores, the warnings, the files and `cucumberswift-cli coverage merge` include the process's code in the same way as the test process's code. A step's code is the code that the process ran between the step's start and its end. A UI step can return before the app finishes the work that the step started. CucumberSwift reads the process's counters when each step starts. What the counters gained since the previous step ended counts toward that previous step, and toward its scenario. The same holds for a scenario's last step: the work the process does before the next scenario starts counts toward that scenario. After a feature's last scenario, CucumberSwift waits until the process's counters have not changed for 0.1 seconds, and for at most 1 second, and then reads them. That work counts toward the last scenario.

## Choose where the files go

CucumberSwift also writes each scenario's coverage to a file, for a coverage report of your own, whenever it measures coverage. It writes the files to `_cucumberCoverage` in the documents folder, or in the test's outputs folder under Bazel. On a Simulator, the documents folder is inside the Simulator. Each run first deletes the run folders in that default folder that started more than an hour earlier. Set `CUCUMBER_COVERAGE_PATH`, or `Cucumber.coveragePath`, to a folder you can collect, such as one under your home folder:

```bash
CUCUMBER_COVERAGE=YES CUCUMBER_COVERAGE_PATH="$HOME/coverage" swift test --enable-code-coverage
```

Each run writes a folder of its own, `run-<id>`, in that folder. The runs of a suite split across several machines can then be collected in one folder without overwriting each other. A folder that you set is never cleared.

A macOS UI test runner is sandboxed, and writes only inside its own container. A folder outside the container, such as one under your home folder, fails there. CucumberSwift then writes the files to `_cucumberCoverage` in the temporary folder, which is inside the container, and prints the folder that failed, the reason and the folder it used. Leave `CUCUMBER_COVERAGE_PATH` unset for a UI test, or set it to a folder inside the container.

## What a run writes

The run's folder has a `.profraw` file for each scenario and each binary built with code coverage, and a `manifest.json`. A file's name starts with the scenario's position in the run and its line, such as `S0003-L12-MyAppTests.profraw`. A run whose tests launch a process with `Cucumber.coverageEnvironment(forProcess:)` also has a `processes` folder, with one file for each launch.

The manifest lists the binaries, each scenario that ran with its feature, name, line, tags, time and files, and each feature's scores:

```json
{
  "binaries" : [ { "path" : "/path/to/MyAppTests.xctest/Contents/MacOS/MyAppTests", "uuid" : "…" } ],
  "features" : [ { "featureName" : "Checkout", "line" : 1, "scores" : { "coveredRegions" : 15, "regionsInFunctionsRun" : 21, … } } ],
  "scenarios" : [
    {
      "duration" : 0.42,
      "feature" : "file:///path/to/MyAppTests.xctest/Contents/Resources/Features/Checkout.feature",
      "featureName" : "Checkout",
      "line" : 12,
      "name" : "Pay with a gift card",
      "profiles" : [ "S0001-L12-MyAppTests.profraw" ],
      "tags" : [ "payments" ]
    }
  ],
  "version" : 1
}
```

Merge files with `llvm-profdata`, then report on the binary with `llvm-cov`. Both come with Xcode:

```bash
xcrun llvm-profdata merge S0001-L12-MyAppTests.profraw -o scenario.profdata
xcrun llvm-cov report /path/to/MyAppTests.xctest/Contents/MacOS/MyAppTests -instr-profile=scenario.profdata
```

## Merge parallel and sharded runs

Run `cucumberswift-cli coverage merge` after the tests to score the scenarios of several runs as one run. It reads each run's folder, such as the workers of a parallel run or the shards of a suite split across machines, and scores every feature and every Rule. It prints the same summaries and warnings as a run of all the scenarios one at a time:

```bash
CUCUMBER_COVERAGE=YES CUCUMBER_COVERAGE_PATH="$HOME/coverage" swift test --enable-code-coverage
swift run cucumberswift-cli coverage merge "$HOME/coverage"
```

The tool takes coverage folders, which hold the `run-<id>` folders, or run folders. It exits with status 1 when a score reaches an error level, so a script or our GitHub Actions CI workflow can fail on it. It exits with status 2 when it can't merge the runs, such as runs of two different builds or with different levels. Set the same levels for every run.

Collect the folders of all the shards on one machine before you merge them. A scenario that appears in two runs counts once. The same feature file in two test bundles, such as one in each Simulator, counts as one feature.

Add `--across-features` to also warn about the scenarios that scenarios of other features cover, as <doc:Finding-Redundant-Scenarios#Redundant-scenarios-across-features> shows.

Run the tool with your build tool:

| Build tool | Command |
|:--|:--|
| Swift Package Manager | `swift run cucumberswift-cli coverage merge <folder>` |
| Xcode and Carthage | `swift run --package-path <CucumberSwift checkout> cucumberswift-cli coverage merge <folder>` |
| Bazel | `bazel run @cucumberswift//cli:cucumberswift-cli -- coverage merge <folder>` |

The Swift Testing runner can't score scenarios that run at the same time in one process, because coverage counters are per process. To score a Swift Testing suite, run it one scenario at a time with `CUCUMBER_COVERAGE=YES`, or split it into shards, run them as separate processes, and merge them.

## Limits

The Swift Testing runner runs scenarios one at a time while coverage is on, as <doc:Running-Feature-Files-With-Swift-Testing#Run-scenarios-in-parallel> describes. With `auto`, coverage stays off when you turn on parallel testing, and CucumberSwift prints one line that says why. An explicit `true` runs the scenarios one at a time. The XCTest runner is not affected.

A feature whose scenarios run no measured code has no scores. Its summary says so, and it gets a coverage warning on its `Feature:` line, or on its `Rule:` line for a Rule. A UI test's app runs in another process, so its code is measured only when the test launches it as <doc:#Code-in-another-process> shows. Your tests' own files are not measured unless `Cucumber.coverageSources` names them, as <doc:#Choose-the-code-to-measure> shows. The warning gives both causes and tells you to set `Cucumber.coverageSources`. A run in which no scenario ran measured code also prints one line at its end with both causes. The summary, the warning and that line need scores: with the XCTest runner's parallel testing, or with a build whose coverage map CucumberSwift can't read, the run prints why it has no scores instead. To turn the warning off, set both coverage levels to `.off`, or set `CUCUMBER_COVERAGE` to `NO`. A `Cucumber.coverage = true` in `setupSteps()` overrides `CUCUMBER_COVERAGE`, so set `Cucumber.coverage = false` there instead.

The XCTest runner prints each warning on the command line with every Xcode version. With Xcode 26 and later it also records each warning in the feature's `Coverage` or `Redundancy` test, because the warning severity of `XCTIssue` needs Xcode 26. With an earlier Xcode, it records only the errors.

CucumberSwift reads version 7 of LLVM's coverage format, the one Xcode 26 writes, and prints the cause when a binary has another. It measures only the binaries built with code coverage, so it doesn't measure a prebuilt framework, such as a closed-source SDK.

CucumberSwift reads the counters of the binaries loaded in the test process, and of the processes that your tests launch with `Cucumber.coverageEnvironment(forProcess:)` on the same Mac. It doesn't read a process on a device. Without that environment, a UI test's app isn't in CucumberSwift's scores or files, but Xcode's own coverage report for the run includes the app when the test plan gathers coverage for it. With `swift test` or Bazel, a process that your tests launch has no coverage report of its own. CucumberSwift scores its code when the test launches it with `Cucumber.coverageEnvironment(forProcess:)`. For a coverage report from LLVM's tools instead, build the process with code coverage, set `LLVM_PROFILE_FILE` in its environment, and merge its files with `llvm-profdata`.
