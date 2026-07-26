import SwiftUI

/// Thumbnail image loader with a placeholder gradient fallback.
struct AsyncThumbnail: View {
    let url: URL?

    var body: some View {
        AsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.2))) { phase in
            switch phase {
            case let .success(image):
                image.resizable().aspectRatio(contentMode: .fill)
            case .failure:
                placeholder.overlay(
                    Image(systemName: "play.slash")
                        .font(.largeTitle)
                        .foregroundStyle(.white.opacity(0.4))
                )
            case .empty:
                placeholder.overlay(ProgressView())
            @unknown default:
                placeholder
            }
        }
        .background(placeholder)
    }

    private var placeholder: some View {
        LinearGradient(
            colors: [Color(white: 0.18), Color(white: 0.10)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}
