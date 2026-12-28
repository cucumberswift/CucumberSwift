//
//  TestInterruption.swift
//  CucumberSwift
//
//  XCTest ends a test at a failure when `continueAfterFailure` is off, and XCUITest ends it when an app fails
//  to launch, whatever `continueAfterFailure` says. It does so by raising an exception from the call that
//  failed. When the failure was expected (`XCTExpectFailure`), the test still ends there, and passes. A step's
//  test that ended in a hook then never ran its step, and the scenario's other steps ran without it (#651).
//
//  So an interruption by an expected failure ends only the hook or step it happened in, and the scenario goes
//  on. One by a failure that fails the test ends the test, as XCTest means it to.
//

import Foundation
import XCTest
#if canImport(CucumberSwiftObjC)
import CucumberSwiftObjC
#endif

enum TestInterruption {
    /// Runs `body`, and returns the exception XCTest ended it with, or `nil` when it ran to its end.
    static func interruption(of body: () -> Void) -> NSException? {
        withoutActuallyEscaping(body) { body in
            #if canImport(CucumberSwiftObjC)
            return CucumberStepTest.interruption(of: body)
            #else
            // The Xcode project compiles the Objective-C class into this framework, which can't import it.
            typealias Interruption = @convention(c) (AnyClass, Selector, () -> Void) -> NSException?
            let selector = NSSelectorFromString("interruptionOf:")
            // Always there: the class is compiled into this framework with the method.
            let method = class_getClassMethod(StepTestCase.superclass, selector).unsafelyUnwrapped
            return unsafeBitCast(method_getImplementation(method), to: Interruption.self)(StepTestCase.superclass, selector, body)
            #endif
        }
    }

    /// Runs `body`, which XCTest may end with an exception because a failure was recorded in it. An expected
    /// failure doesn't fail the test, so `body` ending early is no reason to end the test: the work after it
    /// goes on, and this returns `true`. A failure that fails the test still ends it, as XCTest raised: the
    /// exception is raised again. So is any interruption with no test to count its failures in.
    @discardableResult
    static func continuingAfterExpectedFailure(in testCase: XCTestCase?, _ body: () -> Void) -> Bool {
        let failureCount = Cucumber.failureCounter.snapshot
        let failuresBefore = failureCount(testCase)
        guard let exception = interruption(of: body) else { return false }
        if testCase == nil || failureCount(testCase) > failuresBefore { exception.raise() }
        return true
    }
}
