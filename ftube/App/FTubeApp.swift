import SwiftUI

@main
struct FTubeApp: App {
    @StateObject private var settings = AppSettings()
    @StateObject private var library = Library()

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environmentObject(settings)
                .environmentObject(library)
                .preferredColorScheme(.dark)
        }
    }
}
