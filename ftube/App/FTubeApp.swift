import SwiftUI

@main
struct FTubeApp: App {
    @StateObject private var settings = AppSettings()
    @StateObject private var profiles = ProfileStore()
    @StateObject private var library = Library()
    @StateObject private var screenTime = ScreenTime()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(settings)
                .environmentObject(profiles)
                .environmentObject(library)
                .environmentObject(screenTime)
                .preferredColorScheme(.dark)
        }
    }
}

/// Shows the profile picker until a profile is chosen, then the main tabs.
struct RootView: View {
    @EnvironmentObject private var profiles: ProfileStore
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var screenTime: ScreenTime

    private var args: [String] { ProcessInfo.processInfo.arguments }

    var body: some View {
        Group {
            if args.contains("-sleepdemo") {
                SleepingAnimalView()
            } else if let current = profiles.current {
                RootTabView()
                    .id(current.id) // rebuild tabs when switching profiles
            } else {
                ProfilePickerView()
            }
        }
        .onChange(of: profiles.current) { _, profile in
            library.load(profile: profile?.id)
            screenTime.configure(profile: profile)
        }
        .onAppear {
            // Debug: `-autoprofile` skips the picker; `-kidsdemo` enters the kids profile with
            // a 30-minute budget so the countdown pill can be inspected.
            let kids = args.contains("-kidsdemo")
            guard args.contains("-autoprofile") || kids, profiles.current == nil else { return }
            let target = kids ? profiles.profiles.first(where: \.isChild) : profiles.profiles.first
            guard let target else { return }
            if kids { screenTime.setLimit(30, for: target.id) }
            profiles.select(target)
            library.load(profile: target.id)
            screenTime.configure(profile: target)
        }
    }
}
