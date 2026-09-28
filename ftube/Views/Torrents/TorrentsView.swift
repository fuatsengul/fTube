import SwiftUI

/// Search indexers, then stream the result straight from the torrent.
///
/// Nothing is downloaded to this device: TorrServer fetches pieces on demand and serves them
/// over HTTP, so playback starts once enough of the head has arrived.
struct TorrentsView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var profiles: ProfileStore
    @EnvironmentObject private var coordinator: PlaybackCoordinator

    @StateObject private var model = TorrentSearchModel()
    /// The torrent being opened or played, once a release is picked.
    @State private var opening: TorrentRelease?
    @State private var openError: String?
    /// Set when a release holds several episodes and the viewer has to choose.
    @State private var picker: TorrentPicker?

    private var isChild: Bool { profiles.current?.isChild ?? false }

    private static var debugQuery: String? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-torrentquery"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    var body: some View {
        Group {
            if isChild {
                // No allowlist equivalent exists for arbitrary torrents, so kids never get here.
                StatusView(systemImage: "lock.fill", title: "Not available on this profile")
            } else if !settings.torrentStreamingConfigured {
                StatusView(
                    systemImage: "server.rack",
                    title: "Set up torrent streaming",
                    message: "Add your TorrServer and Prowlarr addresses in Options → Torrent Streaming."
                )
            } else {
                TorrentSearchContainer(
                    model: model,
                    onQueryChanged: scheduleSearch,
                    onSelect: open,
                    isPlayable: { !settings.hideUnplayableReleases || $0.codec.playsDirectly },
                    emptyMessage: emptyMessage,
                    // Debug: `-torrentquery <text>` pre-fills the search bar.
                    initialQuery: Self.debugQuery
                )
                .ignoresSafeArea()
            }
        }
        .overlay { if opening != nil { openingOverlay } }
        .sheet(item: $picker) { picker in
            TorrentFilePicker(picker: picker) { file in
                self.picker = nil
                play(hash: picker.hash, file: file, title: picker.title, magnet: picker.magnet)
            }
        }
        .alert("Couldn't open", isPresented: .constant(openError != nil)) {
            Button("OK") { openError = nil }
        } message: {
            Text(openError ?? "")
        }
    }

    private var emptyMessage: String {
        if model.isSearching { return "Searching indexers…" }
        if let message = model.message { return message }
        if model.query.isEmpty { return "Search for something to stream." }
        return "Nothing found for “\(model.query)”."
    }

    private var openingOverlay: some View {
        ZStack {
            Color.black.opacity(0.75).ignoresSafeArea()
            VStack(spacing: 20) {
                ProgressView().scaleEffect(1.5)
                Text("Fetching file list…").font(.title3)
                Text("Waiting for peers to send the torrent's metadata.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Search

    private func scheduleSearch(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        model.searchTask?.cancel()
        model.query = trimmed
        guard trimmed.count >= 2 else {
            model.releases = []
            model.message = nil
            model.isSearching = false
            return
        }
        model.searchTask = Task {
            try? await Task.sleep(nanoseconds: 700_000_000)
            if Task.isCancelled { return }
            await runSearch(trimmed)
        }
    }

    private func runSearch(_ text: String) async {
        guard let api = ProwlarrAPI(urlString: settings.prowlarrURL, apiKey: settings.prowlarrAPIKey) else {
            model.message = "Add your Prowlarr address and API key in Options."
            return
        }
        let token = model.beginSearch()
        defer { model.finishSearch(token) }
        do {
            var found = try await api.search(text)
            if settings.hideUnplayableReleases {
                found = found.filter { $0.codec.playsDirectly && !$0.quality.exceedsDisplay }
            }
            guard !Task.isCancelled, token == model.generation else { return }
            model.releases = found
            if found.isEmpty && settings.hideUnplayableReleases {
                model.message = "Nothing this Apple TV can play directly.\nTurn off the H.264 filter in Options to see everything."
            }
        } catch {
            guard !Task.isCancelled, !error.isCancellation else { return }
            model.message = error.localizedDescription
        }
    }

    // MARK: - Opening a release

    private func open(_ release: TorrentRelease) {
        guard let api = TorrServerAPI(urlString: settings.torrServerURL) else {
            openError = "Add your TorrServer address in Options."
            return
        }
        opening = release
        Task {
            defer { opening = nil }
            do {
                let torrent = try await api.openTorrent(magnet: release.magnet)
                let videos = torrent.videoFiles
                guard !videos.isEmpty else {
                    openError = "No video files in this torrent."
                    return
                }
                if videos.count == 1 {
                    play(hash: torrent.hash, file: videos[0], title: release.title,
                         magnet: release.magnet)
                } else {
                    // A season pack: let them pick the episode rather than guessing.
                    picker = TorrentPicker(hash: torrent.hash, title: release.title,
                                           files: videos, magnet: release.magnet)
                }
            } catch {
                guard !error.isCancellation else { return }
                openError = error.localizedDescription
            }
        }
    }

    private func play(hash: String, file: TorrentFile, title: String, magnet: String) {
        guard let api = TorrServerAPI(urlString: settings.torrServerURL),
              let url = api.streamURL(hash: hash, file: file) else {
            openError = "Couldn't build a stream URL."
            return
        }
        coordinator.playTorrent(TorrentPlayback(
            hash: hash, url: url, title: ReleaseName.display(title), fileName: file.name,
            serverURL: settings.torrServerURL, fileSizeBytes: file.lengthBytes,
            magnet: magnet, fileIndex: file.id
        ))
    }
}

/// A release with several episodes inside, awaiting a choice.
struct TorrentPicker: Identifiable {
    let id = UUID()
    let hash: String
    let title: String
    let files: [TorrentFile]
    let magnet: String
}

/// Everything the player needs for one torrent stream.
struct TorrentPlayback: Identifiable {
    let id = UUID()
    let hash: String
    let url: URL
    let title: String
    let fileName: String
    let serverURL: String
    /// Needed to compute the OpenSubtitles hash for this exact file.
    var fileSizeBytes: Int64 = 0
    /// Kept so the item can be replayed from history after TorrServer has dropped it.
    var magnet: String = ""
    var fileIndex: Int = 0
    /// Carried through when replaying, so a remembered subtitle can be reused.
    var subtitleFileID: Int?

    /// The library's representation of this item.
    var libraryRef: TorrentRef {
        TorrentRef(magnet: magnet, infoHash: hash, fileIndex: fileIndex,
                   fileName: fileName, fileSizeBytes: fileSizeBytes,
                   subtitleFileID: subtitleFileID)
    }
}

/// File chooser for season packs — sorted by name so episodes read in order.
struct TorrentFilePicker: View {
    let picker: TorrentPicker
    let onPick: (TorrentFile) -> Void

    var body: some View {
        NavigationStack {
            List(picker.files.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) { file in
                Button {
                    onPick(file)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(file.name).lineLimit(2)
                            Text(file.sizeText).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "play.circle.fill").foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("\(picker.files.count) files")
        }
    }
}
