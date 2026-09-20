import SwiftUI

/// Presents playback full-screen from any tab. A card tap sets `session`, which drives the
/// full-screen cover — there's no intermediate detail page.
@MainActor
final class PlaybackCoordinator: ObservableObject {
    @Published var session: PlaybackSession?
    /// Set to push a channel's video list over the current tab.
    @Published var channel: Channel?
    /// Set to play a torrent stream over the current tab.
    @Published var torrent: TorrentPlayback?

    func play(_ video: Video, startAt: Double? = nil) {
        session = PlaybackSession(video: video, startAt: startAt)
    }

    func openChannel(id: String, name: String) {
        channel = Channel(id: id, name: name)
    }

    func playTorrent(_ playback: TorrentPlayback) {
        torrent = playback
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
    @EnvironmentObject private var coordinator: PlaybackCoordinator
    @ObservedObject private var remote = RemoteServer.shared
    @Environment(\.scenePhase) private var scenePhase

    private var isChild: Bool { profiles.current?.isChild ?? false }

    /// Selected tab, so a debug launch argument can jump straight to one.
    @State private var selection = "home"
    /// The sidebar's profile row, which acts as a button rather than a real tab.
    private static let profileTab = "profile"

    var body: some View {
        // Apple TV-style left sidebar (the `.sidebarAdaptable` style Swiftfin uses). It sits
        // collapsed as a narrow icon rail while you're in the content, and expands over it only
        // while it has focus — so the in-view category menus (CategoryLayout) start clear of the
        // rail and the two never fight for the same space.
        TabView(selection: $selection) {
            // Selecting the name goes straight to "Who's watching?" — no intermediate screen.
            Tab(profiles.current?.name ?? "Profile", systemImage: "person.crop.circle", value: Self.profileTab) {
                Color.clear
            }

            Tab("Home", systemImage: "house.fill", value: "home") {
                HomeView()
            }

            // Browsable channel tiles: the approved list for kids, followed channels for adults.
            Tab("Channels", systemImage: "person.2.fill", value: "channels") {
                ChannelsView()
            }

            if !isChild || profiles.childSearchEnabled {
                Tab("Search", systemImage: "magnifyingglass", value: "search", role: .search) {
                    SearchView()
                }
            }

            Tab("Saved", systemImage: "bookmark.fill", value: "saved") {
                SavedView()
            }

            // Streaming straight from a torrent. Adults only: there's no approved-channel
            // equivalent for arbitrary releases, so a kids profile never sees this.
            if !isChild && settings.torrentStreamingConfigured {
                Tab("Torrents", systemImage: "arrow.down.circle", value: "torrents") {
                    TorrentsView()
                }
            }

            // Kids don't get History — Home already leads with "Watch Again".
            if !isChild {
                Tab("History", systemImage: "clock.arrow.circlepath", value: "history") {
                    HistoryView()
                }

                Tab("Options", systemImage: "gearshape.fill", value: "options") {
                    OptionsView()
                }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        // The profile entry behaves as a button: landing on it returns to the picker.
        .onChange(of: selection) { _, new in
            guard new == Self.profileTab else { return }
            selection = "home"          // so we're back on Home next time in
            profiles.signOut()
        }
        // Only the screen-time pill stays pinned; the profile lives in the sidebar.
        .overlay(alignment: .topTrailing) {
            ScreenTimePill()
                .padding(.trailing, 60)
                .padding(.top, 30)
        }
        .fullScreenCover(item: $coordinator.session) { session in
            DirectPlayerView(video: session.video, startOverride: session.startAt)
                .ignoresSafeArea()
        }
        .fullScreenCover(item: $coordinator.torrent) { playback in
            TorrentPlayerView(playback: playback)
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
            if let i = args.firstIndex(of: "-tab"), i + 1 < args.count { selection = args[i + 1] }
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
        .onChange(of: settings.torrServerURL) { _, _ in syncRemoteServer() }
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
        remote.acceptsMagnets = !isChild && settings.torrentStreamingConfigured
        remote.setEnabled(settings.remoteEnabled && !isChild)
    }

    /// Turns a pushed link into real playback.
    private func playRemote(_ request: RemotePlayRequest) async {
        switch request.kind {
        case let .youtube(videoID, startSeconds):
            await playRemoteVideo(videoID, startSeconds: startSeconds)
        case let .magnet(magnet):
            await playRemoteMagnet(magnet)
        }
    }

    /// The id alone is enough to start, but fetching details first means the player, history
    /// and Now Playing get a proper title.
    private func playRemoteVideo(_ videoID: String, startSeconds: Int?) async {
        let start = startSeconds.map(Double.init)
        let placeholder = Video(id: videoID, title: "Loading…",
                                author: "", authorID: "", lengthSeconds: 0)
        guard let api = settings.api else {
            coordinator.play(placeholder, startAt: start)
            return
        }
        do {
            let details = try await api.videoDetails(id: videoID)
            coordinator.play(details.video, startAt: start)
        } catch {
            FTLog("remote: couldn't load \(videoID) — \(error.localizedDescription)")
            coordinator.play(placeholder, startAt: start)   // let the player try anyway
        }
    }

    /// Opens a pushed magnet and plays its main video file. Multi-file releases just take the
    /// largest video — there's nobody at the TV to pick from a list when a link is pushed.
    private func playRemoteMagnet(_ magnet: String) async {
        guard let api = TorrServerAPI(urlString: settings.torrServerURL) else { return }
        do {
            let torrent = try await api.openTorrent(magnet: magnet)
            guard let file = torrent.primaryVideo,
                  let url = api.streamURL(hash: torrent.hash, file: file) else {
                FTLog("remote: magnet had no playable video file")
                return
            }
            coordinator.playTorrent(TorrentPlayback(
                hash: torrent.hash, url: url, title: torrent.name,
                fileName: file.name, serverURL: settings.torrServerURL
            ))
        } catch {
            FTLog("remote: magnet failed — \(error.localizedDescription)")
        }
    }
}
