//
//  StepDefinitions.swift
//  GreeterSwiftTests
//
//  Step definitions run with Swift Testing, through CucumberSwiftTesting. They drive the host through its standard
//  input.
//

import CucumberSwiftTesting
import Foundation
import Testing

@MainActor
enum World {
    static var reply = ""
}

/// The host, which the first scenario launches, and every scenario sends lines to. It loads the plugin from the
/// folder that holds the test bundle, where `swift test` builds it.
@MainActor
final class GreeterHost {
    static var running: GreeterHost?
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private var buffer = Data()
    /// Whether the host failed to reply in time. Its late reply would answer the next line, so the host isn't used again.
    private(set) var isBroken = false

    init(environment: [String: String]) throws {
        let products = Bundle(for: GreeterHost.self).bundleURL.deletingLastPathComponent()
        process.executableURL = products.appendingPathComponent("GreeterHost")
        process.arguments = [products.appendingPathComponent("libGreeterPlugin.dylib").path]
        // CucumberSwift's LLVM_PROFILE_FILE replaces the one that `swift test` sets for the test process.
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
        process.standardInput = input
        process.standardOutput = output
        // No SIGPIPE for writes to the host's standard input only: a closed pipe makes the write throw.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try process.run()
    }

    /// Returns whether the host finished the work it queued with a `later:` line, within 5 seconds. The host answers
    /// `pending` from its main thread at once, because its workers run on other threads, and ``send(_:)`` gives up
    /// on a host that doesn't reply.
    func waitForQueuedWork() -> Bool {
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            let reply = send("pending", timeout: deadline.timeIntervalSinceNow)
            if reply == "0", Date() <= deadline { return true }
            Thread.sleep(forTimeInterval: 0.01)
        }
        return false
    }

    /// Sends `line` to the host, and returns its reply, or an empty string if the host doesn't reply within `timeout`
    /// seconds. A host that doesn't reply is stopped, and the next scenario starts another.
    func send(_ line: String, timeout: TimeInterval = 5) -> String {
        guard !isBroken else { return "" }
        // A host that exited has no reader: the write then throws, and doesn't end the test process with SIGPIPE.
        do {
            try input.fileHandleForWriting.write(contentsOf: Data((line + "\n").utf8))
        } catch {
            isBroken = true
            process.terminate()
            return ""
        }
        while !buffer.contains(10) {
            var waiting = pollfd(fd: output.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
            guard poll(&waiting, 1, Int32(max(0, timeout) * 1_000)) > 0 else { break }
            let read = output.fileHandleForReading.availableData
            if read.isEmpty { break }
            buffer.append(read)
        }
        guard let end = buffer.firstIndex(of: 10) else {
            isBroken = true
            process.terminate()
            return ""
        }
        let reply = String(bytes: buffer[..<end], encoding: .utf8) ?? ""
        buffer.removeSubrange(...end)
        return reply
    }
}

extension Cucumber: @retroactive StepImplementation {
    public func setupSteps() {
        // CucumberSwift never measures the files in its own package folder, and this fixture is inside it.
        Cucumber.coverageSources = ["ProcessCoveragePackage/Sources/GreeterPlugin"]
        Given("the greeter is running") { _, _ in
            if GreeterHost.running?.isBroken ?? true {
                GreeterHost.running = try GreeterHost(environment: Cucumber.coverageEnvironment(forProcess: "GreeterHost"))
            }
            #expect(GreeterHost.running?.send("ping") == "pong")
        }
        When("I greet {string}") { match, _ in
            World.reply = GreeterHost.running?.send(try match.first(\.string)) ?? ""
        }
        When("I wait {int} milliseconds") { match, _ in
            try await Task.sleep(nanoseconds: UInt64(try match.first(\.int)) * 1_000_000)
            #expect(GreeterHost.running?.waitForQueuedWork() ?? false, "The host didn't finish the work it queued.")
        }
        AfterScenario { scenario in
            // Keeps the scenario open after its last step, as an app's animation does, so the host's work comes after the step.
            if scenario.tags.contains("pause") {
                try await Task.sleep(nanoseconds: 400_000_000)
                #expect(GreeterHost.running?.waitForQueuedWork() ?? false, "The host didn't finish the work it queued.")
            }
        }
        Then("the reply is {string}") { match, _ in
            let expected = try match.first(\.string)
            #expect(World.reply == expected)
        }
    }
}
