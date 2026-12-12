//
//  InstrumentedAppTests.swift
//  CucumberSwiftTests
//
//  The detection of an app built with code coverage that a UI test runner launches (#632). It runs before the
//  test list exists, so these tests build apps from fake Mach-O files in a temporary products folder.
//

import Foundation
import XCTest
@testable import CucumberSwift

final class InstrumentedAppTests: XCTestCase {
    private var products = FileManager.default.temporaryDirectory

    override func setUpWithError() throws {
        products = FileManager.default.temporaryDirectory.appendingPathComponent("InstrumentedAppTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: products, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: products)
    }

    /// A 64-bit Mach-O file with the section `section` in the segment `__DATA`, or no sections.
    private func machO(section: String?) -> Data {
        func little<T: FixedWidthInteger>(_ value: T) -> [UInt8] { withUnsafeBytes(of: value.littleEndian) { Array($0) } }
        func name(_ text: String) -> [UInt8] { Array(text.utf8) + [UInt8](repeating: 0, count: 16 - text.utf8.count) }
        let count = section == nil ? 0 : 1
        let commandSize = 72 + 80
        var data = Data(little(UInt32(0xFEED_FACF)) + little(UInt32(0)) + little(UInt32(0)) + little(UInt32(1))
                        + little(UInt32(count)) + little(UInt32(commandSize * count)) + little(UInt32(0)) + little(UInt32(0)))
        guard let section else { return data + Data(count: 64) }
        let offset = 32 + commandSize
        let bytes = [UInt8](repeating: 1, count: 8)
        data.append(contentsOf: little(UInt32(0x19)) + little(UInt32(commandSize)) + name("__DATA") + little(UInt64(0)) + little(UInt64(0))
                    + little(UInt64(offset)) + little(UInt64(bytes.count)) + little(UInt32(0)) + little(UInt32(0))
                    + little(UInt32(1)) + little(UInt32(0)))
        data.append(contentsOf: name(section) + name("__DATA") + little(UInt64(0)) + little(UInt64(bytes.count))
                    + little(UInt32(offset)) + [UInt8](repeating: 0, count: 28))
        return data + Data(bytes)
    }

    /// An app named `name` in the products folder, with a binary at each of `files`, which are paths in the app.
    @discardableResult
    private func makeApp(_ name: String, files: [String: String?]) throws -> URL {
        let app = products.appendingPathComponent(name, isDirectory: true)
        for (path, section) in files {
            let url = app.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try machO(section: section).write(to: url)
        }
        return app
    }

    func testAUITestRunnerIsTheMainBundleNamedAfterATestTarget() {
        XCTAssertTrue(InstrumentedApp.isUITestRunner(mainBundlePath: "/Build/Products/Debug/GreeterUITests-Runner.app"))
        XCTAssertFalse(InstrumentedApp.isUITestRunner(mainBundlePath: "/Build/Products/Debug/Greeter.app"))
        XCTAssertFalse(InstrumentedApp.isUITestRunner(mainBundlePath: "/Applications/Xcode.app/Contents/Developer/usr/bin/xctest"))
    }

    func testAnAppWithInstrumentedCodeInADylibIsFound() throws {
        try makeApp("Greeter.app", files: ["Contents/MacOS/Greeter": nil, "Contents/MacOS/Greeter.debug.dylib": "__llvm_prf_cnts"])
        XCTAssertTrue(InstrumentedApp.containsInstrumentedApp(in: [products]))
    }

    func testAnAppWithAnInstrumentedExecutableIsFound() throws {
        try makeApp("Greeter.app", files: ["Greeter": "__llvm_prf_cnts"])
        XCTAssertTrue(InstrumentedApp.containsInstrumentedApp(in: [products]))
    }

    func testAnAppWithNoInstrumentedCodeIsNotFound() throws {
        try makeApp("Greeter.app", files: ["Greeter": nil, "Frameworks/Other.dylib": "__text"])
        XCTAssertFalse(InstrumentedApp.containsInstrumentedApp(in: [products]))
    }

    func testTheUITestRunnerAndTheExcludedAppAreLeftOut() throws {
        let runner = try makeApp("GreeterUITests-Runner.app", files: ["Greeter": "__llvm_prf_cnts"])
        let excluded = try makeApp("Excluded.app", files: ["Greeter": "__llvm_prf_cnts"])
        XCTAssertFalse(InstrumentedApp.containsInstrumentedApp(in: [products], excluding: excluded.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: runner.path))
    }

    func testAProductsFolderThatDoesNotExistHasNoApp() {
        XCTAssertFalse(InstrumentedApp.containsInstrumentedApp(in: [products.appendingPathComponent("missing")]))
    }

    func testAUITestRunnerLaunchesTheInstrumentedAppInTheProductsFolderTheEnvironmentNames() throws {
        let runner = try makeApp("GreeterUITests-Runner.app", files: ["Runner": nil])
        try makeApp("Greeter.app", files: ["Greeter.debug.dylib": "__llvm_prf_cnts"])
        let environment = ["__XCODE_BUILT_PRODUCTS_DIR_PATHS": products.path]
        XCTAssertTrue(InstrumentedApp.launchesInstrumentedApp(mainBundlePath: runner.path, environment: environment))
        let other = products.appendingPathComponent("Other.app").path
        XCTAssertFalse(InstrumentedApp.launchesInstrumentedApp(mainBundlePath: other, environment: environment),
                       "Only a UI test runner is scanned: a unit test's app is the test process.")
    }

    func testAUITestRunnerWithNoInstrumentedAppLaunchesNone() throws {
        let runner = try makeApp("GreeterUITests-Runner.app", files: ["Runner": nil])
        try makeApp("Greeter.app", files: ["Greeter": nil])
        let environment = ["__XCODE_BUILT_PRODUCTS_DIR_PATHS": products.path]
        XCTAssertFalse(InstrumentedApp.launchesInstrumentedApp(mainBundlePath: runner.path, environment: environment))
    }

    func testAnIOSSimulatorRunnerSearchesTheOtherAppsInstalledNextToIt() throws {
        let installed = products.appendingPathComponent("Containers/Bundle/Application", isDirectory: true)
        let runner = installed.appendingPathComponent("A1/GreeterUITests-Runner.app")
        let app = installed.appendingPathComponent("B2/Greeter.app")
        try FileManager.default.createDirectory(at: runner, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        let folders = ProcessProfiles.simulatorAppFolders(runner: runner.path)
        XCTAssertEqual(folders.map { $0.lastPathComponent }, ["B2"])
        XCTAssertEqual(ProcessProfiles.simulatorAppFolders(runner: products.appendingPathComponent("Debug/GreeterUITests-Runner.app").path), [])
    }

    func testAnIOSSimulatorRunnerLaunchesTheInstrumentedAppInstalledNextToIt() throws {
        let installed = products.appendingPathComponent("Containers/Bundle/Application", isDirectory: true)
        let runner = installed.appendingPathComponent("A1/GreeterUITests-Runner.app")
        try FileManager.default.createDirectory(at: runner, withIntermediateDirectories: true)
        let app = installed.appendingPathComponent("B2/Greeter.app/Greeter.debug.dylib")
        try FileManager.default.createDirectory(at: app.deletingLastPathComponent(), withIntermediateDirectories: true)
        try machO(section: "__llvm_prf_cnts").write(to: app)
        XCTAssertTrue(InstrumentedApp.launchesInstrumentedApp(mainBundlePath: runner.path, environment: [:]))
    }
}
