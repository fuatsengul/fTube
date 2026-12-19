import SwiftUI

/// What this profile chose to keep: videos saved for later, and ones it liked.
enum SavedCategory: String, CaseIterable, CategoryItem {
    case saved, liked

    var id: String { rawValue }
    var title: String { self == .saved ? "Saved" : "Liked" }
    var systemImage: String { self == .saved ? "bookmark.fill" : "hand.thumbsup.fill" }
}

struct SavedView: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var coordinator: PlaybackCoordinator
    @State private var category: SavedCategory = .saved

    var body: some View {
        CategoryLayout(title: "Saved",
                       systemImage: "bookmark.fill",
                       items: SavedCategory.allCases,
                       selection: $category) { category in
            list(for: category)
        }
    }

    @ViewBuilder
    private func list(for category: SavedCategory) -> some View {
        let videos = category == .saved ? library.saved : library.liked
        if videos.isEmpty {
            StatusView(
                systemImage: category == .saved ? "bookmark" : "hand.thumbsup",
                title: category == .saved ? "Nothing saved" : "Nothing liked yet",
                message: category == .saved
                    ? "Long-press a video and choose Save to keep it here."
                    : "Long-press a video and choose Like."
            )
        } else {
            VideoGrid(videos: videos) { coordinator.play($0) }
        }
    }
}
