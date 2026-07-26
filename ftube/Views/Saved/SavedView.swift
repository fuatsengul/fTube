import SwiftUI

struct SavedView: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var coordinator: PlaybackCoordinator

    var body: some View {
        VStack(spacing: 0) {
            ScreenHeader("Saved")
            if library.saved.isEmpty {
                StatusView(
                    systemImage: "bookmark",
                    title: "Nothing saved",
                    message: "Long-press a video and choose Save to keep it here."
                )
            } else {
                VideoGrid(videos: library.saved) { coordinator.play($0) }
            }
        }
    }
}
