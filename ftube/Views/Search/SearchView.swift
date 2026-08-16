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

    // A FIXED layout — deliberately not derived from the container width. tvOS collapses and
    // expands the search chrome as focus moves into and out of the results, which sweeps the
    // available width; recomputing the column count from that reflows cards between rows under
    // the focus engine, and that is what made the grid jump between the last and first row.
    // A constant grid means a card never changes row, so focus has somewhere stable to go.
    private static let cardWidth: CGFloat = 320
    private static let spacing: CGFloat = 40
    private static let padding: CGFloat = 40
    private static let columnCount = 3

    private static let columns = Array(
        repeating: GridItem(.fixed(cardWidth), spacing: spacing, alignment: .topLeading),
        count: columnCount
    )

    /// Videos grouped into fixed rows. Rows are built eagerly and keyed by their first video,
    /// so a card's view is never destroyed while it holds focus.
    private var rows: [(id: String, videos: [Video])] {
        stride(from: 0, to: model.videos.count, by: Self.columnCount).map { start in
            let slice = Array(model.videos[start ..< min(start + Self.columnCount, model.videos.count)])
            return (id: slice.first?.id ?? "row\(start)", videos: slice)
        }
    }

    var body: some View {
        ScrollView {
            // Deliberately a plain VStack of HStacks rather than a LazyVGrid. A lazy grid
            // creates and destroys cards as they scroll, and when the focused card is destroyed
            // tvOS moves focus elsewhere — the grid appearing to jump to another row.
            VStack(alignment: .leading, spacing: 34) {
                ForEach(rows, id: \.id) { row in
                    HStack(alignment: .top, spacing: Self.spacing) {
                        ForEach(row.videos) { video in
                            VideoCard(video: video, width: Self.cardWidth) { coordinator.play(video) }
                        }
                    }
                }

                // Paging is an explicit button. Appending as the last card scrolls into view
                // mutates the list mid-move, which also disturbs focus.
                if model.canLoadMore {
                    Button {
                        model.loadMore?()
                    } label: {
                        Label(model.isLoadingMore ? "Loading…" : "Show more results",
                              systemImage: "arrow.down.circle")
                            .padding(.horizontal, 30).padding(.vertical, 16)
                    }
                    .buttonStyle(.card)
                    .disabled(model.isLoadingMore)
                    .padding(.top, 12)
                }
            }
            .padding(Self.padding)
            // Keeps left/right moves inside the results instead of letting every step near
            // an edge escape upward and drag the search bar back onto the screen.
            .focusSection()
        }
        // An overlay rather than an `if/else` around the grid: swapping the scroll view out
        // for a message changes the view's identity, which drops focus and snaps the scroll
        // position back to the top. Keeping one stable container avoids that jump.
        .overlay {
            if model.videos.isEmpty {
                emptyState.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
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
