import SwiftUI

@main
struct A6000TetherApp: App {
    @StateObject private var controller = TetherController()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(controller)
                .preferredColorScheme(.dark)
        }
    }
}
