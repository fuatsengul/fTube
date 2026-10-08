import SwiftUI

/// One Home category, listed in the view's left-hand menu.
///
/// A category is only a *description* of what to show — its videos are fetched when it's
/// selected, so opening Home doesn't wait on every channel and recommendation first.
struct HomeSection: CategoryItem {
    /// Stable across reloads so the chosen category survives a refresh.
    let id: String
    let title: String
    let systemImage: String
    let group: Group
    let kind: Kind

    enum Group { case main, because, channels }

    enum Kind: Hashable {
        /// Everything watched, most recent first. Half-watched videos carry their progress bar
        /// and resume where they were left, so they need no separate category of their own.
        case recentlyWatched
        case recommended
        case because(videoID: String)
        case channel(id: String)
    }
}

/// Ids currently being fetched. A plain reference type rather than `@State` of a `Set`, because
/// marking a load as started or finished is bookkeeping — it shouldn't re-render Home (and with
/// it the whole grid) twice for every category opened.
private final class LoadingIDs {
    var ids: Set<String> = []
}

struct HomeView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var profiles: ProfileStore
    @EnvironmentObject private var coordinator: PlaybackCoordinator

    @State private var sections: [HomeSection] = []
    /// Built alongside `sections` rather than computed in `body`: rebuilding the menu groups on
    /// every body pass gave them fresh identities, so the whole menu — focus bindings included —
    /// was torn down and recreated each time focus moved.
    @State private var menu: [CategorySection<HomeSection>] = []
    @State private var selectedID = ""
    /// Videos per category, filled in as categories are opened and kept across menu rebuilds.
    @State private var loaded: [String: [Video]] = [:]
    /// Categories whose content is still shown but is now out of date, to be refreshed quietly
    /// underneath rather than replaced with a spinner.
    @State private var stale: Set<String> = []
    /// The card last focused in each category, so returning lands where you left off. A
    /// reference type, so recording focus moves never re-renders Home.
    @State private var gridFocus = GridFocusMemory()
    @State private var loading = LoadingIDs()
    /// What history looked like when the menu was last built, to spot a new watch.
    @State private var lastHistorySignature = ""

    var body: some View {
        Group {
            if sections.isEmpty {
                emptyPlaceholder
            } else {
                CategoryLayout(
                    title: "Home",
                    systemImage: "house.fill",
                    sections: menu,
                    selection: selectionBinding
                ) { section in
                    content(for: section)
                }
            }
        }
        // The menu is built from what's already on the device, so it appears immediately.
        .task(id: reloadKey) { buildMenu() }
    }

    // MARK: - Menu (instant, no network)

    private func buildMenu() {
        var built: [HomeSection] = []
        let isChild = profiles.current?.isChild ?? false

        if isChild {
            if !kidsHistory.isEmpty {
                built.append(HomeSection(id: "recent", title: "Watch Again",
                                         systemImage: "clock.arrow.circlepath", group: .main,
                                         kind: .recentlyWatched))
            }
            for channel in profiles.approvedChannels {
                built.append(HomeSection(id: "channel:\(channel.id)", title: channel.name,
                                         systemImage: "person.2.fill", group: .channels,
                                         kind: .channel(id: channel.id)))
            }
            apply(built)
            return
        }

        if !library.history.isEmpty {
            built.append(HomeSection(id: "recent", title: "Recently Watched",
                                     systemImage: "clock.arrow.circlepath", group: .main,
                                     kind: .recentlyWatched))
        }
        if !library.youtubeHistory.isEmpty {
            built.append(HomeSection(id: "recommended", title: "Recommended for You",
                                     systemImage: "sparkles", group: .main,
                                     kind: .recommended))
        }
        // Titles come straight from history, so these rows list instantly.
        for watched in library.youtubeHistory.prefix(4) {
            built.append(HomeSection(id: "because:\(watched.id)", title: shortTitle(watched.title),
                                     systemImage: "wand.and.stars", group: .because,
                                     kind: .because(videoID: watched.id)))
        }
        let channels = library.followed.isEmpty ? library.watchedChannels : library.followed
        for channel in channels.prefix(12) {
            built.append(HomeSection(id: "channel:\(channel.id)", title: channel.name,
                                     systemImage: "person.2.fill", group: .channels,
                                     kind: .channel(id: channel.id)))
        }

        apply(built)
    }

    /// Installs a freshly built menu **without** throwing away what's already loaded.
    ///
    /// Home rebuilds whenever the library changes, which includes every time a video finishes —
    /// so discarding the cache here meant coming back from playback re-fetched every category
    /// and dropped you at the top of the first one.
    private func apply(_ built: [HomeSection]) {
        sections = built
        menu = groups(of: built)

        let historySignature = "\(library.history.first?.id ?? "none")|\(library.history.count)"
        let historyChanged = historySignature != lastHistorySignature
        lastHistorySignature = historySignature

        var kept: [String: [Video]] = [:]
        for section in built {
            // Lists the library can produce are recomputed in place: they stay correct — an
            // erased video drops out of them at once — without the grid blanking to a spinner.
            if let local = localVideos(for: section.kind) {
                kept[section.id] = local
                stale.remove(section.id)
            } else if let existing = loaded[section.id] {
                kept[section.id] = existing
                // Fetched recommendations depend on history; refreshing them underneath beats
                // showing a spinner.
                if historyChanged, section.kind == .recommended { stale.insert(section.id) }
            }
        }
        loaded = kept
        // Forget positions in categories that no longer exist.
        gridFocus.keep(only: Set(built.map(\.id)))

        if !built.contains(where: { $0.id == selectedID }) {
            selectedID = built.first?.id ?? ""
        }
    }

    private func groups(of items: [HomeSection]) -> [CategorySection<HomeSection>] {
        var result: [CategorySection<HomeSection>] = []
        let main = items.filter { $0.group == .main }
        if !main.isEmpty { result.append(CategorySection(id: "main", items: main)) }
        let because = items.filter { $0.group == .because }
        if !because.isEmpty { result.append(CategorySection("Because You Watched", items: because)) }
        let channels = items.filter { $0.group == .channels }
        if !channels.isEmpty { result.append(CategorySection("Channels", items: channels)) }
        return result
    }

    private var selectionBinding: Binding<HomeSection> {
        Binding(
            get: { sections.first { $0.id == selectedID } ?? sections[0] },
            set: { selectedID = $0.id }
        )
    }

    // MARK: - Content (loaded per category)

    @ViewBuilder
    private func content(for section: HomeSection) -> some View {
        Group {
            if let videos = loaded[section.id] {
                if videos.isEmpty {
                    StatusView(systemImage: section.systemImage, title: "Nothing here")
                } else {
                    VideoGrid(videos: videos, focusMemory: gridFocus, focusKey: section.id) {
                        coordinator.play($0)
                    }
                }
            } else {
                StatusView(systemImage: section.systemImage, title: "Loading…", isLoading: true)
            }
        }
        // A category gets its own grid, so switching never reuses another category's scroll
        // offset — and so returning to one can restore where you were.
        .id(section.id)
        .task(id: section.id) {
            await loadIfNeeded(section)
            await prefetchNeighbours(of: section)
        }
    }

    /// Videos a category can produce from the local library alone.
    private func localVideos(for kind: HomeSection.Kind) -> [Video]? {
        switch kind {
        case .recentlyWatched:
            let isChild = profiles.current?.isChild ?? false
            return filtered(isChild ? kidsHistory : library.history)
        case let .because(videoID):
            return storedRelated(to: videoID).map(filtered)
        case .recommended:
            return localRecommendations()
        case .channel:
            return nil
        }
    }

    /// Fetches one category's videos, once — or again if it's gone stale. Existing content
    /// stays on screen throughout, so a refresh never costs you your place.
    private func loadIfNeeded(_ section: HomeSection, prefetching: Bool = false) async {
        let id = section.id
        let needsRefresh = stale.contains(id)
        guard loaded[id] == nil || needsRefresh, !loading.ids.contains(id) else { return }
        loading.ids.insert(id)
        defer { loading.ids.remove(id) }

        let videos: [Video]
        switch section.kind {
        case .recentlyWatched:
            videos = localVideos(for: section.kind) ?? []
        case .recommended:
            videos = await recommendations()
        case let .because(videoID):
            videos = await related(to: videoID)
        case let .channel(channelID):
            guard let api = settings.api else { return }
            videos = filtered((try? await api.channelVideos(id: channelID)) ?? [])
        }
        guard !Task.isCancelled else { return }
        loaded[id] = videos
        stale.remove(id)
        // Warm the images so the grid paints complete rather than filling in tile by tile.
        ThumbnailStore.shared.prefetch(videos.prefix(prefetching ? 8 : 16).compactMap(\.thumbnailURL))
    }

    /// Loads the categories either side of this one in the background, so stepping up or down
    /// the menu shows a finished grid instead of a spinner.
    private func prefetchNeighbours(of section: HomeSection) async {
        guard let index = sections.firstIndex(where: { $0.id == section.id }) else { return }
        let neighbours = [index - 1, index + 1]
            .filter { sections.indices.contains($0) }
            .map { sections[$0] }
        for neighbour in neighbours where loaded[neighbour.id] == nil {
            await loadIfNeeded(neighbour, prefetching: true)
        }
    }

    /// Pools recommendations across recent watches, ranked by how many of them suggest each
    /// video. The per-video lookups run concurrently — done one after another this was the
    /// bulk of Home's start-up delay.
    private func recommendations() async -> [Video] {
        let recent = Array(library.youtubeHistory.prefix(8))
        let lists: [[Video]] = await withTaskGroup(of: (Int, [Video]).self) { group in
            for (index, video) in recent.enumerated() {
                group.addTask { (index, await self.related(to: video.id, ranked: false)) }
            }
            var results = Array(repeating: [Video](), count: recent.count)
            for await (index, videos) in group { results[index] = videos }
            return results
        }
        return rank(lists)
    }

    /// Recommendations from the suggestions stored with recent watches — nil if any of them
    /// has none stored and would need fetching.
    private func localRecommendations() -> [Video]? {
        var lists: [[Video]] = []
        for video in library.youtubeHistory.prefix(8) {
            guard let stored = storedRelated(to: video.id) else { return nil }
            lists.append(stored)
        }
        return rank(lists)
    }

    /// Ranks suggestions by how many recent watches put them forward, leaving out anything
    /// already watched.
    private func rank(_ lists: [[Video]]) -> [Video] {
        let watchedIDs = Set(library.history.map(\.id))
        var score: [String: (video: Video, count: Int, order: Int)] = [:]
        for (index, list) in lists.enumerated() {
            for video in list where !watchedIDs.contains(video.id) {
                if let existing = score[video.id] {
                    score[video.id] = (existing.video, existing.count + 1, existing.order)
                } else {
                    score[video.id] = (video, 1, index)
                }
            }
        }
        let ordered = score.values
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.order < $1.order }
            .map(\.video)
        return filtered(ordered)
    }

    /// Related videos for one watch — from what history already stores, else fetched.
    private func related(to videoID: String, ranked: Bool = true) async -> [Video] {
        // Defence in depth: a torrent id must never reach the Invidious API, which would tell
        // the YouTube side what's being watched here.
        guard !videoID.hasPrefix("torrent:") else { return [] }
        if let stored = storedRelated(to: videoID) {
            return ranked ? filtered(stored) : stored
        }
        guard let api = settings.api,
              let details = try? await api.videoDetails(id: videoID) else { return [] }
        return ranked ? filtered(details.video.related) : details.video.related
    }

    /// A kids profile's history, limited to channels still approved — one a parent has since
    /// removed shouldn't keep offering its videos.
    private var kidsHistory: [Video] {
        let approvedIDs = Set(profiles.approvedChannels.map(\.id))
        return library.history.filter { approvedIDs.contains($0.authorID) }
    }

    /// The suggestions saved with a watch, if it has any.
    private func storedRelated(to videoID: String) -> [Video]? {
        guard !videoID.hasPrefix("torrent:"),
              let stored = library.history.first(where: { $0.id == videoID })?.related,
              !stored.isEmpty else { return nil }
        return stored
    }

    private func filtered(_ videos: [Video]) -> [Video] {
        library.removingBlocked(videos.deduplicatedByID())
    }

    // MARK: - Plumbing

    /// Rebuilds the menu when the profile or library changes. Loaded content survives the
    /// rebuild — see `apply(_:)`.
    private var reloadKey: String {
        let profileID = profiles.current?.id.uuidString ?? "none"
        return "\(settings.serverURLString)|\(profileID)|\(profiles.approvedChannels.count)|\(library.followed.count)|\(library.blockedChannels.count)|\(library.blockedVideoIDs.count)|\(library.history.first?.id ?? "none")|\(library.history.count)"
    }

    @ViewBuilder
    private var emptyPlaceholder: some View {
        if profiles.current?.isChild == true {
            StatusView(
                systemImage: "figure.child",
                title: "Nothing here yet",
                message: "A grown-up can add channels in Options → Parental Controls, and they'll show up here."
            )
        } else {
            VStack(spacing: 30) {
                FTubeLogo(height: 70)
                Text("Search for a video and play it. Your Home fills up with recommendations based on what you watch.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 820)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func shortTitle(_ title: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        if trimmed.count <= 34 { return trimmed }
        return String(trimmed.prefix(34)) + "…"
    }
}
