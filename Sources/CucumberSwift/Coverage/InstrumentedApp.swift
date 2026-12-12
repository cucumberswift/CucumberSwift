//
//  InstrumentedApp.swift
//  CucumberSwift
//
//  Shared with CucumberSwiftTesting through the Sources/CucumberSwiftTesting/Coverage symlink, so it
//  uses neither XCTest nor Swift Testing.
//

import Foundation

/// Finds out, before the test list exists, whether the tests are a UI test runner that launches an app built
/// with code coverage. Such a runner is built without code coverage, so ``ProfileCounters/isInstrumented`` is
/// false in it, and the app it launches is where the code under test is.
enum InstrumentedApp {
    /// ``launchesInstrumentedApp(mainBundlePath:environment:)`` for this process, read once: the folders hold the same apps for the whole run.
    static let isLaunchingInstrumentedApp: Bool = launchesInstrumentedApp()

    /// Whether the main bundle at `path` is a UI test runner, which Xcode names after its test target: `GreeterUITests-Runner.app`.
    static func isUITestRunner(mainBundlePath path: String) -> Bool {
        URL(fileURLWithPath: path).lastPathComponent.hasSuffix("-Runner.app")
    }

    /// Whether an app in `folders` has a binary built with code coverage: the app's executable, or a dylib or
    /// framework inside the app. Debug builds of an app put its code in a dylib, such as `Greeter.debug.dylib`.
    /// The UI test runners, and the app at `excluding`, are left out.
    static func containsInstrumentedApp(in folders: [URL], excluding: String? = nil) -> Bool {
        let excluded = excluding.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }
        for folder in folders {
            let apps = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            for app in apps where app.pathExtension == "app" && !app.lastPathComponent.hasSuffix("-Runner.app")
                && app.resolvingSymlinksInPath().path != excluded {
                if isInstrumented(app: app) { return true }
            }
        }
        return false
    }

    /// Whether any Mach-O file in the app bundle `app` has the counters that code coverage adds.
    static func isInstrumented(app: URL) -> Bool {
        let keys: [URLResourceKey] = [.isRegularFileKey]
        guard let enumerator = FileManager.default.enumerator(at: app, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return false }
        for case let url as URL in enumerator {
            guard (try? url.resourceValues(forKeys: Set(keys)))?.isRegularFile == true,
                  let file = MachFile(url: url) else { continue }
            if file.slices.contains(where: { $0.section(segment: "__DATA", name: "__llvm_prf_cnts") != nil }) { return true }
        }
        return false
    }

    /// Whether this process is a UI test runner and an app built with code coverage is in a folder where Xcode builds the products.
    static func launchesInstrumentedApp(mainBundlePath: String = Bundle.main.bundlePath,
                                        environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        guard isUITestRunner(mainBundlePath: mainBundlePath) else { return false }
        return containsInstrumentedApp(in: ProcessProfiles.buildFolders(binaries: [], environment: environment, mainBundlePath: mainBundlePath), excluding: mainBundlePath)
    }
}
