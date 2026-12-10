//
//  DSLBackgroundTests.swift
//  CucumberSwiftTests
//
//  Created by Tyler Thompson on 7/25/20.
//  Copyright © 2020 Tyler Thompson. All rights reserved.
//

import Foundation
import XCTest
@testable import CucumberSwift

class DSLBackgroundTests: XCTestCase {
    func testBackgroundStepsAreAddedToOneScenario() {
        let feature =
        Feature("F1") {
            Background {
                Given(I: print("B1"))
            }
            Scenario("SC1") {
                When(I: print("S1"))
            }
        }

        XCTAssertEqual(feature.scenarios.count, 1)

        let sc1 = feature.scenarios.first
        XCTAssertEqual(sc1?.steps.count, 2)
        XCTAssertEqual(sc1?.steps.first?.match, "I: print(\"B1\")")
        XCTAssertEqual(sc1?.steps.last?.match, "I: print(\"S1\")")
    }

    func testBackgroundStepsAreAddedToMultipleScenarios() {
        let feature =
        Feature("F1") {
            Background {
                Given(I: print("B1"))
                And(I: print("B2"))
            }
            Scenario("SC1") {
                When(I: print("S1"))
            }
            Scenario("SC2") {
                When(I: print("S2"))
            }
        }

        XCTAssertEqual(feature.scenarios.count, 2)

        let sc1 = feature.scenarios.first
        XCTAssertEqual(sc1?.steps.count, 3)
        XCTAssertEqual(sc1?.steps.first?.match, "I: print(\"B1\")")
        if let steps = sc1?.steps, steps.count == 3 {
            XCTAssertEqual(steps[1].match, "I: print(\"B2\")")
        }
        XCTAssertEqual(sc1?.steps.last?.match, "I: print(\"S1\")")

        let sc2 = feature.scenarios.last
        XCTAssertEqual(sc2?.steps.count, 3)
        XCTAssertEqual(sc2?.steps.first?.match, "I: print(\"B1\")")
        if let steps = sc2?.steps, steps.count == 3 {
            XCTAssertEqual(steps[1].match, "I: print(\"B2\")")
        }
        XCTAssertEqual(sc2?.steps.last?.match, "I: print(\"S2\")")
    }

    /// Each scenario runs its own copy of the Background's steps, so it starts at the first of them, and the
    /// coverage scores count them as its Background's.
    func testEachScenarioHasItsOwnCopyOfTheBackgroundSteps() throws {
        let feature =
        Feature("F1") {
            Background {
                Given(I: print("B1"))
            }
            Rule("R1") {
                Background {
                    Given(I: print("RB1"))
                }
                Scenario("SC1") {
                    When(I: print("S1"))
                }
            }
            Scenario("SC2") {
                When(I: print("S2"))
            }
        }

        XCTAssertEqual(feature.scenarios.map(\.backgroundStepCount), [2, 1])
        XCTAssertEqual(feature.scenarios.map { $0.steps.map(\.match) },
                       [["I: print(\"B1\")", "I: print(\"RB1\")", "I: print(\"S1\")"], ["I: print(\"B1\")", "I: print(\"S2\")"]])
        let sc1 = try XCTUnwrap(feature.scenarios.first)
        let sc2 = try XCTUnwrap(feature.scenarios.last)
        XCTAssertFalse(sc1.steps[0] === sc2.steps[0])
        XCTAssertTrue(feature.scenarios.allSatisfy { scenario in scenario.steps.allSatisfy { $0.scenario === scenario } })
        XCTAssertEqual(sc1.steps.map(\.keyword), [.given, .given, .when])
        XCTAssertTrue(sc1.steps.allSatisfy(\.canExecute))
    }

    /// A scenario's hooks and observers see it start before its Background runs, as with a feature file, and its
    /// Background steps have their own results, not ones that the other scenarios share.
    func testTheBackgroundRunsInsideTheScenarioWithItsOwnStepResults() throws {
        Cucumber.shared.reset()
        var events = [String]()
        BeforeScenario { events.append("before \($0.title)") }
        Feature("F1") {
            Background {
                Given(I: events.append("background"))
            }
            Scenario("SC1") {
                When(I: events.append("one"))
            }
            Scenario("SC2") {
                When(I: events.append("two"))
            }
        }
        Cucumber.shared.executeFeatures()

        XCTAssertEqual(events, ["before SC1", "background", "one", "before SC2", "background", "two"])
        let scenarios = try XCTUnwrap(Cucumber.shared.features.first?.scenarios)
        XCTAssertTrue(scenarios.allSatisfy { scenario in scenario.steps.allSatisfy { $0.scenario === scenario && $0.result == .passed } })
        XCTAssertEqual(scenarios.map { $0.steps.first?.scenario?.title }, ["SC1", "SC2"])
    }
}
