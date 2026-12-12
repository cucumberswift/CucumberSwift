# Running tests in Xcode

Set up Xcode for CucumberSwift, use its plugins to check and fix your feature files and step definitions, and run your scenarios.

## Overview

Set up an Xcode project for CucumberSwift, use its plugins, and run your scenarios in Xcode and on a build server.

The plugins are optional. Add them when they help, for example once your project has more than a few feature files. They check your feature files while you build, fix misspelt keywords, convert step definitions to macros, and run feature files with Swift Testing.

## Set up Xcode for CucumberSwift

To run scenarios, you need only to add CucumberSwift to your project and turn off parallel testing. The other settings in this section are optional, and you make them once.

### Add CucumberSwift to your project

Add the CucumberSwift package to your project with **File > Add Package Dependencies…**, and add the `CucumberSwift` library to your test target. <doc:SPM-Step-By-Step> walks through it, with a `Features` folder, a first feature file and its step definitions. <doc:Matching-Steps> has every way to match a step.

Add CucumberSwift with Swift Package Manager to get the plugins. With Carthage, your tests run in the same way, but Carthage can't deliver Swift package plugins. A Carthage project checks its feature files with a Run Script build phase instead, as <doc:Checking-Feature-Files#Check-feature-files-in-a-Carthage-project> shows.

### Turn off parallel testing

Turn off parallel testing for your test target. Choose **Product > Test Plan > Edit Test Plan**, select **Options…** next to your test target, and set **Parallelization** to **Disabled**. Xcode turns parallel testing on for new test targets, and by default CucumberSwift's scenarios don't run correctly in parallel. Leave **Automatically include new tests** on, because CucumberSwift creates its tests while they run. <doc:SPM-Step-By-Step> shows the setting. <doc:Running-Scenarios-In-Parallel> describes an experiment that lets Xcode hand each scenario to 1 worker.

### Choose the plugins

CucumberSwift comes with 4 Swift package plugins of 2 kinds. Some run by themselves, and you run the others:

- **Build tool plugins run by themselves.** `CucumberSwiftLint` and `CucumberSwiftTestingPlugin` run on every build of a target you add them to. You add each one to a target yourself, because Xcode doesn't let a package apply a plugin to your targets.
- **Command plugins run only when you choose them.** Fix Feature Files and Convert to Gherkin Macros are commands on the project's menu as soon as the package is added, and they never run on a build.

| Plugin | Kind: when it runs | What it does | What you do | Needs |
|---|---|---|---|---|
| `CucumberSwiftLint` | Build tool plugin: on every build of a target you add it to | Checks feature files and step definitions | Add it to each test target with feature files (recommended) | Xcode 16.0 |
| `CucumberSwiftTestingPlugin` | Build tool plugin: on every build of a target you add it to | Generates Swift Testing tests from feature files | Add it to a target that runs feature files with Swift Testing | Xcode 16.3 |
| Command: Fix Feature Files | Command plugin: only when you choose it | Fixes misspelt keywords in feature files | Choose it on the project's menu when you want it | Xcode 16.0 |
| Command: Convert to Gherkin Macros | Command plugin: only when you choose it | Rewrites step definitions and hooks as macros | Choose it on the project's menu when you want it | Xcode 16.3 and the `Macros` trait |

Xcode 16.0 to 16.2 read a manifest without `CucumberSwiftTestingPlugin` and Convert to Gherkin Macros, so these 2 don't appear there.

<doc:Checking-Feature-Files> explains how to add `CucumberSwiftLint` to a test target, what it checks, and how to fix what it finds with **Fix Feature Files**.

### Trust the plugins

The first time Xcode builds a target that uses a package plugin, the build stops with an error saying that the plugin must be enabled before it can be used. Xcode doesn't open a dialog by itself. Click the error in the Issue navigator, choose **Trust & Enable**, and build again.

