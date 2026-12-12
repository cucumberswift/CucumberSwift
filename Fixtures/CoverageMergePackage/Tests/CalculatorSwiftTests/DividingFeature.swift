//
//  DividingFeature.swift
//  CalculatorSwiftTests
//
//  A feature written in the Swift DSL, which the merge finds in every checkout folder by its file's path (#599).
//

import Calculator
import CucumberSwiftTesting
import Testing

@MainActor func aCalculator() { World.calculator = Calculator() }
@MainActor func divide(_ dividend: Int, by divisor: Int) { World.calculator.divide(dividend, by: divisor) }
@MainActor func classify(_ number: Int) { World.calculator.classify(number) }
@MainActor func theDisplayShows(_ text: String) { #expect(World.calculator.display == text) }

@MainActor
func dividingFeature() {
    Feature("Dividing in Swift") {
        Scenario("Dividing nine by three", tags: ["shard1"]) {
            Given(I: aCalculator())
            When(I: divide(9, by: 3))
            Then(I: theDisplayShows("3"))
        }
        Scenario("Classifying a large number", tags: ["shard2"]) {
            Given(I: aCalculator())
            When(I: classify(500))
            Then(I: theDisplayShows("large"))
        }
    }
}
