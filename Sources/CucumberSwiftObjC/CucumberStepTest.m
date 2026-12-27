//
//  CucumberStepTest.m
//  CucumberSwift
//

#import "include/CucumberStepTest.h"

/// Implemented in Swift by CucumberSwift's `CucumberTestSupport`. This target can't import the Swift
/// module, which depends on it, so it finds the class by name.
@protocol CucumberStepTestSupport
+ (nullable NSError *)skipErrorForStepTest:(XCTestCase *)test;
+ (XCTIssue *)locateIssue:(XCTIssue *)issue inStepTest:(XCTestCase *)test;
+ (void)prepareForParallelTesting;
@end

static Class<CucumberStepTestSupport> _Nullable CucumberStepTestSupport(void) {
    return NSClassFromString(@"CucumberTestSupport");
}

@implementation CucumberStepTest

/// For experimental parallel testing. Swift can't run code when an image loads, so CucumberSwift is
/// asked here; it makes each scenario's class at once, before XCTest lists the classes it hands out.
+ (void)load {
    [CucumberStepTestSupport() prepareForParallelTesting];
}

/// Skips the step when an earlier step in its scenario failed or threw `XCTSkip`, so Xcode shows it as
/// skipped rather than passed.
- (BOOL)setUpWithError:(NSError * _Nullable __autoreleasing *)error {
    NSError *skip = [CucumberStepTestSupport() skipErrorForStepTest:self];
    if (skip) {
        if (error) {
            *error = skip;
        }
        return NO;
    }
    return [super setUpWithError:error];
}

/// A failure while the step runs is recorded at the step's line in its feature file.
- (void)recordIssue:(XCTIssue *)issue {
    Class<CucumberStepTestSupport> support = CucumberStepTestSupport();
    [super recordIssue:support ? [support locateIssue:issue inStepTest:self] : issue];
}

+ (nullable NSException *)interruptionOf:(void (NS_NOESCAPE ^)(void))block {
    @try {
        block();
    } @catch (NSException *exception) {
        // XCTest's class for this is private, so it is known by its name. Were it renamed, the exception
        // would go on to XCTest, which ends the test, as it does without this method.
        if (![NSStringFromClass([exception class]) isEqualToString:@"_XCTestCaseInterruptionException"]) {
            @throw;
        }
        return exception;
    }
    return nil;
}

@end
