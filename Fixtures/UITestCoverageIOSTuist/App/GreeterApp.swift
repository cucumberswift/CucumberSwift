import SwiftUI

@main
struct GreeterApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

struct ContentView: View {
    @State private var reply = Greeting.ready()

    var body: some View {
        VStack(spacing: 12) {
            ForEach(["Ann", "Bob", "Prof Smith", "Dr Who"], id: \.self) { name in
                Button(name) {
                    reply = Greeting.reply(for: name)
                }
                .accessibilityIdentifier(name)
            }
            Text(reply)
                .accessibilityIdentifier("reply")
        }
        .padding()
    }
}