![Xcode's dialog: Plugin "CucumberSwiftLintPlugin" from package "CucumberSwift" must be enabled before it can be used. Enable it now? With Trust & Enable and Cancel buttons.](BuildToolPlugins-Trust.png)

Macros, such as the step definition macros, need the same. Until you enable them, the Issue navigator shows a warning that the macro must be enabled, and each macro in your code shows an error that its implementation couldn't be found. Click the warning and choose **Trust & Enable**, and the errors go away.

![Xcode after converting step definitions, before the macros are enabled. The Issue navigator shows, outlined in red, the warning: Macro "CucumberSwiftMacrosPlugin" from package "CucumberSwift" must be enabled before it can be used in support of editor functionality. Each of #Given, #When and #Then shows the error: External macro implementation type 'CucumberSwiftMacrosPlugin.StepDefinitionMacro' could not be found.](ConvertToGherkinMacros-EnableMacros.png)

![Xcode's dialog: Macro "CucumberSwiftMacrosPlugin" from package "CucumberSwift" must be enabled before it can be used. Enable it now? With Trust & Enable and Cancel buttons.](ConvertToGherkinMacros-TrustMacros.png)

`swift build` and `swift test` don't ask. On a build server, where nobody can answer, pass `-skipPackagePluginValidation` and `-skipMacroValidation` to `xcodebuild` instead.

A command plugin instead asks for permission to change files in your project each time you run it. You can tell Xcode not to ask again.

### Highlight feature files

Xcode shows `.feature` files as plain text. To highlight them, install the Gherkin grammar for Xcode that comes with CucumberSwift. It colors keywords, tags, comments, strings, doc strings, `<placeholders>`, table separators and numbers, but only English keywords. CucumberSwift also comes with code snippets for a feature, a scenario and a scenario outline. A script that you run once installs both. They aren't part of the library, and the script changes nothing in Xcode itself. It copies files into your home folder.

![A feature file in Xcode with Gherkin highlighting: the tags, comment, and keywords such as Feature, Background, Scenario Outline, Given, When, Then and Examples are colored, as are the <placeholders>, the string, the table separators and the numbers.](HighlightFeatureFiles.png)

The highlighting relies on how Xcode loads grammars and plug-ins in a way that Apple doesn't document. So a future version of Xcode could stop highlighting your feature files. Your tests aren't affected either way.

To install it, run the script from a copy of the CucumberSwift repository:

```bash
git clone --depth 1 https://github.com/cucumberswift/CucumberSwift.git
CucumberSwift/Tools/Xcode/gherkin-highlighting.sh install
```

Then quit and reopen Xcode. Xcode asks whether to load an unexpected code bundle, the Gherkin plug-in. The plug-in contains only data and no code. Choose **Load Bundle**. Xcode asks again after each Xcode update.

Feature files then open as Gherkin. In the File inspector (View ▸ Inspectors ▸ File), their type is **Default - Gherkin Query Document**. A feature file that Xcode opened before keeps its old type, Default - Plain Text. To set it once, select the file, choose **Gherkin Query Document** as its type in the File inspector, then close the file and open it again.

You can also choose Gherkin for the open file under Editor ▸ Syntax Coloring.

To add a snippet, open the Library in a feature file (View ▸ Show Library, or ⇧⌘L), search for `Gherkin`, and double-click the snippet or drag it into the file. Press Tab to move between its placeholders. Xcode doesn't offer code completion in feature files, so the snippets' completion shortcuts don't work there.

The script installs these items:

- `~/Library/Developer/Xcode/Plug-ins/Gherkin.ideplugin`, the plug-in that tells Xcode that `.feature` files are Gherkin
- `~/Library/Developer/Xcode/Specifications/Gherkin.xclangspec`, the grammar
- 3 snippets in `~/Library/Developer/Xcode/UserData/CodeSnippets`

To remove them, run the script with `uninstall`, then quit and reopen Xcode. To see which of them are installed, run it with `status`. It lists each item as installed or not, and changes nothing:

```bash
CucumberSwift/Tools/Xcode/gherkin-highlighting.sh uninstall
CucumberSwift/Tools/Xcode/gherkin-highlighting.sh status
```

## Convert to Gherkin Macros

The **Convert to Gherkin Macros** command rewrites your existing step definitions, written with ``Given`` and the like, as step definition macros. It changes only the step definitions that it can convert exactly. It marks and lists each one that it leaves, with the reason. The command needs the `Macros` trait on for CucumberSwift. See <doc:Using-Step-Definition-Macros#Set-up-an-Xcode-project>.

Here are step definitions written without macros:

![Step definitions in Xcode before the command: Given, When and Then, each with a closure that reads its parameters from match, and a last Then that passes match to print.](ConvertToGherkinMacros-Before.png)

In Xcode, right-click the project or package in the Project navigator, and choose **Convert to Gherkin Macros** under CucumberSwift:

![The Project navigator's shortcut menu for a project, with Convert to Gherkin Macros and Fix Feature Files in its CucumberSwift section.](ConvertToGherkinMacros-Menu.png)

Choose the targets whose Swift files to convert, and click **Run**. To convert only a file or a folder of a target, add an argument first. See <doc:Running-Tests-In-Xcode#Convert-a-file-a-folder-or-everything>.

![The Convert to Gherkin Macros dialog, listing the project and its test target, with Cancel and Run buttons.](ConvertToGherkinMacros-Dialog.png)

Xcode asks for permission to change files in your project. Choose **Allow Command to Change Files**, or select **Don't ask again** first:

![Xcode's alert: 'Convert to Gherkin Macros' wants to change files in your project, with the command's reason, a Don't ask again checkbox, and Allow Command to Change Files, Show Command and Cancel buttons.](ConvertToGherkinMacros-Permission.png)

The command rewrites each step definition that it can. Each closure takes the pattern's parameters as typed arguments. The step definition that it leaves has a `#warning` that says why:

![The same step definitions after the command: #Given, #When and #Then with typed arguments, such as (number: Int), and a #warning before the last Then: Convert to Gherkin Macros by hand: it passes match on to other code.](ConvertToGherkinMacros-After.png)

The first time you build the converted code, enable the macros, as in <doc:Running-Tests-In-Xcode#Trust-the-plugins>.

### Convert a file, a folder or everything

The command converts every target by default, and the diff for a large project can be too big to review at once. To narrow it, use the `--target` and `--path` options. You can repeat each one:

| To convert | In Terminal, in the package's folder |
|---|---|
| Every target | `swift package convert-to-gherkin-macros` |
| 1 target | `swift package convert-to-gherkin-macros --target MyAppTests` |
| 1 file | `swift package convert-to-gherkin-macros --path Tests/MyAppTests/CartSteps.swift` |
| 1 folder | `swift package convert-to-gherkin-macros --path Tests/MyAppTests/Checkout` |
| Several | `swift package convert-to-gherkin-macros --path Tests/MyAppTests/Cart --path Tests/MyAppTests/Checkout` |
| A folder of 1 target | `swift package convert-to-gherkin-macros --target MyAppTests --path Tests/MyAppTests/Checkout` |

A folder converts the Swift files under it. A path is relative to the package or project folder, or absolute, and must be inside that folder. If a path is outside the folder, doesn't exist, or isn't a Swift file or a folder, the command stops, names the path and changes nothing. It stops in the same way for a folder with no Swift files, and for `--path` or `--target` with no value after it. With `--target` and `--path` together, the command converts only the files under the paths that belong to the targets. A path with no files in those targets stops the command, and the command names the path.

Add `--dry-run` to any of these to report what the command would do without changing a file. It reports the same files that it would change. The command needs permission to change files in your project or package. Xcode asks before it runs, and `swift package` asks in Terminal. Or you can pass `--allow-writing-to-package-directory`. A script needs it even for `--dry-run`. The command first checks that your project is set up for the macros.

In a project with many step definitions, convert them gradually, 1 folder or feature at a time, with `--dry-run` first. Commit each conversion on its own, after you build and run your tests. Each diff is then small enough to review, and a step definition that needs converting by hand doesn't hold up the rest.

#### From Xcode

Xcode passes the command the targets you choose in its dialog, and what you add under **Arguments**. It doesn't pass the files or folders selected in the Project navigator, so you can't convert a file or folder by selecting it. Without arguments, Xcode converts every Swift file of each target you choose.

To narrow a conversion in Xcode, follow these steps:

1. Select the project or package, or the target that contains the file or folder.
2. In the command's dialog, open **Arguments**, click **+**, and type `--path` followed by a path relative to the project folder, such as `--path Tests/MyAppTests/Checkout`.
3. Keep the argument's checkbox ticked. To report only, add `--dry-run` in the same way.

To convert every file of the targets again, untick the argument.

This dialog converts 1 file, `Tests/StepDefinitionMacrosPackageTests/StepDefinitions.swift`, and only reports what it would do:

![The Convert to Gherkin Macros dialog for a package and its test target, with the Arguments list open and 1 ticked argument: --path Tests/StepDefinitionMacrosPackageTests/StepDefinitions.swift --dry-run.](ConvertToGherkinMacros-Arguments.png)

Xcode shows the command's report, with the line for each step definition and the total, in the Report navigator (**⌘9**), under the plug-in command's entry.

Xcode can't convert a file that isn't in a target you chose, because `--path` only narrows the chosen targets, and a path with no files in them stops the command. For that, or to run the command in a script, use Terminal.

### What it converts

The command converts hook calls, such as `BeforeScenario { … }`, to their macros. The macros take the same arguments and closure, and expand back to the call. The command doesn't convert a hook call that passes a function, or an argument that the macros don't take.

It also converts the step definitions of every macro keyword, including localized ones such as ``ES_Dado``. A step definition can have a trailing closure or `callback:`. Its pattern can be a string literal, with or without `as CucumberExpression` (the macro adds it itself), or a regex literal.

The command converts a step definition when its closure reads each parameter from `match` in its first statements, in the pattern's order, and uses `match` for nothing else. Reads such as `let count = try match.first(\.int)` and `let count: Int = match[\.int, index: 0]` qualify. Those statements become the closure's arguments, and the macro expands to the same step definition as the original call. If you wrote a type on a read, the type stays. Otherwise the argument gets the type that the pattern gives. Comments, formatting, a capture list, `async`, `throws` and other attributes stay as they are. The command adds `import CucumberSwiftMacros`, or `CucumberSwiftTestingMacros`, when the file doesn't import it.

### Before it changes anything

The command checks your project's setup first, and changes nothing until the project is ready:

- **The `Macros` trait must be on for CucumberSwift.** The command reads and writes Swift code with swift-syntax, and swift-syntax comes only with the trait. With the trait off, the command can't run. It stops, and its message is the first thing you see. The message gives the exact change for the kind of project it finds: a Swift package (the trait on the dependency, with `swift-tools-version` 6.1 or later), a Tuist project (`Project.swift`), or an Xcode project (the package's trait setting with Xcode 26.4 or later, or the local `MacrosTrait` package before it). When it can't tell which kind, it lists them all.
- **Each target it converts must depend on the macros product.** A target that depends on `CucumberSwift` but not on `CucumberSwiftMacros`, or on `CucumberSwiftTesting` but not on `CucumberSwiftTestingMacros`, stops the command, and the command names the target and says what to add. The converted step definitions couldn't compile without it.

The command never edits `Package.swift`, `Project.swift` or the Xcode project. Turning the trait on and adding the product are changes that you make once, as in <doc:Using-Step-Definition-Macros#Set-up-a-Swift-package>, <doc:Using-Step-Definition-Macros#Set-up-an-Xcode-project> or <doc:Using-Step-Definition-Macros#Set-up-a-Tuist-project>. When it stops for either reason, it exits with an error, so a script can tell.

In each file that it converts, the command imports the macros module for you: `CucumberSwiftMacros` after the file's import of `CucumberSwift`, or `CucumberSwiftTestingMacros` after its import of `CucumberSwiftTesting`. It keeps the import of the runner, because the macros module re-exports it, and adds nothing to a file that imports the macros module already.

### Converting regex literals

A step definition with a regex literal, `#/…/#` or `/…/`, keeps the regex literal. The macros take it as it is (see <doc:Using-Step-Definition-Macros#Regex-literals>), so the step matches exactly the steps it matched before. The closure must read each capture group in its first statements, in any order, by number or by a named group's name. Reads such as `let count = match.1`, `let city: Substring = match.output.2` and `let city = match.city` qualify. Those statements become the closure's arguments. Each argument gets the capture's type in the regex's `Output`: `Substring`, or `Substring?` for a group that may not take part in the match. A group that the closure doesn't read becomes an argument named `_`:

<!-- swift-example: steps -->
```swift
// Before
Given(#/^I have (\d+) cukes( today)?$/#) { match, _ in
    let count = match.1
    basket.add(Int(count) ?? 0, to: "basket")
}

// After
#Given(#/^I have (\d+) cukes( today)?$/#) { (count: Substring, _: Substring?) in
    basket.add(Int(count) ?? 0, to: "basket")
}
```

A regex literal needs iOS 16, macOS 13, tvOS 16 or watchOS 9 with or without the macros, so the code around it already has the `@available` that the macro needs. The command leaves a regex as it is if its syntax changes how its groups are numbered or what captures, such as `(?|…)` or the `n` and `x` options. It can't give each capture group its type then.

### What it leaves

The command leaves a step definition unchanged, and lists it with its reason, in these cases:

- Its closure reads `match` in a way the macro can't. It passes `match` on to other code, reads `match.allParameters`, or reads a parameter after other code. Or it reads parameters in an order other than the pattern's, reads by position a parameter type that the pattern has once, or reads with `first` one that the pattern has more than once.
- Its pattern isn't a string literal or a regex literal, has a mistake that the macro would report, or is a regex literal whose capture groups the command can't read.
- Its closure is the deprecated `[String]` closure, uses `$0` and `$1`, or is a function or a selector.
- It declares a type other than the one that the pattern gives, including for a capture group, or it doesn't read a custom parameter type. The macro's closure then couldn't be given its type.
- The file declares a function, variable, type or parameter with the keyword's name where the call is, so the call may not be a step definition or hook. Or the file imports neither CucumberSwift nor CucumberSwiftTesting, or imports both.
- A hook passes a function instead of a closure, or an argument that the macros don't take.

The command puts a `#warning` before each one that stands alone as a statement. The compiler then points to it in Xcode's issue navigator and in the build output, and you can convert it by hand:

<!-- swift-example: steps -->
```swift
#warning("Convert to Gherkin Macros by hand: it passes match on to other code")
When("I pass match on") { match, _ in
    print(match)
}
```

Running the command again doesn't add a second warning, and a warning goes away when you delete it. If your build treats warnings as errors, convert these step definitions or delete their warnings first. A call that may not be a step definition, because the file declares something with the keyword's name, gets no warning.

The command prints a line for each step definition that it found, with the file's absolute path and line, and a total:

```
/Users/me/MyApp/Tests/MyAppTests/Steps.swift:7: converted Given("I have {int} cukes in my {string}")
/Users/me/MyApp/Tests/MyAppTests/Steps.swift:12: left unchanged When("I pass match on"): it passes match on to other code
Converted 1 step definition and 1 hook in 1 of 4 Swift files. Left 1 unchanged, 1 marked with #warning.
```

Review the result with your version control before you commit it, and build your tests: a macro reports a mistake the original only found when the tests ran.

## CucumberSwiftTestingPlugin

`CucumberSwiftTestingPlugin` runs your feature files with Swift Testing instead of XCTest, in a unit test target. Each time the target builds, the plugin reads the target's `.feature` files and generates a Swift Testing test for each scenario. The `CucumberSwiftTesting` runner runs those tests. The plugin needs Xcode 16.3 (Swift 6.1) or later. It doesn't need the `Macros` trait, though the runner's step definition macros do.

Add the plugin to the test target that has the feature files:

- In an Xcode project, select the test target, open **Build Phases**, expand **Run Build Tool Plug-ins**, click **+** and choose **CucumberSwiftTestingPlugin**. Then add your `Features` folder to the target.
- In a Swift package, add `.plugin(name: "CucumberSwiftTestingPlugin", package: "CucumberSwift")` to the test target's `plugins`.
- In a project that Tuist generates, add `.package(product: "CucumberSwiftTestingPlugin", type: .plugin)` to its `dependencies`.

Keep `CucumberSwiftLint` on the target too. It checks the same feature files, as <doc:Checking-Feature-Files> describes.

The tests need the plugin. Without it, there are no tests to run. <doc:Running-Feature-Files-With-Swift-Testing> sets up the runner, and describes how to write step definitions for it and run its scenarios.

## Run the tests

Press ⌘U to run the tests. CucumberSwift reads your feature files when the test bundle starts, and creates the tests then. So Xcode's test navigator shows them only after the first run. By default, each scenario becomes a test class named after its feature and scenario, such as `Checkout › Pay with a gift card`, and each of its steps becomes a test in that class, such as `3 › Then the order total is 99`. The steps are numbered so that they run in the order of the feature file. The test navigator lists a class's failed tests first, then the most recently run, so read the numbers for the order.

Settings change how your tests are named and laid out. You set each one with a static variable on `Cucumber` in your `StepImplementation`'s `setupSteps()`, or with an environment variable in a scheme or test plan. <doc:Settings> lists every setting.

### Choose a test per step or 1 test per scenario

CucumberSwift can lay out a scenario's tests in 2 ways, and you choose. A test per step is the default.

| | A test per step (default) | 1 test per scenario |
|---|---|---|
| In the test navigator | A class per scenario, such as `Checkout › Pay with a gift card`, with a test for each step | 1 test per scenario, such as `Checkout › Pay with a gift card`, in the class `CucumberScenarioTest` |
| A step's result | Each step has its own result: passed, failed or skipped | The scenario has 1 result. Its steps show as activities in the test report. |
| Run 1 scenario from the test navigator | No. Give it a tag of its own, and choose it with `CUCUMBER_TAGS`. | Yes, with the scenario's run button |
| A failing step | Opens its line in the feature file | Opens its line in the feature file |
| Steps after a failure, or after a step that throws `XCTSkip` | Skipped | Skipped activities |

To have 1 test per scenario, set `Cucumber.oneTestPerScenario = true` in `setupSteps()`, or set `CUCUMBER_ONE_TEST_PER_SCENARIO` to `YES`. For example, keep a test per step in your default test plan, and add a test plan that sets `CUCUMBER_ONE_TEST_PER_SCENARIO` to `YES` for when you want to run scenarios one at a time.

Your step definitions, hooks and feature files don't change between the 2 layouts. The tests' names do, so test plans that select or skip tests by name, and test history on your build server, see different tests when you switch.

### Go from a failure to its step

A step that fails is reported at its line in the feature file. Click the failure in the issue navigator or the test report, and Xcode opens the feature file at that step and marks it there. The failure's call stack still leads to the line in your step definition that failed.

This is true for a failed assertion in a step definition, for a step that no step definition matches, and for a step that more than 1 step definition matches. Steps you write with the DSL have no feature file, so their failures stay in your Swift code.

The rest of a scenario's steps don't run once a step fails. Xcode shows them as skipped, or as skipped activities with 1 test per scenario.

A step that no step definition matches fails its own test, or with 1 test per scenario, its scenario's test. The failure message contains the step definition CucumberSwift generated for it. A step like that after a step that failed is skipped too, and its generated step definition is in the file attached to the `GenerateStepsStubsIfNecessary` test.

### Fail a step on a Swift Testing assertion

With Xcode 26.6, a failed `#expect` or `Issue.record` in a step definition fails the step only with XCTest's `complete` or `strict` interop mode. CucumberSwift never sets the mode. Set the `SWIFT_TESTING_XCTEST_INTEROP_MODE` environment variable to `complete` in your scheme or test plan, or on the command line:

```bash
TEST_RUNNER_SWIFT_TESTING_XCTEST_INTEROP_MODE=complete xcodebuild test -scheme MyApp -destination 'platform=macOS'
```

With Xcode 26.6, `none` and `limited` don't report the failed assertion, and the step passes. A failed `try #require` throws, so it fails its step once in every mode. <doc:Running-Feature-Files-With-Swift-Testing#Assertions-from-the-other-test-framework> shows what each mode reports to each runner.

### Tell Scenario Outline examples apart

Each example of a Scenario Outline is a scenario of its own, named after the outline and the example's values, such as `Sign in (email: bob@x.com, role: admin)`. Columns that the outline's title already uses, as in `Scenario Outline: Sign in as <role>`, are left out. To keep test names short, the values stop at 60 characters, followed by `…`. An example whose name would repeat another's gets its number too, as in `Sign in (email: amy@x.com, example 3)`.

### Test names

By default, tests are named with the text of your features, scenarios and steps as you wrote them, such as `Checkout › Pay with a gift card` and `3 › Then the order total is 99`. Each step's name starts with its position in the scenario, so the steps sort in the order of the feature file. A `/` in your text becomes `-`, and a full stop becomes the dot leader character (`․`), because Xcode reads those as separators in a test's name.

Test names then contain spaces and punctuation. If a tool in your build parses the output of `xcodebuild` and expects test names without spaces, turn readable names off with `Cucumber.readableTestNames = false` in `setupSteps()`, or set `CUCUMBER_READABLE_TEST_NAMES` to `NO`. Tests are then named in camel case, as in earlier versions: `Checkout|PayWithAGiftCard` and `Step002_ThenTheOrderTotalIs99`.

### Keep secrets out of feature files

Your step text, scenario names and Scenario Outline example values become test names, whether or not readable names are on. Test names appear in the output of `xcodebuild`, in your build server's logs, in `.xcresult` bundles and in test reports, and these often reach more people, and are kept longer, than your feature files. Continuous integration services hide only the secrets you register with them, not text from a feature file.

So don't write passwords, tokens or other secrets in a feature file. Name who or what the step uses, and have the step definition read the secret, for example from an environment variable that your build server sets, or that a scheme you don't share sets:

```gherkin
When I sign in as the admin user
```

<!-- swift-example: steps -->
```swift
#When("I sign in as the admin user") {
    let password = ProcessInfo.processInfo.environment["ADMIN_PASSWORD"] ?? ""
    // Sign in with the password
}
```

Shared schemes and test plans are usually committed, so a secret set in one of them ends up in your repository too. A configuration file that isn't committed, or the Keychain, works as well.

### Run specific scenarios using a test plan

To run some scenarios rather than all of them, tag them in your feature files:

```gherkin
Feature: Checkout

  @Smoke @Checkout
  Scenario: Pay with a saved card
    …

  @Checkout
  Scenario: Pay with a gift card
    …
```

Then give each set of tags a test plan of its own. To choose scenarios in code instead, see <doc:Settings#Choose-scenarios-in-code>.

1. Create a test plan named after its tags, such as **Smoke**, with your test target in it.
2. In the test plan's **Configurations** tab, under **Arguments**, add the environment variable `CUCUMBER_TAGS` with the tags as its value, such as `Smoke`. Separate several tags with commas, such as `Smoke,Checkout`, to run the scenarios that have any of them.
3. Add the test plan to your scheme, and keep a test plan without `CUCUMBER_TAGS` as the scheme's default, so that ⌘U runs every scenario.

To run a set of tags, choose its test plan in the menu at the top of the test navigator, and run the tests. From the command line, name it with `-testPlan`:

```bash
xcodebuild test -scheme MyApp -destination 'platform=iOS Simulator,name=iPhone 17' -testPlan Smoke
```

Use a test plan for each set of tags, not a configuration for each set in 1 test plan. A test plan runs all of its configurations, and Xcode's test navigator shows a scenario as not run unless it ran in every one of them.

A tag in `CUCUMBER_TAGS` matches a feature's or scenario's tags as a regular expression, regardless of case, so `Smoke` also matches `@SmokeTest`. Don't put spaces around the commas, because the spaces would become part of the expression. A feature's tag applies to every scenario in the feature. A Rule's tag applies to every scenario and Scenario Outline example in the Rule.

### Run 1 scenario

With a test per step, the default, Xcode's test navigator can't run 1 scenario on its own. The test classes exist only while the bundle runs, so Xcode can't find the one it's asked for. It runs no tests, and reports success. The same happens with `xcodebuild -only-testing:` and a scenario's name. To run 1 scenario, give it a tag of its own and choose it with `CUCUMBER_TAGS`, or switch to 1 test per scenario.

With 1 test per scenario, a scenario's run button in the test navigator runs only that scenario. From the command line, name its test with `-only-testing:`:

```bash
xcodebuild test -scheme MyApp -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:'MyAppTests/CucumberScenarioTest/Checkout › Pay with a gift card'
```

The test's name is its feature's and its scenario's, as the test navigator shows it. A scenario whose name repeats another's in the same feature gets a number, as in `Checkout › Pay 2`.

With parallel testing on, a scenario's test is in a class of its own, named with its position in the feature files. See <doc:Running-Scenarios-In-Parallel#Test-names>.

### Skip a scenario

To skip a scenario, for example when a service it needs is unavailable, throw `XCTSkip` from a step definition:

<!-- swift-example: steps -->
```swift
#Given("the card terminal is offline") {
    throw XCTSkip("The card terminal is offline")
}
```

The rest of the scenario doesn't run, and Xcode shows the steps after that one as skipped, with your reason. With 1 test per scenario, the scenario's test is skipped.

## Run the plugins on a build server

The build tool plugins run in any build of a target that applies them, so a build on a build server checks what Xcode checks on your Mac. The command plugins change files, so you run them, not the build server. Convert to Gherkin Macros can also report without changing anything:

| Plugin | On a build server | How |
|---|---|---|
| `CucumberSwiftLint` | Runs in every build, and reports warnings, never errors | `swift build`, `swift test` or `xcodebuild`, on a target that applies it |
| `CucumberSwiftTestingPlugin` | Runs in every build | The same commands. The tests need it. |
| **Convert to Gherkin Macros** | Can report what is left to convert, in a Swift package | `swift package --allow-writing-to-package-directory convert-to-gherkin-macros --dry-run` |
| **Fix Feature Files** | Not for a build server. It changes files and has no report-only mode. | Run it on your Mac |

### Build an Xcode project on a build server

On a build server, nobody can answer Xcode's request to trust a plugin or a macro. So pass `-skipPackagePluginValidation`, and `-skipMacroValidation` if your step definitions use the macros. The same goes for a project that Tuist generates. Each flag trusts every package plugin or macro in the build, so use them only for code you trust:

```bash
xcodebuild test -scheme MyApp -destination 'platform=iOS Simulator,name=iPhone 17' -skipPackagePluginValidation -skipMacroValidation
```

### Build a Swift package on a build server

`swift build` and `swift test` don't ask to trust plugins or macros, so they need no flags. To list the step definitions that Convert to Gherkin Macros would convert, without changing a file:

```bash
swift package --allow-writing-to-package-directory convert-to-gherkin-macros --dry-run
```

The command declares that it changes files, so `swift package` asks for the permission even with `--dry-run`. On a build server, nobody can answer, so `--allow-writing-to-package-directory` gives the permission. The command exits with an error when the package isn't set up for the macros, that is, when the `Macros` trait is off, or when a target it converts doesn't depend on the macros product.
