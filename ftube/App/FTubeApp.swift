import SwiftUI

@main
struct FTubeApp: App {
    @StateObject private var settings = AppSettings()
    @StateObject private var profiles = ProfileStore()
    @StateObject private var library = Library()
    @StateObject private var screenTime = ScreenTime()
    @StateObject private var coordinator = PlaybackCoordinator()
    @StateObject private var torrentQueue = TorrentQueue()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(settings)
                .environmentObject(profiles)
                .environmentObject(library)
                .environmentObject(screenTime)
                .environmentObject(coordinator)
                .environmentObject(torrentQueue)
                .environment(\.torrentQueue, torrentQueue)
                .preferredColorScheme(.dark)
        }
    }
}

/// Shows the profile picker until a profile is chosen, then the main tabs.
struct RootView: View {
    @EnvironmentObject private var profiles: ProfileStore
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var screenTime: ScreenTime
    @EnvironmentObject private var coordinator: PlaybackCoordinator
    @Environment(\.scenePhase) private var scenePhase

    /// When the app last went away, so we can ask who's watching after a real absence.
    @State private var leftAt: Date?
    /// Away longer than this and the profile picker comes back — someone else may be watching.
    private let reaskAfter: TimeInterval = 10 * 60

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
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background, .inactive:
                if leftAt == nil { leftAt = Date() }
            case .active:
                // Coming back after a while, return to "Who's watching?" rather than dropping
                // straight into whoever was last using it — unless a video is open, in which
                // case the viewer clearly just stepped out of the app and wants to carry on.
                if let leftAt, Date().timeIntervalSince(leftAt) > reaskAfter,
                   profiles.current != nil, coordinator.session == nil {
                    profiles.signOut()
                }
                leftAt = nil
            @unknown default:
                break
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
