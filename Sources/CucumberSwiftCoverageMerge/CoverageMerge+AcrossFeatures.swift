//
//  CoverageMerge+AcrossFeatures.swift
//  CucumberSwiftCoverageMerge
//
//  `cucumberswift-cli coverage merge --across-features` (#631): the scenarios that other features' scenarios cover.
//

import Foundation

extension CoverageMerge {
    /// A scenario whose code, after its Background, the scenarios of other features run, and one of those scenarios.
    struct AcrossFeaturesFinding {
        /// The first scenario of the group: the scenario itself, or the first example of a Scenario Outline.
        let scenario: MergedScenario
        let partner: MergedScenario
        /// The time the whole group took: every example of a Scenario Outline.
        let duration: TimeInterval
    }

    /// What the comparison of every scenario with the scenarios of the other features found.
    struct AcrossFeatures {
        let findings: [AcrossFeaturesFinding]
        /// The time the scenarios in ``findings`` took, each for its whole duration.
        let wastedTime: TimeInterval
        /// The time all the scenarios took.
        let duration: TimeInterval
    }

    /// Compares each scenario with the scenarios of every other feature, leaving out the code each ran in its
    /// feature's Background, scenarios tagged `@redundant`, and the scenarios that are redundant within their own
    /// feature or Rule, which that feature's issues report already. A Scenario Outline's examples count as one
    /// group. Of scenarios that run the same code, the later one is the redundant one, as it is within a feature.
    func acrossFeatures() -> AcrossFeatures {
        let ordered = scenarios.sorted { ($0.feature, $0.scenario.line) < ($1.feature, $1.scenario.line) }
        // A group is one feature's: two features may each have a group named after the same line.
        func namespaced(_ merged: MergedScenario) -> CoverageScores.Scenario {
            let scenario = merged.scenario
            return CoverageScores.Scenario(name: scenario.name,
                                           line: scenario.line,
                                           tags: scenario.tags,
                                           duration: scenario.duration,
                                           regions: scenario.regions,
                                           group: "\(merged.feature)\u{0}\(scenario.group)")
                .with(backgroundRegions: scenario.backgroundRegions)
        }
        let all = ordered.map(namespaced)
        let redundantEverywhere = CoverageScores.redundancy(of: all, detections: nil).redundantGroups

        struct Part: Hashable {
            let feature: String
            let rule: ScenarioRule?
        }
        var redundantInPart = Set<String>()
        for part in Set(ordered.map { Part(feature: $0.feature, rule: $0.rule) }) {
            let inPart = ordered.filter { $0.feature == part.feature && $0.rule == part.rule }.map(namespaced)
            redundantInPart.formUnion(CoverageScores.redundancy(of: inPart, detections: nil).redundantGroups)
        }

        var findings = [AcrossFeaturesFinding]()
        var seen = Set<String>()
        for merged in ordered {
            let group = namespaced(merged).group
            guard seen.insert(group).inserted else { continue }
            let members = ordered.filter { namespaced($0).group == group }
            guard !members.contains(where: { $0.scenario.isTaggedRedundant }),
                  redundantEverywhere.contains(group),
                  !redundantInPart.contains(group) else { continue }
            // A Scenario Outline's examples are judged together, by the code they run all in all.
            let own = members.reduce(into: Set<Int>()) { $0.formUnion($1.scenario.countedRegions) }
            let others = ordered.filter { $0.feature != merged.feature && !$0.scenario.isTaggedRedundant }
            let covered = others.reduce(into: Set<Int>()) { $0.formUnion($1.scenario.countedRegions) }
            guard !own.isEmpty, own.isSubset(of: covered) else { continue }
            // The first scenario of another feature that runs the most of this group's code.
            var partner = others[0]
            var most = -1
            for other in others {
                let shared = own.intersection(other.scenario.countedRegions).count
                if shared > most { (partner, most) = (other, shared) }
            }
            findings.append(AcrossFeaturesFinding(scenario: merged,
                                                  partner: partner,
                                                  duration: members.reduce(0) { $0 + $1.scenario.duration }))
        }
        return AcrossFeatures(findings: findings,
                              wastedTime: findings.reduce(0) { $0 + $1.duration },
                              duration: ordered.reduce(0) { $0 + $1.scenario.duration })
    }

    /// Prints the warnings and the closing line of the comparison, as `report` prints a feature's issues.
    func reportAcrossFeatures(output: (String) -> Void) {
        let result = acrossFeatures()
        func place(_ merged: MergedScenario) -> String {
            "\(merged.file?.path ?? merged.feature):\(max(merged.scenario.line, 1))"
        }
        for finding in result.findings {
            output("\(place(finding.scenario)): warning: Scenario \"\(finding.scenario.scenario.name)\" runs only code that "
                + "scenarios of other features run, such as \"\(finding.partner.scenario.name)\" (\(place(finding.partner)))")
        }
        output("Across features: \(CoverageReport.count(result.findings.count, "redundant scenario")), "
            + "about \(CoverageReport.seconds(result.wastedTime)) of \(CoverageReport.seconds(result.duration))")
    }
}
