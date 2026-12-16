import SwiftUI

@main
struct MacKTVApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .environmentObject(model.settings)
                .environmentObject(model.library)
                .preferredColorScheme(.dark)
        }
        .windowStyle(.titleBar)
    }
}
