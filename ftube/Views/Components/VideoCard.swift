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
            Button {
                library.toggleSaved(video)
            } label: {
                if library.isSaved(video) {
                    Label("Remove from Saved", systemImage: "bookmark.slash")
                } else {
                    Label("Save", systemImage: "bookmark")
                }
            }

            // Offered wherever a watched video turns up — History, but also "Continue Watching"
            // and "Because you watched…" on Home, which is usually where you notice the one
            // you'd rather forget.
            if library.history.contains(where: { $0.id == video.id }) {
                Button(role: .destructive) {
                    library.removeFromHistory(video)
                } label: {
                    Label("Remove from History", systemImage: "clock.badge.xmark")
                }
            }

            if !video.authorID.isEmpty {
                let channel = Channel(id: video.authorID, name: video.author,
                                      thumbnailURL: video.authorThumbnailURL)

                Button {
                    coordinator.openChannel(id: video.authorID, name: video.author)
                } label: {
                    Label("Go to \(video.author)", systemImage: "person.2")
                }

                if profiles.current?.isChild == false {
                    let following = library.isFollowing(channelID: video.authorID)
                    Button {
                        library.toggleFollow(channel)
                    } label: {
                        Label(following ? "Unfollow \(video.author)" : "Follow \(video.author)",
                              systemImage: following ? "person.badge.minus" : "person.badge.plus")
                    }
                }

                // Adults can add this video's channel to the kids allowlist on the spot.
                if profiles.current?.isChild == false {
                    let approved = profiles.approvedChannels.contains { $0.id == video.authorID }
                    Button {
                        if approved { profiles.removeApproved(channel) } else { profiles.approve(channel: channel) }
                    } label: {
                        Label(approved ? "Remove from Kids" : "Approve for Kids",
                              systemImage: approved ? "figure.child.circle" : "figure.child")
                    }
                }
            }
        }
    }
}
