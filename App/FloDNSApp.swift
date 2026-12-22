import SwiftUI

@main
struct FloDNSApp: App {
    @State private var tunnel = TunnelController()

    var body: some Scene {
        WindowGroup {
            ContentView(tunnel: tunnel)
                .task { await tunnel.observe() }
        }
    }
}
