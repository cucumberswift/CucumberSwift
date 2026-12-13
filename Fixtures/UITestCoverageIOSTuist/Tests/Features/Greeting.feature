Feature: Greeting
  The app greets the name on the button that a user taps. The scenarios run in the test process, and the app runs in another one.

  Background:
    Given the greeter app is running

  Scenario: Greet someone by name
    When I tap "Ann"
    Then the reply is "Hello, Ann!"

  Scenario: Greet someone else
    When I tap "Bob"
    Then the reply is "Hello, Bob!"

  Scenario: Greet a professor
    When I tap "Prof Smith"
    Then the reply is "Hello, professor!"

  Scenario: Greet a doctor
    When I tap "Dr Who"
    Then the reply is "Hello, doctor!"
