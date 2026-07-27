import SwiftUI

struct SearchView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var profiles: ProfileStore
    @EnvironmentObject private var coordinator: PlaybackCoordinator

    /// On a kids profile, results are restricted to the channels a parent approved.
    private var isChild: Bool { profiles.current?.isChild ?? false }

    /// Four cards across, inside the standard screen margins.
    private static let gridSpacing: CGFloat = 46
    private static let cardWidth: CGFloat = 400

    @State private var query = ""
    @State private var results: [Video] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var searchTask: Task<Void, Never>?
    @FocusState private var searchFieldFocused: Bool

    var body: some View {
        // Single stable ScrollView root so focus/tab selection never resets when results
        // change. The search bar is the first scrollable element, so it scrolls away as you
        // browse results and reappears when focus returns to the top.
        ScrollView {
            LazyVStack(spacing: 0) {
                searchBar
                resultsArea
            }
        }
        .scrollClipDisabled()
    }

    private var searchBar: some View {
        HStack(spacing: 20) {
            Image(systemName: "magnifyingglass")
                .font(.title2)
                .foregroundStyle(.secondary)
            TextField("Search videos", text: $query)
                .textFieldStyle(.plain)
                .font(.title3)
                .focused($searchFieldFocused)
                .onChange(of: query) { _, newValue in scheduleSearch(newValue) }
            if !query.isEmpty {
                Button {
                    query = ""
                    results = []
                    errorMessage = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, screenMargin)
        .padding(.top, 30)
        .padding(.bottom, 24)
    }

    @ViewBuilder
    private var resultsArea: some View {
        if isLoading {
            statusRow { StatusView(systemImage: "magnifyingglass", title: "Searching…", isLoading: true) }
        } else if let errorMessage {
            statusRow { StatusView(systemImage: "wifi.exclamationmark", title: "Search failed", message: errorMessage) }
        } else if results.isEmpty {
            statusRow {
                if isChild && profiles.approvedChannels.isEmpty {
                    // Nothing can ever match until a parent approves a channel — say so.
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
        } else {
            // Fixed four-across grid.
            let columns = Array(repeating: GridItem(.fixed(Self.cardWidth), spacing: Self.gridSpacing), count: 4)
            LazyVGrid(columns: columns, spacing: 50) {
                ForEach(results) { video in
                    VideoCard(video: video, width: Self.cardWidth) { coordinator.play(video) }
                }
            }
            .padding(.horizontal, screenMargin)
            .padding(.top, 20)
            .padding(.bottom, 50)
        }
    }

    // Fixed height so status views sit sensibly inside the scroll view.
    private func statusRow<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content().frame(height: 560)
    }

    private func scheduleSearch(_ text: String) {
        searchTask?.cancel()
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            results = []
            errorMessage = nil
            return
        }
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 500_000_000) // debounce
            if Task.isCancelled { return }
            await runSearch(trimmed)
        }
    }

    private func runSearch(_ text: String) async {
        guard let api = settings.api else {
            errorMessage = "Set an Invidious server in Options."
            return
        }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let found: [Video]
            if isChild {
                // Kids: only ever search inside the approved channels.
                found = try await api.search(text, withinChannels: profiles.approvedChannels.map(\.id))
            } else {
                found = try await api.search(text)
            }
            if !Task.isCancelled { results = found }
        } catch {
            if !Task.isCancelled { errorMessage = error.localizedDescription }
        }
    }
}
