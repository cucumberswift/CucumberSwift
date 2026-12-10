//
//  ScenarioBuilder.swift
//  CucumberSwift
//
//  Created by thompsty on 7/23/20.
//  Copyright © 2020 Tyler Thompson. All rights reserved.
//

import Foundation

@resultBuilder
public enum ScenarioBuilder {
    public static func buildBlock(_ items: ScenarioDSL...) -> [ScenarioDSL] {
        let (backgroundSteps, scenarioDSLs) = items.reduce(into: ([StepDSL](), [ScenarioDSL]())) { res, scenarioDSL in
            if let background = scenarioDSL as? Background {
                res.0.append(contentsOf: background.steps)
            } else {
                res.1.append(scenarioDSL)
            }
        }
        let scenarios = scenarioDSLs.flatMap { $0.scenarios }
        // Each scenario gets its own copy of the Background's steps, as a feature file's scenario does, so that
        // the scenario starts at its first Background step and the coverage scores count those steps as its
        // Background's.
        scenarios.forEach { scenario in
            let background = backgroundSteps.map { $0.copy() }
            background.forEach { $0.scenario = scenario }
            scenario.steps.insert(contentsOf: background, at: 0)
            scenario.backgroundStepCount += background.count
        }
        return scenarios + scenarioDSLs.compactMap { $0 as? Description }
    }
}
