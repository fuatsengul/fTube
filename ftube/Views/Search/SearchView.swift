import SwiftUI

struct SearchView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var profiles: ProfileStore
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var coordinator: PlaybackCoordinator

    // Plain `@State`, not `@StateObject`: this view must NOT observe the model. Re-rendering
    // here replaces the hosted results controller, which resets the keyboard's focus to the
    // first key — only the results view itself should react to model changes.
    @State private var model = SearchResultsModel()

    /// On a kids profile, results are restricted to the channels a parent approved.
    private var isChild: Bool { profiles.current?.isChild ?? false }

    var body: some View {
        TVSearchContainer(
            placeholder: "Search videos",
            onQueryChanged: scheduleSearch
        ) {
            // Hosted in its own view controller, so these updates never touch the keyboard.
            SearchResultsGrid(model: model)
                .environmentObject(settings)
                .environmentObject(profiles)
                .environmentObject(library)
                .environmentObject(coordinator)
        }
        .ignoresSafeArea()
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
        // the one that replaced it — that flipped `isSearching` back and forth mid-type.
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
            // Invidious can return the same video more than once across result sections, and
            // duplicate ids in a `ForEach` make SwiftUI rebuild rows unpredictably — which is
            // the grid flickering and jumping under the focus engine.
            model.videos = found.deduplicatedByID()
            model.page = 1
            // Kids' search is a fan-out across approved channels, which has no paging.
            model.canLoadMore = !isChild && !found.isEmpty
            model.loadMore = { loadMoreResults(text) }
        } catch {
            guard !Task.isCancelled, !error.isCancellation else { return }
            model.message = error.localizedDescription
        }
    }

    /// Pages in the next set of results when the grid is scrolled to the end.
    private func loadMoreResults(_ text: String) {
        guard model.canLoadMore, !model.isLoadingMore, let api = settings.api else { return }
        model.isLoadingMore = true
        let nextPage = model.page + 1
        Task {
            defer { model.isLoadingMore = false }
            do {
                let more = try await api.search(text, page: nextPage)
                guard !Task.isCancelled, text == model.query else { return }
                let combined = (model.videos + more).deduplicatedByID()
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

/// The results side of the search screen.
struct SearchResultsGrid: View {
    @ObservedObject var model: SearchResultsModel
    @EnvironmentObject private var profiles: ProfileStore
    @EnvironmentObject private var coordinator: PlaybackCoordinator

    private var isChild: Bool { profiles.current?.isChild ?? false }

    // Cards size themselves to the space available, between these bounds. tvOS collapses the
    // search bar and keyboard once you move into the results, and the grid takes the room:
    // wide enough for five columns and it uses five.
    private static let minCardWidth: CGFloat = 290
    private static let maxCardWidth: CGFloat = 380
    private static let spacing: CGFloat = 40
    private static let padding: CGFloat = 40
    private static let maxColumns = 5
    private static let minColumns = 3

    var body: some View {
        GeometryReader { geometry in
            let layout = Self.layout(for: geometry.size.width)

            ScrollView {
                LazyVGrid(columns: layout.columns, alignment: .leading, spacing: 34) {
                    ForEach(model.videos) { video in
                        VideoCard(video: video, width: layout.cardWidth) { coordinator.play(video) }
                            .onAppear {
                                // Page in more once the last card comes into view.
                                if video.id == model.videos.last?.id { model.loadMore?() }
                            }
                    }
                }
                .padding(Self.padding)
                // Keeps left/right moves inside the results instead of letting every step near
                // an edge escape upward and drag the search bar back onto the screen.
                .focusSection()
            }
            // The column count must not change while the search chrome animates: a relayout
            // mid-move is what makes walking the grid feel like it's fighting back.
            .animation(nil, value: layout.cardWidth)
            // An overlay rather than an `if/else` around the grid: swapping the scroll view out
            // for a message changes the view's identity, which drops focus and snaps the scroll
            // position back to the top. Keeping one stable container avoids that jump.
            .overlay {
                if model.videos.isEmpty {
                    emptyState.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    /// Picks a column count for the available width, then divides the leftover space evenly so
    /// the row fills it exactly.
    private static func layout(for width: CGFloat) -> (columns: [GridItem], cardWidth: CGFloat) {
        // Snapped to a coarse step first. The search chrome sliding in and out sweeps the width
        // through every intermediate value, and recomputing the grid on each of those frames is
        // what churns the layout while you're trying to move through it.
        let settled = (width / 160).rounded(.down) * 160
        let usable = max(settled - padding * 2, minCardWidth)
        // How many minimum-width cards fit, counting the gaps between them.
        let fitting = Int((usable + spacing) / (minCardWidth + spacing))
        let count = min(max(fitting, minColumns), maxColumns)

        let cardWidth = min((usable - spacing * CGFloat(count - 1)) / CGFloat(count), maxCardWidth)
        let columns = Array(
            repeating: GridItem(.fixed(cardWidth), spacing: spacing, alignment: .topLeading),
            count: count
        )
        return (columns, cardWidth)
    }

    @ViewBuilder
    private var emptyState: some View {
        if model.isSearching {
            VStack(spacing: 16) {
                ProgressView().scaleEffect(1.3)
                Text("Searching…").foregroundStyle(.secondary)
            }
        } else if let message = model.message {
            StatusView(systemImage: "wifi.exclamationmark", title: "Search failed", message: message)
        } else if isChild && profiles.approvedChannels.isEmpty {
            StatusView(
                systemImage: "figure.child",
                title: "No channels yet",
                message: "A grown-up needs to approve some channels first, in Options → Parental Controls."
            )
        } else if model.query.isEmpty {
            StatusView(
                systemImage: "magnifyingglass",
                title: "Search for videos",
                message: isChild
                    ? "Find videos from your \(profiles.approvedChannels.count) channels."
                    : "No ads, no tracking."
            )
        } else {
            StatusView(
                systemImage: "magnifyingglass",
                title: "No results",
                message: "Nothing matches “\(model.query)”."
            )
        }
    }
}
