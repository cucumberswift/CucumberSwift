Feature: Greeting

  Background:
    Given the greeter is running

  Scenario: Greet someone
    When I greet "Ann"
    Then the reply is "Hello, Ann!"

  Scenario: Greet someone else
    When I greet "Bob"
    Then the reply is "Hello, Bob!"

  Scenario: Greet nobody
    When I greet ""
    Then the reply is "Hello, world!"

  Scenario: Greet someone 30 milliseconds later
    When I greet "later:30:Alexander the Great of Macedonia"
    And I wait 130 milliseconds
    Then the reply is "queued"

  Scenario: Greet a professor 200 milliseconds later
    When I greet "later:200:Prof Plum"
    And I wait 300 milliseconds
    Then the reply is "queued"

  Scenario: Greet a doctor 1 second later
    When I greet "later:1000:Dr Who"
    And I wait 1100 milliseconds
    Then the reply is "queued"

  @pause
  Scenario: Greet a nurse after the scenario
    When I greet "later:200:Nurse Joy"
    Then the reply is "queued"
