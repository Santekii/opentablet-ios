import SwiftUI

@main
struct OpenTabletApp: App {
    @StateObject private var settings = AppSettings()
    @StateObject private var store = ProfileStore()
    @StateObject private var orientation = OrientationManager()
    @StateObject private var input = TabletInputManager()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(settings)
                .environmentObject(store)
                .environmentObject(orientation)
                .environmentObject(input)
                .onAppear {
                    orientation.activate()
                    input.start()
                }
        }
    }
}
