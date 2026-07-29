import SwiftUI

struct SearchView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var profiles: ProfileStore
    @EnvironmentObject private var coordinator: PlaybackCoordinator

    /// On a kids profile, results are restricted to the channels a parent approved.
    private var isChild: Bool { profiles.current?.isChild ?? false }

    private static let gridSpacing: CGFloat = 40
    private static let cardWidth: CGFloat = 340

    @State private var query = ""
    @State private var results: [Video] = []
    @State private var isSearching = false
    @State private var errorMessage: String?
    @State private var searchTask: Task<Void, Never>?
    /// The query the current `results` belong to.
    @State private var resultsQuery = ""

    // A plain TextField is used rather than `.searchable`: on tvOS the system presents text
    // entry as its own full-screen keyboard (grid or linear, per the viewer's setting), so
    // nothing of ours is on screen while typing. `.searchable` keeps its keyboard inline
    // alongside our content, and the constant relayout there was corrupting typed input.
    var body: some View {
        VStack(spacing: 0) {
            searchBar
            Divider().opacity(0.3)
            ScrollView {
                resultsArea
                    .padding(.horizontal, screenMargin)
                    .padding(.top, 30)
                    .padding(.bottom, 50)
            }
        }
    }

    private var searchBar: some View {
        HStack(spacing: 20) {
            Image(systemName: "magnifyingglass")
                .font(.title2)
                .foregroundStyle(.secondary)

            TextField("Search videos", text: $query)
                .textFieldStyle(.plain)
                .font(.title3)
                .autocorrectionDisabled()
                // Runs when the keyboard screen is dismissed — never while typing.
                .onSubmit { search() }

            if !resultsQuery.isEmpty || !query.isEmpty {
                Button {
                    query = ""
                    results = []
                    resultsQuery = ""
                    errorMessage = nil
                } label: {
                    Label("Clear", systemImage: "xmark.circle.fill")
                }
                .buttonStyle(.card)
            }

            Button { search() } label: {
                Label("Search", systemImage: "magnifyingglass")
            }
            .buttonStyle(.card)
            .disabled(query.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .padding(.horizontal, screenMargin)
        .padding(.top, 30)
        .padding(.bottom, 22)
    }

    @ViewBuilder
    private var resultsArea: some View {
        if !results.isEmpty {
            let columns = Array(repeating: GridItem(.flexible(maximum: Self.cardWidth), spacing: Self.gridSpacing), count: 3)
            LazyVGrid(columns: columns, alignment: .leading, spacing: 34) {
                ForEach(results) { video in
                    VideoCard(video: video, width: Self.cardWidth) { coordinator.play(video) }
                }
            }
            .opacity(isSearching ? 0.55 : 1)
        } else {
            emptyState.frame(maxWidth: .infinity, minHeight: 420)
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
                title: resultsQuery.isEmpty ? "Search for videos" : "No results",
                message: resultsQuery.isEmpty
                    ? (isChild
                        ? "Type a word, then press Search to look through your \(profiles.approvedChannels.count) channels."
                        : "Type a word, then press Search.")
                    : "Nothing matches “\(resultsQuery)”."
            )
        }
    }

    // MARK: - Searching

    private func search() {
        let text = query.trimmingCharacters(in: .whitespaces)
        searchTask?.cancel()
        guard !text.isEmpty else {
            results = []
            resultsQuery = ""
            errorMessage = nil
            return
        }
        searchTask = Task { await runSearch(text) }
    }

    private func runSearch(_ text: String) async {
        guard let api = settings.api else {
            errorMessage = "Set an Invidious server in Options."
            return
        }
        isSearching = true
        errorMessage = nil
        defer { isSearching = false }
        do {
            let found: [Video]
            if isChild {
                // Kids: only ever search inside the approved channels.
                found = try await api.search(text, withinChannels: profiles.approvedChannels.map(\.id))
            } else {
                found = try await api.search(text)
            }
            guard !Task.isCancelled else { return }
            results = found
            resultsQuery = text
        } catch {
            guard !Task.isCancelled, !error.isCancellation else { return }
            errorMessage = error.localizedDescription
        }
    }
}
