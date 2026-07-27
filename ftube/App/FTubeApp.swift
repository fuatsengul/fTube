import SwiftUI

@main
struct FTubeApp: App {
    @StateObject private var settings = AppSettings()
    @StateObject private var profiles = ProfileStore()
    @StateObject private var library = Library()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(settings)
                .environmentObject(profiles)
                .environmentObject(library)
                .preferredColorScheme(.dark)
        }
    }
}

/// Shows the profile picker until a profile is chosen, then the main tabs.
struct RootView: View {
    @EnvironmentObject private var profiles: ProfileStore
    @EnvironmentObject private var library: Library

    var body: some View {
        Group {
            if let current = profiles.current {
                RootTabView()
                    .id(current.id) // rebuild tabs when switching profiles
            } else {
                ProfilePickerView()
            }
        }
        .onChange(of: profiles.current) { _, profile in
            library.load(profile: profile?.id)
        }
    }
}
