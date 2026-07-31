import SwiftUI

/// Presents playback full-screen from any tab. A card tap sets `session`, which drives the
/// full-screen cover — there's no intermediate detail page.
@MainActor
final class PlaybackCoordinator: ObservableObject {
    @Published var session: PlaybackSession?
    /// Set to push a channel's video list over the current tab.
    @Published var channel: Channel?

    func play(_ video: Video, startAt: Double? = nil) {
        session = PlaybackSession(video: video, startAt: startAt)
    }

    func openChannel(id: String, name: String) {
        channel = Channel(id: id, name: name)
    }
}

struct PlaybackSession: Identifiable {
    let id = UUID()
    let video: Video
    /// Only set for links pushed with a timestamp; otherwise the saved resume position wins.
    var startAt: Double?
}

/// Swiftfin-style top tab bar. Adults get the full set; kids profiles get a reduced set with
/// no Options (and no Search unless a parent enables it), plus a Switch-Profile tab.
struct RootTabView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var profiles: ProfileStore
    @StateObject private var coordinator = PlaybackCoordinator()
    @ObservedObject private var remote = RemoteServer.shared
    @Environment(\.scenePhase) private var scenePhase

    private var isChild: Bool { profiles.current?.isChild ?? false }

    /// Selected tab, so a debug launch argument can jump straight to one.
    @State private var selection = "home"

    var body: some View {
        TabView(selection: $selection) {
            HomeView()
                .tabItem { Label("Home", systemImage: "house.fill") }
                .tag("home")

            // Browsable channel tiles: the approved list for kids, watched channels for adults.
            ChannelsView()
                .tabItem { Label("Channels", systemImage: "person.2.fill") }
                .tag("channels")

            if !isChild || profiles.childSearchEnabled {
                SearchView()
                    .tabItem { Label("Search", systemImage: "magnifyingglass") }
                    .tag("search")
            }

            // Kids don't get a History tab — Home already leads with "Watch Again".
            if !isChild {
                HistoryView()
                    .tabItem { Label("History", systemImage: "clock.arrow.circlepath") }
                    .tag("history")
            }

            SavedView()
                .tabItem { Label("Saved", systemImage: "bookmark.fill") }
                .tag("saved")

            // Kids have no Options tab; they switch profiles with the corner button.
            if !isChild {
                OptionsView()
                    .tabItem { Label("Options", systemImage: "gearshape.fill") }
                    .tag("options")
            }
        }
        // One persistent profile button in the top-right corner, across every tab. Sitting on
        // the tab-bar row keeps it reachable: press right from the last tab.
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 20) {
                ScreenTimePill()      // kids only; hides itself when no limit is set
                ProfileMenu(diameter: 62)
            }
            .padding(.trailing, 60)
        }
        .environmentObject(coordinator)
        .fullScreenCover(item: $coordinator.session) { session in
            DirectPlayerView(video: session.video, startOverride: session.startAt)
                .ignoresSafeArea()
        }
        .fullScreenCover(item: $coordinator.channel) { channel in
            ChannelVideosView(channel: channel)
                .environmentObject(coordinator)
        }
        .onAppear {
            // Debug: `-autoplay <videoID>` launches straight into playback for diagnostics.
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-searchdemo") { selection = "search" }
            if args.contains("-hq") { settings.preferHighQuality = true }
            if let i = args.firstIndex(of: "-autoplay"), i + 1 < args.count {
                let id = args[i + 1]
                coordinator.play(Video(id: id, title: "Autoplay Test", author: "", authorID: "", lengthSeconds: 0))
            }
            syncRemoteServer()
        }
        // A kids profile must never be remote-controllable: a link pushed from a phone would
        // otherwise sail straight past the approved-channel allowlist.
        .onChange(of: isChild) { _, _ in syncRemoteServer() }
        .onChange(of: settings.remoteEnabled) { _, _ in syncRemoteServer() }
        // tvOS closes our listening socket while the app is off screen, and it never comes back
        // on its own — so rebuild it every time we return to the foreground.
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: remote.resume()
            case .background: remote.suspend()
            default: break   // .inactive is transient; tearing down there just causes churn
            }
        }
        // A link arrived from the web page or a browser extension.
        .onChange(of: remote.request) { _, request in
            guard let request else { return }
            remote.request = nil
            Task { await playRemote(request) }
        }
    }

    /// The server runs only when it's switched on *and* an adult profile is active.
    private func syncRemoteServer() {
        remote.isAccepting = !isChild
        remote.setEnabled(settings.remoteEnabled && !isChild)
    }

    /// Turns a pushed video id into real playback. The id alone is enough to start, but
    /// fetching details first means the player, history and Now Playing get a proper title.
    private func playRemote(_ request: RemotePlayRequest) async {
        let start = request.startSeconds.map(Double.init)
        let placeholder = Video(id: request.videoID, title: "Loading…",
                                author: "", authorID: "", lengthSeconds: 0)
        guard let api = settings.api else {
            coordinator.play(placeholder, startAt: start)
            return
        }
        do {
            let details = try await api.videoDetails(id: request.videoID)
            coordinator.play(details.video, startAt: start)
        } catch {
            FTLog("remote: couldn't load \(request.videoID) — \(error.localizedDescription)")
            coordinator.play(placeholder, startAt: start)   // let the player try anyway
        }
    }
}
