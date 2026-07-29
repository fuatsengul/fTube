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
        model.isSearching = true
        model.message = nil
        defer { model.isSearching = false }
        do {
            let found: [Video]
            if isChild {
                // Kids: only ever search inside the approved channels.
                found = try await api.search(text, withinChannels: profiles.approvedChannels.map(\.id))
            } else {
                found = try await api.search(text)
            }
            guard !Task.isCancelled else { return }
            model.videos = found
        } catch {
            guard !Task.isCancelled, !error.isCancellation else { return }
            model.message = error.localizedDescription
        }
    }
}

/// The results side of the search screen.
struct SearchResultsGrid: View {
    @ObservedObject var model: SearchResultsModel
    @EnvironmentObject private var profiles: ProfileStore
    @EnvironmentObject private var coordinator: PlaybackCoordinator

    private var isChild: Bool { profiles.current?.isChild ?? false }
    private static let cardWidth: CGFloat = 340

    var body: some View {
        ScrollView {
            if !model.videos.isEmpty {
                let columns = Array(
                    repeating: GridItem(.flexible(maximum: Self.cardWidth), spacing: 40),
                    count: 3
                )
                LazyVGrid(columns: columns, alignment: .leading, spacing: 34) {
                    ForEach(model.videos) { video in
                        VideoCard(video: video, width: Self.cardWidth) { coordinator.play(video) }
                    }
                }
                .padding(40)
                .opacity(model.isSearching ? 0.55 : 1)
            } else {
                emptyState
                    .frame(maxWidth: .infinity, minHeight: 500)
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
