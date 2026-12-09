import SwiftUI

@main
struct A6000TetherApp: App {
    @StateObject private var studio = StudioController()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(studio)
                .preferredColorScheme(.dark)
        }
    }
}
