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
    /// Progress or failure of a link pushed from a phone.
    ///
    /// A magnet can take most a minute to find peers and fetch its metadata, and without this
    /// the TV simply sat there showing nothing — indistinguishable from the push not arriving.
    @Published var remoteStatus: RemoteStatus?

    struct RemoteStatus: Identifiable, Equatable {
        let id = UUID()
        let message: String
        var isError = false
    }

    /// Shows a toast. Pass `sticky` for progress that the caller will clear itself; anything
    /// else clears on a timer — an informational toast used to stay up indefinitely.
    func showRemoteStatus(_ message: String, isError: Bool = false, sticky: Bool = false) {
        let status = RemoteStatus(message: message, isError: isError)
        remoteStatus = status
        guard !sticky else { return }
        Task { @MainActor in
            // Errors linger long enough to read from the sofa.
            try? await Task.sleep(nanoseconds: isError ? 6_000_000_000 : 3_000_000_000)
            if remoteStatus?.id == status.id { remoteStatus = nil }
        }
    }

    func play(_ video: Video, startAt: Double? = nil, incognito: Bool = false) {
        // A torrent-backed item can't be opened synchronously: TorrServer may have dropped it,
        // so the magnet has to be re-added and its metadata fetched first.
        if video.isTorrent {
            torrentToResolve = video
        } else {
            session = PlaybackSession(video: video, startAt: startAt, incognito: incognito)
        }
    }

    /// Removes a torrent and its cache from the server. Set by RootTabView, which has the
    /// settings; used by erase, so a forgotten item leaves nothing on the server either.
    var dropTorrentOnServer: ((String) -> Void)?

    /// A library item awaiting its torrent being re-added before it can play.
    @Published var torrentToResolve: Video?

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
    /// Pushed with the web page's incognito switch on: nothing is recorded.
    var incognito = false
}

