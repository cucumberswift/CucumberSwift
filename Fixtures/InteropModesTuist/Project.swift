import ProjectDescription

// The Swift Testing runner with a step that fails an XCTest assertion, tested with xcodebuild under XCTest's
// complete and limited interop modes: the test plan has a configuration for each. See README.md.
let settings: Settings = .settings(base: [
    "SWIFT_VERSION": "6.0",
    // Builds and runs without a signing team.
    "CODE_SIGN_IDENTITY": "-"
])

let project = Project(
    name: "InteropModesTuist",
    packages: [
        .package(path: "../..")
    ],
    targets: [
        // The plugin finds the feature files among the target's files and generates a test for each scenario.
        .target(
            name: "InteropSwiftTests",
            destinations: .macOS,
            product: .unitTests,
            bundleId: "org.cucumberswift.fixtures.InteropSwiftTests",
            deploymentTargets: .macOS("14.0"),
            infoPlist: .default,
            sources: ["SwiftTests/**/*.swift"],
            resources: [.folderReference(path: "SwiftTests/Features")],
            dependencies: [
                .package(product: "CucumberSwiftTesting"),
                .package(product: "CucumberSwiftTestingPlugin", type: .plugin),
                // Checks the feature files and step definitions on every build.
                .package(product: "CucumberSwiftLint", type: .plugin)
            ],
            settings: settings
        )
    ],
    schemes: [
        .scheme(
            name: "InteropModesTuist",
            buildAction: .buildAction(targets: ["InteropSwiftTests"]),
            // Modes.xctestplan runs the tests once with SWIFT_TESTING_XCTEST_INTEROP_MODE=complete, and once with
            // limited. CucumberSwift never sets the mode: the project chooses it.
            testAction: .testPlans(["Modes.xctestplan"])
        )
    ]
)
