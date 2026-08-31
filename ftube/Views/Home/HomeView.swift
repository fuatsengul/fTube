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
        case continueWatching
        case recentlyWatched
        case recommended
        case because(videoID: String)
        case channel(id: String)
    }
}

struct HomeView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var profiles: ProfileStore
    @EnvironmentObject private var coordinator: PlaybackCoordinator

    @State private var sections: [HomeSection] = []
    @State private var selectedID = ""
    /// Videos per category, filled in as categories are opened.
    @State private var loaded: [String: [Video]] = [:]
    @State private var loading: Set<String> = []

    var body: some View {
        Group {
            if sections.isEmpty {
                emptyPlaceholder
            } else {
                CategoryLayout(
                    title: "Home",
                    systemImage: "house.fill",
                    sections: menuSections,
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
            let approvedIDs = Set(profiles.approvedChannels.map(\.id))
            let safeHistory = library.history.filter { approvedIDs.contains($0.authorID) }
            if safeHistory.contains(where: { library.resumePosition(for: $0.id) != nil }) {
                built.append(HomeSection(id: "continue", title: "Keep Watching",
                                         systemImage: "play.circle.fill", group: .main,
                                         kind: .continueWatching))
            }
            if safeHistory.contains(where: { library.resumePosition(for: $0.id) == nil }) {
                built.append(HomeSection(id: "recent", title: "Watch Again",
                                         systemImage: "clock.arrow.circlepath", group: .main,
                                         kind: .recentlyWatched))
            }
            for channel in profiles.approvedChannels {
                built.append(HomeSection(id: "channel:\(channel.id)", title: channel.name,
                                         systemImage: "person.2.fill", group: .channels,
                                         kind: .channel(id: channel.id)))
            }
            sections = built
            ensureSelection()
            return
        }

        if !library.continueWatching.isEmpty {
            built.append(HomeSection(id: "continue", title: "Continue Watching",
                                     systemImage: "play.circle.fill", group: .main,
                                     kind: .continueWatching))
        }
        if !library.history.isEmpty {
            built.append(HomeSection(id: "recommended", title: "Recommended for You",
                                     systemImage: "sparkles", group: .main,
                                     kind: .recommended))
            built.append(HomeSection(id: "recent", title: "Recently Watched",
                                     systemImage: "clock.arrow.circlepath", group: .main,
                                     kind: .recentlyWatched))
        }
        // Titles come straight from history, so these rows list instantly.
        for watched in library.history.prefix(4) {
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

        sections = built
        ensureSelection()
    }

    private var menuSections: [CategorySection<HomeSection>] {
        var result: [CategorySection<HomeSection>] = []
        let main = sections.filter { $0.group == .main }
        if !main.isEmpty { result.append(CategorySection(items: main)) }
        let because = sections.filter { $0.group == .because }
        if !because.isEmpty { result.append(CategorySection("Because You Watched", items: because)) }
        let channels = sections.filter { $0.group == .channels }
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
        if let videos = loaded[section.id] {
            if videos.isEmpty {
                StatusView(systemImage: section.systemImage, title: "Nothing here")
            } else {
                VideoGrid(videos: videos) { coordinator.play($0) }
            }
        } else {
            StatusView(systemImage: section.systemImage, title: "Loading…", isLoading: true)
                .task(id: section.id) { await loadIfNeeded(section) }
        }
    }

    /// Fetches one category's videos, once.
    private func loadIfNeeded(_ section: HomeSection) async {
        guard loaded[section.id] == nil, !loading.contains(section.id) else { return }
        loading.insert(section.id)
        defer { loading.remove(section.id) }

        let videos: [Video]
        switch section.kind {
        case .continueWatching:
            videos = filtered(library.continueWatching)
        case .recentlyWatched:
            videos = filtered(library.history.filter { library.resumePosition(for: $0.id) == nil })
        case .recommended:
            videos = await recommendations()
        case let .because(videoID):
            videos = await related(to: videoID)
        case let .channel(id):
            guard let api = settings.api else { return }
            videos = filtered((try? await api.channelVideos(id: id)) ?? [])
        }
        guard !Task.isCancelled else { return }
        loaded[section.id] = videos
    }

    /// Pools recommendations across recent watches, ranked by how many of them suggest each
    /// video. The per-video lookups run concurrently — done one after another this was the
    /// bulk of Home's start-up delay.
    private func recommendations() async -> [Video] {
        let recent = Array(library.history.prefix(8))
        let watchedIDs = Set(library.history.map(\.id))

        let lists: [[Video]] = await withTaskGroup(of: (Int, [Video]).self) { group in
            for (index, video) in recent.enumerated() {
                group.addTask { (index, await self.related(to: video.id, ranked: false)) }
            }
            var results = Array(repeating: [Video](), count: recent.count)
            for await (index, videos) in group { results[index] = videos }
            return results
        }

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
        let ranked = score.values
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.order < $1.order }
            .map(\.video)
        return filtered(ranked)
    }

    /// Related videos for one watch — from what history already stores, else fetched.
    private func related(to videoID: String, ranked: Bool = true) async -> [Video] {
        if let stored = library.history.first(where: { $0.id == videoID })?.related, !stored.isEmpty {
            return ranked ? filtered(stored) : stored
        }
        guard let api = settings.api,
              let details = try? await api.videoDetails(id: videoID) else { return [] }
        return ranked ? filtered(details.video.related) : details.video.related
    }

    private func filtered(_ videos: [Video]) -> [Video] {
        library.removingBlocked(videos.deduplicatedByID())
    }

    // MARK: - Plumbing

    /// Rebuilds the menu (and drops cached content) when the profile or library changes.
    private var reloadKey: String {
        let profileID = profiles.current?.id.uuidString ?? "none"
        return "\(settings.serverURLString)|\(profileID)|\(profiles.approvedChannels.count)|\(library.followed.count)|\(library.blockedChannels.count)|\(library.blockedVideoIDs.count)|\(library.history.first?.id ?? "none")|\(library.history.count)"
    }

    private func ensureSelection() {
        loaded.removeAll()
        if !sections.contains(where: { $0.id == selectedID }) {
            selectedID = sections.first?.id ?? ""
        }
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
