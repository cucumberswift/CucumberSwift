/// The greetings the app shows. The scenarios in `Tests/Features/Greeting.feature` run this code in the app's process,
/// not in the test process.
enum Greeting {
    /// What the app shows when it starts.
    static func ready() -> String {
        "Ready"
    }

    /// What the app shows after the user taps the button named `name`.
    static func reply(for name: String) -> String {
        if name.hasPrefix("Prof ") {
            return "Hello, professor!"
        }
        if name.hasPrefix("Dr ") {
            return "Hello, doctor!"
        }
        return "Hello, \(name)!"
    }
}
