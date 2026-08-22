import SwiftUI

/// A focusable poster-style video card, in the spirit of Swiftfin's item cards.
/// Tap plays the video; long-press opens a context menu (Save, go to channel, approve for kids).
struct VideoCard: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var profiles: ProfileStore
    @EnvironmentObject private var coordinator: PlaybackCoordinator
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
                            .font(.system(size: width * 0.042, weight: .semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.black.opacity(0.75), in: Capsule())
                            .foregroundStyle(.white)
                            .padding(8)
                    }

                    // How much of this video has been watched.
                    if let fraction = library.watchedFraction(for: video) {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Rectangle().fill(.white.opacity(0.3))
                                Rectangle().fill(Color.accentColor)
                                    .frame(width: geo.size.width * fraction)
                            }
                        }
                        .frame(width: width, height: 6)
                        .clipShape(Capsule())
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(video.title)
                        .font(.system(size: width * 0.062, weight: .semibold))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(video.author)
                        .font(.system(size: width * 0.05))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    let meta = [video.viewCountText, video.publishedDisplay].compactMap { $0 }
                    if !meta.isEmpty {
                        Text(meta.joined(separator: " · "))
                            .font(.system(size: width * 0.044))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(width: width, alignment: .leading)
            }
        }
        .buttonStyle(.card)
        .contextMenu {
            // Built from the shared provider so every surface offers the same actions.
            ForEach(VideoActionsProvider(library: library, profiles: profiles, coordinator: coordinator)
                .actions(for: video)) { action in
                Button(role: action.isDestructive ? .destructive : nil) {
                    action.perform()
                } label: {
                    Label(action.title, systemImage: action.systemImage)
                }
            }
        }
    }
}
