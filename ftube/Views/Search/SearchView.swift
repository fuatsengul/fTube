import SwiftUI

/// One search across both sources.
///
/// YouTube and torrent results keep separate sections rather than being merged into one list:
/// they answer the same question in different forms, and a release row carries information
/// (seeders, codec, size) that has no equivalent on a video card.
struct SearchView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var profiles: ProfileStore
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var coordinator: PlaybackCoordinator
    @EnvironmentObject private var queue: TorrentQueue
    @EnvironmentObject private var watchList: WatchList

    // Safe to observe: results live in a UIKit collection view, so an update pushes data into
    // it rather than rebuilding a hosted SwiftUI view (which used to reset focus).
    @StateObject private var model = SearchResultsModel()

    /// On a kids profile, results are restricted to the channels a parent approved — and
    /// torrents are excluded outright, since there's no allowlist equivalent for them.
    private var isChild: Bool { profiles.current?.isChild ?? false }

    /// Debug: `-searchquery <text>` pre-fills the field, since the on-screen keyboard can't be
    /// driven from a script.
    private static var debugQuery: String? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-searchquery"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }
    private var searchesTorrents: Bool {
        !isChild && settings.torrentStreamingConfigured
            && ProwlarrAPI(urlString: settings.prowlarrURL, apiKey: settings.prowlarrAPIKey) != nil
    }

    var body: some View {
        TVSearchContainer(
            model: model,
            placeholder: searchesTorrents ? "Search videos and torrents" : "Search videos",
            onQueryChanged: scheduleSearch,
            onSelect: { commit(); coordinator.play($0) },
            watchedFractions: watchedFractions,
            emptyMessage: emptyMessage,
            menuProvider: { video in
                VideoActionsProvider(library: library, profiles: profiles, coordinator: coordinator)
                    .menu(for: video)
            },
            onSelectRelease: { commit(); enqueue($0) },
            onResultsFocused: commit,
            onSelectRecent: { term in
                model.searchTask?.cancel()
                model.query = term
                model.searchTask = Task { await runSearch(term) }
            },
            onRemoveRecent: { library.removeSearch($0) },
            isPlayable: { !settings.hideUnplayableReleases || $0.codec.playsDirectly },
            showsScopeBar: searchesTorrents,
            onScopeChange: changeScope,
            queued: queue.items,
            onSelectQueued: playQueued,
            onRemoveQueued: { queue.remove($0.id, api: TorrServerAPI(urlString: settings.torrServerURL)) },
            initialQuery: Self.debugQuery
        )
        .ignoresSafeArea()
        .onAppear {
            model.recents = library.searchHistory
            model.watchlist = watchItems
        }
        .onChange(of: watchList.items) { _, _ in model.watchlist = watchItems }
    }

    /// The watch list is a list of things to find releases for, so it only shows where torrents
    /// can be searched — never on a kids profile. A dozen is plenty above the recent searches.
    private var watchItems: [WatchItem] {
        guard searchesTorrents else { return [] }
        return Array(watchList.unwatched(for: profiles.current?.id).prefix(12))
    }

    private var watchedFractions: [String: Double] {
        var result: [String: Double] = [:]
        for video in model.videos {
            if let fraction = library.watchedFraction(for: video) { result[video.id] = fraction }
        }
        return result
    }

    private var emptyMessage: String {
        if model.isSearching { return "Searching…" }
        if let message = model.message { return message }
        if isChild && profiles.approvedChannels.isEmpty {
            return "A grown-up needs to approve some channels first,\nin Options → Parental Controls."
        }
        if model.query.isEmpty {
            if isChild {
                return "Find videos from your \(profiles.approvedChannels.count) channels."
            }
            switch model.scope {
            case .all: return "Search YouTube and torrents."
            case .videos: return "Searching YouTube only — no ads, no tracking."
            case .torrents: return "Searching torrents only."
            }
        }
        return "Nothing matches “\(model.query)”."
    }

    // MARK: - Searching

    private func scheduleSearch(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        model.searchTask?.cancel()
        model.query = trimmed
        guard !trimmed.isEmpty else {
            model.videos = []
            model.releases = []
            model.message = nil
            model.isSearching = false
            model.recents = library.searchHistory
            return
        }
        model.searchTask = Task {
            // Let typing settle before hitting either server.
            try? await Task.sleep(nanoseconds: 600_000_000)
            if Task.isCancelled { return }
            await runSearch(trimmed)
        }
    }

    /// Switching source re-runs the current query, since the scope decides which services are
    /// asked — not merely which results are shown.
    private func changeScope(_ scope: SearchScope) {
        model.scope = scope
        let text = model.query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        model.searchTask?.cancel()
        model.searchTask = Task { await runSearch(text) }
    }

    /// Queries the sources in scope, in parallel. A slow indexer shouldn't hold up YouTube
    /// results, so each section fills in as it arrives rather than waiting for the other.
    ///
    /// The scope gates the request itself: choosing Torrents means the query is never sent to
    /// Invidious at all, rather than being sent and then hidden.
    private func runSearch(_ text: String) async {
        let token = model.beginSearch()
        defer { model.finishSearch(token) }

        model.recents = library.searchHistory
        let scope = model.scope
        if scope == .torrents { model.videos = [] }
        if scope == .videos { model.releases = [] }

        await withTaskGroup(of: Void.self) { group in
            if scope != .torrents {
                group.addTask { await searchVideos(text, token: token) }
            }
            if scope != .videos, searchesTorrents {
                group.addTask { await searchReleases(text, token: token) }
            } else if !searchesTorrents {
                await MainActor.run { model.releases = [] }
            }
        }

        // Not recorded here: this runs after every pause in typing, so it would save each
        // intermediate keystroke. A query is remembered when it's committed to — see commit().
    }

    /// Remembers the current query once the viewer acts on it: moving into the results, or
    /// choosing something from them.
    private func commit() {
        let text = model.query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, text != model.lastCommitted,
              !model.videos.isEmpty || !model.releases.isEmpty else { return }
        model.lastCommitted = text
        library.recordSearch(text)
        model.recents = library.searchHistory
    }

    @MainActor
    private func searchVideos(_ text: String, token: Int) async {
        guard let api = settings.api else {
            model.message = "Set an Invidious server in Options."
            return
        }
        do {
            let found: [Video]
            if isChild {
                found = try await api.search(text, withinChannels: profiles.approvedChannels.map(\.id))
            } else {
                found = try await api.search(text)
            }
            guard !Task.isCancelled, token == model.searchGeneration else { return }
            model.videos = library.removingBlocked(found.deduplicatedByID())
            model.page = 1
            model.canLoadMore = !isChild && !found.isEmpty
            model.loadMore = { loadMoreResults(text) }
        } catch {
            guard !Task.isCancelled, !error.isCancellation else { return }
            model.message = error.localizedDescription
        }
    }

    @MainActor
    private func searchReleases(_ text: String, token: Int) async {
        guard let api = ProwlarrAPI(urlString: settings.prowlarrURL, apiKey: settings.prowlarrAPIKey) else { return }
        do {
            var found = try await api.search(text)
            if settings.hideUnplayableReleases {
                found = found.filter { $0.codec.playsDirectly && !$0.quality.exceedsDisplay }
            }
            guard !Task.isCancelled, token == model.searchGeneration else { return }
            model.releases = Array(found.prefix(20))
        } catch {
            // A failing indexer shouldn't wipe out the video results beside it.
            guard !Task.isCancelled, !error.isCancellation else { return }
            model.releases = []
        }
    }

    /// Plays a queued torrent, or dismisses it if it failed.
    private func playQueued(_ item: QueuedTorrent) {
        let api = TorrServerAPI(urlString: settings.torrServerURL)
        if case .failed = item.state {
            queue.remove(item.id, api: api)
            return
        }
        queue.play(item, coordinator: coordinator, torrServerURL: settings.torrServerURL)
    }

    /// Chosen releases go through the queue, so finding peers and buffering happens behind the
    /// banner instead of holding the screen.
    private func enqueue(_ release: TorrentRelease) {
        guard let api = TorrServerAPI(urlString: settings.torrServerURL) else { return }
        queue.enqueue(magnet: release.magnet, api: api,
                      title: ReleaseName.display(release.title))
        coordinator.showRemoteStatus("Added “\(ReleaseName.display(release.title))” — preparing…")
    }

    private func loadMoreResults(_ text: String) {
        guard model.canLoadMore, !model.isLoadingMore, let api = settings.api else { return }
        model.isLoadingMore = true
        let nextPage = model.page + 1
        Task {
            defer { model.isLoadingMore = false }
            do {
                let more = try await api.search(text, page: nextPage)
                guard !Task.isCancelled, text == model.query else { return }
                let combined = library.removingBlocked((model.videos + more).deduplicatedByID())
                model.canLoadMore = combined.count > model.videos.count
                model.videos = combined
                model.page = nextPage
            } catch {
                guard !error.isCancellation else { return }
                model.canLoadMore = false
            }
        }
    }
}
