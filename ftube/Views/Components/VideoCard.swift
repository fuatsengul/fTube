import SwiftUI

/// A focusable poster-style video card, in the spirit of Swiftfin's item cards.
/// Tap plays the video; long-press opens a context menu (Save / Remove).
struct VideoCard: View {
    @EnvironmentObject private var library: Library
    let video: Video
    var width: CGFloat = 400
    let action: () -> Void

    private var height: CGFloat { width * 9 / 16 }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                ZStack(alignment: .bottomTrailing) {
                    AsyncThumbnail(url: video.thumbnailURL)
                        .frame(width: width, height: height)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                    if !video.durationText.isEmpty {
                        Text(video.durationText)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.black.opacity(0.75), in: Capsule())
                            .foregroundStyle(.white)
                            .padding(8)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(video.title)
                        .font(.headline)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(video.author)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    let meta = [video.viewCountText, video.publishedDisplay].compactMap { $0 }
                    if !meta.isEmpty {
                        Text(meta.joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(width: width, alignment: .leading)
            }
        }
        .buttonStyle(.card)
        .contextMenu {
            Button {
                library.toggleSaved(video)
            } label: {
                if library.isSaved(video) {
                    Label("Remove from Saved", systemImage: "bookmark.slash")
                } else {
                    Label("Save", systemImage: "bookmark")
                }
            }
        }
    }
}