/// Swiftfin-style top tab bar. Adults get the full set; kids profiles get a reduced set with
/// no Options (and no Search unless a parent enables it), plus a Switch-Profile tab.
struct RootTabView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var profiles: ProfileStore
    @EnvironmentObject private var coordinator: PlaybackCoordinator
    @ObservedObject private var remote = RemoteServer.shared
    /// Non-observing: this view only enqueues, and observing re-evaluated the entire tab view
    /// every time a download's progress ticked.
    @Environment(\.torrentQueue) private var queue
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
            // The picker itself, inline. Signing out when this tab was selected meant merely
            // moving focus past it in the sidebar kicked you out — tvOS selects tabs on focus.
            // Nothing changes now until a profile is actually chosen.
            Tab(profiles.current?.name ?? "Profile", systemImage: "person.crop.circle", value: Self.profileTab) {
                ProfilePickerView(onChosen: { selection = "home" })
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
        // Only the screen-time pill stays pinned; the profile lives in the sidebar.
        .overlay(alignment: .topTrailing) {
            VStack(alignment: .trailing, spacing: 12) {
                ScreenTimePill()
                // Search shows the queue as a reachable section of its own collection, since
                // its presented search controller makes this overlay unreachable.
                if selection != "search" { TorrentQueueBanner() }
            }
            .padding(.trailing, 60)
            .padding(.top, 4)
        }
        .overlay(alignment: .bottom) {
            if let status = coordinator.remoteStatus {
                HStack(spacing: 16) {
                    if status.isError {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    } else {
                        ProgressView()
                    }
                    Text(status.message).font(.title3)
                }
                .padding(.horizontal, 36)
                .padding(.vertical, 22)
                .background(Capsule().fill(.black.opacity(0.85)))
                .overlay(Capsule().strokeBorder(.white.opacity(0.2), lineWidth: 1))
                .padding(.bottom, 80)
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: coordinator.remoteStatus)
        .fullScreenCover(item: $coordinator.session) { session in
            DirectPlayerView(video: session.video, startOverride: session.startAt,
                             incognito: session.incognito)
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
            // Torrents sent from the web page start by themselves once ready — unless something
            // is already playing, in which case they wait in the banner.
            let coordinator = self.coordinator
            let settings = self.settings
            queue?.onAutoPlay = { [weak queue] item in
                guard let queue, coordinator.session == nil, coordinator.torrent == nil else { return }
                queue.play(item, coordinator: coordinator, torrServerURL: settings.torrServerURL)
            }
            // A command from the web page that switched profiles arrives before this view does.
            if let request = remote.request {
                remote.request = nil
                Task { await playRemote(request) }
            }
            coordinator.dropTorrentOnServer = { hash in
                guard let api = TorrServerAPI(urlString: settings.torrServerURL) else { return }
                Task.detached { await api.remove(hash: hash) }
            }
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
        // A torrent item was chosen from history or favourites.
        .onChange(of: coordinator.torrentToResolve) { _, video in
            guard let video else { return }
            coordinator.torrentToResolve = nil
            Task { await replayTorrent(video) }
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
            await playRemoteVideo(videoID, startSeconds: startSeconds, incognito: request.incognito)
        case let .magnet(magnet):
            await playRemoteMagnet(magnet, incognito: request.incognito, title: request.title,
                                   autoPlay: request.autoPlay)
        }
    }

    /// The id alone is enough to start, but fetching details first means the player, history
    /// and Now Playing get a proper title.
    private func playRemoteVideo(_ videoID: String, startSeconds: Int?, incognito: Bool) async {
        let start = startSeconds.map(Double.init)
        let placeholder = Video(id: videoID, title: "Loading…",
                                author: "", authorID: "", lengthSeconds: 0)
        guard let api = settings.api else {
            coordinator.play(placeholder, startAt: start, incognito: incognito)
            return
        }
        do {
            let details = try await api.videoDetails(id: videoID)
            coordinator.play(details.video, startAt: start, incognito: incognito)
        } catch {
            FTLog("remote: couldn't load \(incognito ? "an incognito link" : videoID) — \(error.localizedDescription)")
            coordinator.play(placeholder, startAt: start, incognito: incognito)   // let the player try anyway
        }
    }

    /// Opens a pushed magnet and plays its main video file. Multi-file releases just take the
    /// largest video — there's nobody at the TV to pick from a list when a link is pushed.
    /// Re-opens a torrent from the library and plays it.
    ///
    /// The file may still be cached on the server, in which case this is immediate; otherwise
    /// the magnet is re-added and we wait for peers, which is why it reports progress.
    private func replayTorrent(_ video: Video) async {
        guard let ref = video.torrent else { return }
        guard let api = TorrServerAPI(urlString: settings.torrServerURL) else {
            coordinator.showRemoteStatus("Torrent streaming isn't set up in Options.", isError: true)
            return
        }
        coordinator.showRemoteStatus("Opening \(video.title)…", sticky: true)
        defer { if coordinator.remoteStatus?.isError == false { coordinator.remoteStatus = nil } }
        do {
            let torrent = try await api.openTorrent(magnet: ref.magnet)
            // Prefer the exact file that was watched; fall back to the main video if the
            // release's contents have shifted.
            let file = torrent.files.first { $0.id == ref.fileIndex } ?? torrent.primaryVideo
            guard let file, let url = api.streamURL(hash: torrent.hash, file: file) else {
                coordinator.showRemoteStatus("That file isn't in the torrent any more.", isError: true)
                return
            }
            coordinator.playTorrent(TorrentPlayback(
                hash: torrent.hash, url: url, title: video.title, fileName: file.name,
                serverURL: settings.torrServerURL, fileSizeBytes: file.lengthBytes,
                magnet: ref.magnet, fileIndex: file.id, subtitleFileID: ref.subtitleFileID
            ))
        } catch {
            coordinator.showRemoteStatus(
                "Couldn't reopen this — the torrent may have no seeders now.", isError: true)
        }
    }

    /// Queues a pushed magnet rather than blocking on it. Finding peers and fetching
    /// metadata can take most a minute, so it prepares behind the banner while you carry on.
    private func playRemoteMagnet(_ magnet: String, incognito: Bool, title: String?, autoPlay: Bool) async {
        guard let api = TorrServerAPI(urlString: settings.torrServerURL) else {
            coordinator.showRemoteStatus("Torrent streaming isn't set up in Options.", isError: true)
            return
        }
        queue?.enqueue(magnet: magnet, api: api, title: title ?? "Torrent", incognito: incognito,
                       autoPlay: autoPlay)
        if autoPlay { coordinator.showRemoteStatus("Preparing “\(title ?? "torrent")” — it starts when ready") }
    }
}
