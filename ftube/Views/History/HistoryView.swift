import SwiftUI

struct HistoryView: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var coordinator: PlaybackCoordinator

    @State private var filter: HistoryFilter = .all
    @State private var confirmClear = false

    var body: some View {
        CategoryLayout(title: "History",
                       systemImage: "clock.arrow.circlepath",
                       items: HistoryFilter.allCases,
                       selection: $filter) { period in
            list(for: period)
        }
        // One stray click on a remote shouldn't be able to wipe the lot.
        .confirmationDialog(
            "Clear watch history?",
            isPresented: $confirmClear,
            titleVisibility: .visible
        ) {
            Button("Clear \(library.history.count) Videos", role: .destructive) {
                // Torrents go from the server too, except ones kept as favourites.
                let saved = Set(library.saved.compactMap { $0.torrent?.infoHash })
                let hashes = Set(library.torrentHistory.compactMap { $0.torrent?.infoHash })
                for hash in hashes.subtracting(saved) { coordinator.dropTorrentOnServer?(hash) }
                library.clearHistory()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This also forgets where you left off in each one. Saved videos and followed channels aren't affected.")
        }
    }

    /// History within the selected window. Entries watched before timestamps were recorded
    /// have no date, so they only appear under "All History".
    private func videos(in period: HistoryFilter) -> [Video] {
        guard let cutoff = period.cutoff else { return library.history }
        return library.history.filter { video in
            guard let watched = library.watchedDates[video.id] else { return false }
            return watched >= cutoff
        }
    }

    @ViewBuilder
    private func list(for period: HistoryFilter) -> some View {
        let items = videos(in: period)
        VStack(spacing: 0) {
            // No heading — the selected menu entry already says which period this is.
            if !items.isEmpty {
                HStack {
                    Spacer()
                    Button(role: .destructive) {
                        confirmClear = true
                    } label: {
                        Label("Clear", systemImage: "trash")
                    }
                }
                .padding(.horizontal, 50)
                .padding(.top, 20)
            }

            if items.isEmpty {
                StatusView(
                    systemImage: period.systemImage,
                    title: library.history.isEmpty ? "No history yet" : "Nothing in this period",
                    message: library.history.isEmpty
                        ? "Videos you watch will appear here."
                        : "Try a longer period from the menu."
                )
            } else {
                VideoGrid(videos: items) { coordinator.play($0) }
            }
        }
    }
}
