# Fails on purpose under the complete interop mode, and passes with a warning under limited. See the fixture's README.md.
Feature: XCTest assertions in Swift Testing steps
  Scenario: An XCTest assertion in a step
    When an XCTest assertion fails
    Then the step after the XCTest assertion prints the interop mode
