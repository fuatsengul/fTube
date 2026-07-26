import SwiftUI

struct HistoryView: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var coordinator: PlaybackCoordinator

    var body: some View {
        VStack(spacing: 0) {
            ScreenHeader("History") {
                if !library.history.isEmpty {
                    Button(role: .destructive) {
                        library.clearHistory()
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
    }
}
