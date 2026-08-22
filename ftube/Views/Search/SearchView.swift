import SwiftUI

struct SearchView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var profiles: ProfileStore
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var coordinator: PlaybackCoordinator

    // Safe to observe now: results live in a UIKit collection view, so an update pushes data
    // into it rather than rebuilding a hosted SwiftUI view (which used to reset focus).
    @StateObject private var model = SearchResultsModel()

    /// On a kids profile, results are restricted to the channels a parent approved.
    private var isChild: Bool { profiles.current?.isChild ?? false }

    var body: some View {
        TVSearchContainer(
            model: model,
            placeholder: "Search videos",
            onQueryChanged: scheduleSearch,
            onSelect: { coordinator.play($0) },
            watchedFractions: watchedFractions,
            emptyMessage: emptyMessage,
            menuProvider: { video in
                VideoActionsProvider(library: library, profiles: profiles, coordinator: coordinator)
                    .menu(for: video)
            }
        )
        .ignoresSafeArea()
    }

    /// Progress bars on the cards come from this profile's resume positions.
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
            return isChild
                ? "Find videos from your \(profiles.approvedChannels.count) channels."
                : "Search for videos — no ads, no tracking."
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
            model.message = nil
            model.isSearching = false
            return
        }
        model.searchTask = Task {
            // Let typing settle before hitting the server.
            try? await Task.sleep(nanoseconds: 600_000_000)
            if Task.isCancelled { return }
            await runSearch(trimmed)
        }
    }

    private func runSearch(_ text: String) async {
        guard let api = settings.api else {
            model.message = "Set an Invidious server in Options."
            return
        }
        // Tokenised so a search that's been superseded can't clear the spinner out from under
        // the one that replaced it.
        let token = model.beginSearch()
        defer { model.finishSearch(token) }
        do {
            let found: [Video]
            if isChild {
                // Kids: only ever search inside the approved channels.
                found = try await api.search(text, withinChannels: profiles.approvedChannels.map(\.id))
            } else {
                found = try await api.search(text)
            }
            guard !Task.isCancelled, token == model.searchGeneration else { return }
            // Invidious repeats videos across pages; duplicate ids upset both SwiftUI and the
            // collection view's focus handling.
            model.videos = library.removingBlocked(found.deduplicatedByID())
            model.page = 1
            // Kids' search fans out across approved channels, which has no paging.
            model.canLoadMore = !isChild && !found.isEmpty
            model.loadMore = { loadMoreResults(text) }
        } catch {
            guard !Task.isCancelled, !error.isCancellation else { return }
            model.message = error.localizedDescription
        }
    }

    /// Pages in the next set of results as the grid nears its end.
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
                // If nothing new came back we've reached the end of the results.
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
