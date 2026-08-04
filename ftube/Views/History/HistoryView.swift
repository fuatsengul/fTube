import SwiftUI

struct HistoryView: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var coordinator: PlaybackCoordinator

    @State private var confirmClear = false

    var body: some View {
        VStack(spacing: 0) {
            ScreenHeader("History") {
                if !library.history.isEmpty {
                    Button(role: .destructive) {
                        confirmClear = true
                    } label: {
                        Label("Clear", systemImage: "trash")
                    }
                }
            }
            if library.history.isEmpty {
                StatusView(
                    systemImage: "clock.arrow.circlepath",
                    title: "No history yet",
                    message: "Videos you watch will appear here."
                )
            } else {
                VideoGrid(videos: library.history) { coordinator.play($0) }
            }
        }
        // One stray click on a remote shouldn't be able to wipe the lot.
        .confirmationDialog(
            "Clear watch history?",
            isPresented: $confirmClear,
            titleVisibility: .visible
        ) {
            Button("Clear \(library.history.count) Videos", role: .destructive) {
                library.clearHistory()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This also forgets where you left off in each one. Saved videos and followed channels aren't affected.")
        }
    }
}
