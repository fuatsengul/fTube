import SwiftUI

struct SearchView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var profiles: ProfileStore
    @EnvironmentObject private var coordinator: PlaybackCoordinator

    /// On a kids profile, results are restricted to the channels a parent approved.
    private var isChild: Bool { profiles.current?.isChild ?? false }

    /// Three cards across the area tvOS leaves beside the search keyboard.
    private static let gridSpacing: CGFloat = 40
    private static let cardWidth: CGFloat = 320

    @State private var query = ""
    @State private var results: [Video] = []
    @State private var isSearching = false
    @State private var errorMessage: String?
    @State private var searchTask: Task<Void, Never>?
    /// The query the current `results` belong to, so stale responses can't overwrite newer ones.
    @State private var resultsQuery = ""

    var body: some View {
        // tvOS's native search: the system keyboard (grid or linear, per the viewer's setting)
        // with results beside it — the same shape as Apple's own Search app.
        NavigationStack {
            // Plain, clipped ScrollView: tvOS insets searchable content beside the keyboard
            // itself. Disabling scroll clipping here made results spill over the keyboard and
            // off the right edge, and kept the layout churning while typing.
            ScrollView {
                resultsArea
                    .padding(.horizontal, 40)
            }
            .searchable(text: $query, placement: .automatic, prompt: "Search videos")
            .onChange(of: query) { _, newValue in scheduleSearch(newValue) }
        }
    }

    @ViewBuilder
    private var resultsArea: some View {
        // Results stay on screen while a new search runs — swapping them for a spinner on every
        // keystroke made the whole layout thrash (and the field drop characters).
        if !results.isEmpty {
            // Flexible columns so the grid fits whatever width tvOS leaves beside the keyboard.
            let columns = Array(repeating: GridItem(.flexible(maximum: Self.cardWidth), spacing: Self.gridSpacing), count: 3)
            LazyVGrid(columns: columns, alignment: .leading, spacing: 34) {
                ForEach(results) { video in
                    VideoCard(video: video, width: Self.cardWidth) { coordinator.play(video) }
                }
            }
            .padding(.top, 24)
            .padding(.bottom, 50)
            .opacity(isSearching ? 0.55 : 1)
            .animation(.easeOut(duration: 0.15), value: isSearching)
        } else {
            emptyState
                .frame(maxWidth: .infinity, minHeight: 420)
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if isSearching {
            VStack(spacing: 16) {
                ProgressView().scaleEffect(1.3)
                Text("Searching…").foregroundStyle(.secondary)
            }
        } else if let errorMessage {
            StatusView(systemImage: "wifi.exclamationmark", title: "Search failed", message: errorMessage)
        } else if isChild && profiles.approvedChannels.isEmpty {
            StatusView(
                systemImage: "figure.child",
                title: "No channels yet",
                message: "A grown-up needs to approve some channels first, in Options → Parental Controls."
            )
        } else {
            StatusView(
                systemImage: "magnifyingglass",
                title: query.isEmpty ? "Search for videos" : "No results",
                message: query.isEmpty
                    ? (isChild
                        ? "Find videos from your \(profiles.approvedChannels.count) channels."
                        : "Type to find videos — no ads, no tracking.")
                    : (isChild ? "Try another word — search only looks in your channels." : nil)
            )
        }
    }

    // MARK: - Searching

    private func scheduleSearch(_ text: String) {
        searchTask?.cancel()
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            results = []
            resultsQuery = ""
            errorMessage = nil
            isSearching = false
            return
        }
        searchTask = Task {
            // Only search once typing pauses. Firing mid-burst relaid the whole screen out,
            // which on tvOS destabilises the focused search field.
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if Task.isCancelled { return }
            await runSearch(trimmed)
        }
    }

    private func runSearch(_ text: String) async {
        guard let api = settings.api else {
            errorMessage = "Set an Invidious server in Options."
            return
        }
        isSearching = true
        errorMessage = nil
        defer { if !Task.isCancelled { isSearching = false } }
        do {
            let found: [Video]
            if isChild {
                // Kids: only ever search inside the approved channels.
                found = try await api.search(text, withinChannels: profiles.approvedChannels.map(\.id))
            } else {
                found = try await api.search(text)
            }
            // Drop responses that arrived after the query moved on.
            guard !Task.isCancelled, text == query.trimmingCharacters(in: .whitespaces) else { return }
            results = found
            resultsQuery = text
        } catch {
            guard !Task.isCancelled, !error.isCancellation else { return }
            errorMessage = error.localizedDescription
        }
    }
}
