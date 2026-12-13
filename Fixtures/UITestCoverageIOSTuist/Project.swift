import ProjectDescription

// An iOS app, Greeter, and a UI test bundle, GreeterUITests, that runs the feature files in Tests/Features against it.
// The app runs in a process of its own, so CucumberSwift scores its code when the test launches it with
// `Cucumber.coverageEnvironment(forProcess:)`. The step definitions leave `Cucumber.coverage` alone: the UI test runner
// is built without code coverage, and CucumberSwift measures because the app next to it is built with it (#632).
let project = Project(
    name: "UITestCoverageIOSTuist",
    packages: [.package(path: "../..")],
    targets: [
        .target(
            name: "Greeter",
            destinations: [.iPhone],
            product: .app,
            bundleId: "org.cucumberswift.fixtures.Greeter",
            deploymentTargets: .iOS("17.0"),
            infoPlist: .extendingDefault(with: ["UILaunchScreen": .dictionary([:])]),
            sources: ["App/**/*.swift"],
            settings: .settings(base: [
                "SWIFT_VERSION": "6.0",
                "CODE_SIGN_IDENTITY": "-",
                // The app is built with code coverage by these flags, not by the scheme's code coverage option: with that
                // option Xcode sets LLVM_PROFILE_FILE in the app's environment to a file of its own, and the
                // `launchEnvironment` that the test sets loses.
                "OTHER_SWIFT_FLAGS": "$(inherited) -profile-generate -profile-coverage-mapping",
                "OTHER_LDFLAGS": "$(inherited) -fprofile-instr-generate"
            ])
        ),
        .target(
            name: "GreeterUITests",
            destinations: [.iPhone],
            product: .uiTests,
            bundleId: "org.cucumberswift.fixtures.GreeterUITests",
            deploymentTargets: .iOS("17.0"),
            infoPlist: .default,
            sources: ["Tests/**/*.swift"],
            // A folder reference keeps the feature files in a "Features" folder inside the test bundle.
            resources: [.folderReference(path: "Tests/Features")],
            dependencies: [
                .target(name: "Greeter"),
                .package(product: "CucumberSwift"),
                // Checks the feature files and step definitions on every build.
                .package(product: "CucumberSwiftLint", type: .plugin)
            ],
            settings: .settings(base: [
                // XCUIApplication is main-actor isolated, and CucumberSwift runs the steps on the main thread.
                "SWIFT_VERSION": "5.0",
                "CODE_SIGN_IDENTITY": "-"
            ])
        )
    ],
    schemes: [
        .scheme(
            name: "UITestCoverageIOSTuist",
            buildAction: .buildAction(targets: ["Greeter", "GreeterUITests"]),
            // No code coverage option: see the app's OTHER_SWIFT_FLAGS above.
            testAction: .targets(["GreeterUITests"])
        )
    ]
)
