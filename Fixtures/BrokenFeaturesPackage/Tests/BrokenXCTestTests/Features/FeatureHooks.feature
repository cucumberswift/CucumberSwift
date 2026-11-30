# Broken on purpose: a BeforeFeature hook asks for scenario state, which must fail this feature's first step. See the fixture's README.md.
Feature: Scenario state in a feature hook
  Scenario: A feature hook asks for scenario state
    Given a defined step
    Then the step after a failed assertion never runs
