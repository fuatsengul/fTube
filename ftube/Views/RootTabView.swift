import SwiftUI

/// Presents playback full-screen from any tab. A card tap sets `session`, which drives the
/// full-screen cover — there's no intermediate detail page.
@MainActor
final class PlaybackCoordinator: ObservableObject {
    @Published var session: PlaybackSession?

    func play(_ video: Video) {
        session = PlaybackSession(video: video)
    }
}

struct PlaybackSession: Identifiable {
    let id = UUID()
    let video: Video
}

/// Swiftfin-style top tab bar: Home, Search, History, Saved, Options.
struct RootTabView: View {
    @EnvironmentObject private var settings: AppSettings
    @StateObject private var coordinator = PlaybackCoordinator()

    var body: some View {
        TabView {
            HomeView()
                .tabItem { Label("Home", systemImage: "house.fill") }

            SearchView()
                .tabItem { Label("Search", systemImage: "magnifyingglass") }

            HistoryView()
                .tabItem { Label("History", systemImage: "clock.arrow.circlepath") }

            SavedView()
                .tabItem { Label("Saved", systemImage: "bookmark.fill") }

            OptionsView()
                .tabItem { Label("Options", systemImage: "gearshape.fill") }
        }
        .environmentObject(coordinator)
        .fullScreenCover(item: $coordinator.session) { session in
            DirectPlayerView(video: session.video)
                .ignoresSafeArea()
        }
        .onAppear {
            // Debug: `-autoplay <videoID>` launches straight into playback for diagnostics.
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-hq") { settings.preferHighQuality = true }
            if let i = args.firstIndex(of: "-autoplay"), i + 1 < args.count {
                let id = args[i + 1]
                coordinator.play(Video(id: id, title: "Autoplay Test", author: "", authorID: "", lengthSeconds: 0))
            }
        }
    }
}
