// swift-tools-version:6.1
// A package whose tests launch a host that isn't built with code coverage, which loads a plugin that is, and
// score the plugin's code with each runner, XCTest and Swift Testing. See README.md.

import PackageDescription

let package = Package(
    name: "ProcessCoveragePackage",
    platforms: [.macOS(.v13)],
    products: [
        // The plugin that the host loads, built as a library of its own, so that the test bundle doesn't link it.
        .library(name: "GreeterPlugin", type: .dynamic, targets: ["GreeterPlugin"]),
        .executable(name: "GreeterHost", targets: ["GreeterHost"])
    ],
    dependencies: [
        // Keep `name:`. Without it, SwiftPM names a path dependency after its folder, which is not
        // "CucumberSwift" in a worktree or a renamed clone.
        .package(name: "CucumberSwift", path: "../..")
    ],
    targets: [
        .target(name: "GreeterPlugin"),
        // In C, so that it can be built without code coverage while `swift test --enable-code-coverage` builds the
        // rest with it.
        .executableTarget(
            name: "GreeterHost",
            cSettings: [.unsafeFlags(["-fno-profile-instr-generate", "-fno-coverage-mapping"])]),
        .testTarget(
            name: "GreeterXCTests",
            dependencies: [.product(name: "CucumberSwift", package: "CucumberSwift")],
            resources: [.copy("Features")]),
        .testTarget(
            name: "GreeterSwiftTests",
            dependencies: [.product(name: "CucumberSwiftTesting", package: "CucumberSwift")],
            // The plugin reads the feature files when the tests build; the tests don't need them.
            exclude: ["Features"],
            plugins: [.plugin(name: "CucumberSwiftTestingPlugin", package: "CucumberSwift")])
    ]
)
