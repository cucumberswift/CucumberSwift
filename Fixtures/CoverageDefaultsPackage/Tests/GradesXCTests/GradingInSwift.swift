//
//  GradingInSwift.swift
//  GradesXCTests
//
//  A feature written in the Swift DSL, with no feature file. Its Background's code counts toward the feature's
//  coverage and not toward its scenarios' own code (#647). Its scenarios run the same code, so the XCTest
//  runner scores it in the `Coverage` and `Redundancy` tests of its own `Coverage scores` suite (#510).
//

import CucumberSwift
import Grades
import XCTest

@MainActor
func aScoreOf(_ score: Int) {
    World.score = score
}

@MainActor
func checkThatAFailingScoreGetsAnF() {
    XCTAssertEqual(Grades.grade(for: 10), "F")
}

@MainActor
func theGradeIsB() {
    XCTAssertEqual(Grades.grade(for: World.score), "B")
}

extension Cucumber {
    /// Called from `setupSteps()`.
    @MainActor
    func addGradingInSwift() {
        Feature("Grading in Swift") {
            Background {
                Given(I: checkThatAFailingScoreGetsAnF())
            }
            Scenario("A good score") {
                Given(a: aScoreOf(85))
                Then(the: theGradeIsB())
            }
            Scenario("Another good score") {
                Given(a: aScoreOf(88))
                Then(the: theGradeIsB())
            }
        }
    }
}
