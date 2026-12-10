//
//  GradingInSwift.swift
//  GradesSwiftTests
//
//  A feature written in the Swift DSL, with no feature file. Its Background's code counts toward the feature's
//  coverage and not toward its scenarios' own code (#647). Its scenarios run the same code, so Swift Testing
//  scores it in its own `Coverage` and `Redundancy` tests, as it scores the feature file (#510).
//

import CucumberSwiftTesting
import Grades
import Testing

@MainActor
func aScoreOf(_ score: Int) {
    World.score = score
}

@MainActor
func checkThatAFailingScoreGetsAnF() {
    #expect(Grades.grade(for: 10) == "F")
}

@MainActor
func theGradeIsB() {
    #expect(Grades.grade(for: World.score) == "B")
}

extension Cucumber {
    /// Called from `setupSteps()`.
    func addGradingInSwift() {
        Feature("Grading in Swift") {
            Background {
                Given(I: checkThatAFailingScoreGetsAnF())
            }
            Scenario("A good score") {
                Given(a: aScoreOf(85))
                Then(the: theGradeIsB)
            }
            Scenario("Another good score") {
                Given(a: aScoreOf(88))
                Then(the: theGradeIsB)
            }
        }
    }
}
