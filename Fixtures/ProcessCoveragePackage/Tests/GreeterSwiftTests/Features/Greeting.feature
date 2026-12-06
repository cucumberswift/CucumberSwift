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
