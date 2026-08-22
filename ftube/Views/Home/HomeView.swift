import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var profiles: ProfileStore
    @EnvironmentObject private var coordinator: PlaybackCoordinator

    @State private var sections: [HomeSection] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    struct HomeSection: Identifiable {
        let id = UUID()
        let title: String
        let videos: [Video]

        /// Rows always de-duplicate: duplicate ids in a `ForEach` make tvOS's focus engine
        /// jump around the row.
        init(title: String, videos: [Video]) {
            self.title = title
            self.videos = videos.deduplicatedByID()
        }

        /// Same, with blocked videos and channels removed.
        init(title: String, videos: [Video], library: Library) {
            self.title = title
            self.videos = library.removingBlocked(videos.deduplicatedByID())
        }
    }

    var body: some View {
        Group {
            if isLoading && sections.isEmpty {
                StatusView(systemImage: "house", title: "Loading Home…", isLoading: true)
            } else if let errorMessage, sections.isEmpty {
                StatusView(systemImage: "wifi.exclamationmark", title: "Couldn’t load Home", message: errorMessage)
            } else if sections.isEmpty {
                emptyPlaceholder
            } else {
                content
            }
        }
        // Reload when the server changes or when history changes (new watches → new recs).
        .task(id: reloadKey) { await load() }
    }

    private var reloadKey: String {
        let profileID = profiles.current?.id.uuidString ?? "none"
        let approved = profiles.approvedChannels.count
        return "\(settings.serverURLString)|\(profileID)|\(approved)|\(library.followed.count)|\(library.resumePositions.count)|\(library.blockedChannels.count)|\(library.blockedVideoIDs.count)|\(library.history.first?.id ?? "none")|\(library.history.count)"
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

    private var content: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 44) {
                ForEach(sections) { section in
                    VideoShelf(title: section.title, videos: section.videos) {
                        coordinator.play($0)
                    }
                }
            }
            .padding(.top, 40)
            .padding(.bottom, 20)
        }
    }

    private func load() async {
        guard let api = settings.api else {
            errorMessage = "Set an Invidious server in Options."
            return
        }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        // Kids profiles browse only the channels a parent approved.
        if profiles.current?.isChild == true {
            sections = await loadChildHome(api: api)
            return
        }

        var built: [HomeSection] = []
        let watchedIDs = Set(library.history.map(\.id))

        // Enrich recent watches that are missing their recommendations (older entries).
        var relatedByVideo: [(watched: Video, related: [Video])] = []
        for watched in library.history.prefix(12) {
            var related = watched.related
            if related.isEmpty {
                related = (try? await api.videoDetails(id: watched.id).video.related) ?? []
            }
            relatedByVideo.append((watched, related))
        }

        // 1) Part-watched videos come first — pick up where you left off.
        let unfinished = library.continueWatching
        if !unfinished.isEmpty {
            built.append(HomeSection(title: "Continue Watching", videos: Array(unfinished.prefix(12)), library: library))
        }

        // 2) Everything else you've watched recently.
        let recent = library.history.filter { library.resumePosition(for: $0.id) == nil }
        if !recent.isEmpty {
            built.append(HomeSection(title: "Recently Watched", videos: Array(recent.prefix(12)), library: library))
        }

        // 2) "Recommended for you" — pool recommendations across everything you've watched and
        //    rank by how many of your watches recommend each one (co-occurrence), then recency.
        var score: [String: (video: Video, count: Int, order: Int)] = [:]
        for (idx, entry) in relatedByVideo.enumerated() {
            for rel in entry.related where !watchedIDs.contains(rel.id) {
                if let existing = score[rel.id] {
                    score[rel.id] = (existing.video, existing.count + 1, existing.order)
                } else {
                    score[rel.id] = (rel, 1, idx)
                }
            }
        }
        let recommended = score.values
            .sorted { a, b in a.count != b.count ? a.count > b.count : a.order < b.order }
            .map(\.video)
        if recommended.count >= 4 {
            built.append(HomeSection(title: "Recommended for You", videos: Array(recommended.prefix(20)), library: library))
        }

        // 3) "Because you watched …" — a couple of focused rows for variety.
        var usedRecommendationIDs = Set<String>()
        for entry in relatedByVideo.prefix(3) {
            let fresh = entry.related.filter { !watchedIDs.contains($0.id) && usedRecommendationIDs.insert($0.id).inserted }
            if fresh.count >= 4 {
                built.append(HomeSection(title: "Because you watched \(shortTitle(entry.watched.title))", videos: Array(fresh.prefix(16)), library: library))
            }
        }

        // 4) Latest from channels you follow (falling back to what you've watched).
        let sourceChannels = library.followed.isEmpty ? library.watchedChannels : library.followed
        for channel in sourceChannels.prefix(4) {
            if let videos = try? await api.channelVideos(id: channel.id), !videos.isEmpty {
                built.append(HomeSection(title: "From \(channel.name)", videos: Array(videos.prefix(16)), library: library))
            }
        }

        sections = built
    }

    /// Kids Home: their own recent watches plus the latest from each approved channel.
    private func loadChildHome(api: InvidiousAPI) async -> [HomeSection] {
        var built: [HomeSection] = []
        let approved = profiles.approvedChannels
        let approvedIDs = Set(approved.map(\.id))

        // Only replay history that still comes from an approved channel.
        let safeHistory = library.history.filter { approvedIDs.contains($0.authorID) }
        let unfinished = safeHistory.filter { library.resumePosition(for: $0.id) != nil }
        if !unfinished.isEmpty {
            built.append(HomeSection(title: "Keep Watching", videos: Array(unfinished.prefix(12))))
        }
        let finished = safeHistory.filter { library.resumePosition(for: $0.id) == nil }
        if !finished.isEmpty {
            built.append(HomeSection(title: "Watch Again", videos: Array(finished.prefix(12))))
        }
        for channel in approved {
            if let videos = try? await api.channelVideos(id: channel.id), !videos.isEmpty {
                built.append(HomeSection(title: channel.name, videos: Array(videos.prefix(16))))
            }
        }
        return built
    }

    private func shortTitle(_ title: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        if trimmed.count <= 40 { return trimmed }
        return String(trimmed.prefix(40)) + "…"
    }
}
