import SwiftUI

/// Browsable grid of channels. On a kids profile this is the approved list — the main way to
/// explore without typing. Selecting one opens all of its videos.
struct ChannelsView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var profiles: ProfileStore
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var coordinator: PlaybackCoordinator

    private var isChild: Bool { profiles.current?.isChild ?? false }

    /// Only followed channels — kids see the parent-approved list instead.
    private var channels: [Channel] {
        isChild ? profiles.approvedChannels : library.followed
    }

    private let columns = [GridItem(.adaptive(minimum: 300, maximum: 360), spacing: 50)]

    var body: some View {
        VStack(spacing: 0) {
            ScreenHeader("Channels")
            if channels.isEmpty {
                StatusView(
                    systemImage: "person.2",
                    title: "No channels yet",
                    message: isChild
                        ? "A grown-up can add channels in Options → Parental Controls."
                        : "Follow a channel from any video (long-press → Follow) and it'll appear here."
                )
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 50) {
                        ForEach(channels) { channel in
                            ChannelTile(channel: channel, showsFollowState: !isChild) {
                                coordinator.openChannel(id: channel.id, name: channel.name)
                            }
                        }
                    }
                    .padding(.horizontal, screenMargin)
                    .padding(.vertical, 40)
                }
            }
        }
    }
}

/// A round channel tile with the channel's initial or artwork.
/// Long-press to follow or unfollow.
struct ChannelTile: View {
    @EnvironmentObject private var library: Library
    let channel: Channel
    var showsFollowState: Bool = true
    let action: () -> Void

    @FocusState private var focused: Bool

    private var isFollowing: Bool { library.isFollowing(channelID: channel.id) }

    private var initial: String {
        String(channel.name.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased()
    }

    /// Stable colour derived from the channel id, so a channel always looks the same.
    private var tint: Color {
        let hash = abs(channel.id.hashValue)
        return Profile.palette[hash % Profile.palette.count]
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 18) {
                ZStack {
                    Circle()
                        .fill(LinearGradient(colors: [tint, tint.opacity(0.55)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                    if let url = channel.thumbnailURL {
                        AsyncThumbnail(url: url).clipShape(Circle())
                    } else {
                        Text(initial)
                            .font(.system(size: 84, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: 210, height: 210)
                .overlay(Circle().strokeBorder(.white, lineWidth: focused ? 6 : 0))
                .overlay(alignment: .bottom) {
                    if showsFollowState && isFollowing {
                        Label("Following", systemImage: "checkmark")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(Capsule().fill(.black.opacity(0.85)))
                            .overlay(Capsule().strokeBorder(.white.opacity(0.25), lineWidth: 1))
                            .offset(y: 12)
                    }
                }
                .shadow(color: .black.opacity(0.55), radius: focused ? 22 : 8, y: 6)

                Text(channel.name)
                    .font(.headline.weight(focused ? .semibold : .regular))
                    .foregroundStyle(focused ? .white : .white.opacity(0.65))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(width: 260, height: 62, alignment: .top)
            }
            .scaleEffect(focused ? 1.08 : 1)
            .animation(.easeOut(duration: 0.18), value: focused)
        }
        .buttonStyle(BareButtonStyle())
        .focusEffectDisabled()
        .focused($focused)
        .contextMenu {
            if showsFollowState {
                Button {
                    library.toggleFollow(channel)
                } label: {
                    Label(isFollowing ? "Unfollow" : "Follow",
                          systemImage: isFollowing ? "person.badge.minus" : "person.badge.plus")
                }
            }
        }
    }
}

/// All videos from one channel.
struct ChannelVideosView: View {
    let channel: Channel

    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var profiles: ProfileStore
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var coordinator: PlaybackCoordinator
    @Environment(\.dismiss) private var dismiss

    @State private var videos: [Video] = []
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var continuation: String?
    @State private var isLoadingMore = false

    private var isFollowing: Bool { library.isFollowing(channelID: channel.id) }
    private var isApproved: Bool { profiles.approvedChannels.contains { $0.id == channel.id } }
    private var isChild: Bool { profiles.current?.isChild ?? false }

    var body: some View {
        VStack(spacing: 0) {
            ScreenHeader(channel.name) {
                HStack(spacing: 16) {
                    if !isChild {
                        Button {
                            library.toggleFollow(channel)
                        } label: {
                            Label(isFollowing ? "Following" : "Follow",
                                  systemImage: isFollowing ? "checkmark" : "plus")
                        }

                        Button {
                            if isApproved {
                                profiles.removeApproved(channel)
                            } else {
                                profiles.approve(channel: channel)
                            }
                        } label: {
                            Label(isApproved ? "Approved for Kids" : "Approve for Kids",
                                  systemImage: isApproved ? "figure.child.circle.fill" : "figure.child")
                        }
                    }

                    Button { dismiss() } label: { Label("Close", systemImage: "xmark") }
                }
            }
            if isLoading {
                StatusView(systemImage: "person.2", title: "Loading…", isLoading: true)
            } else if let errorMessage {
                StatusView(systemImage: "wifi.exclamationmark", title: "Couldn’t load channel", message: errorMessage)
            } else if videos.isEmpty {
                StatusView(systemImage: "tray", title: "No videos here")
            } else {
                VideoGrid(videos: videos, onReachEnd: loadMore) { coordinator.play($0) }
            }
        }
        .background(Color.black.ignoresSafeArea())
        .task { await load() }
        // Coming back from the player: pick up a load that was cancelled while it was open.
        .onAppear {
            if videos.isEmpty && errorMessage == nil {
                Task { await load() }
            }
        }
    }

    private func load() async {
        guard let api = settings.api else {
            errorMessage = "Set an Invidious server in Options."
            isLoading = false
            return
        }
        do {
            let page = try await api.channelVideos(id: channel.id, continuation: nil)
            videos = library.removingBlocked(page.videos.deduplicatedByID())
            continuation = page.continuation
            isLoading = false
        } catch {
            // A cancelled request (e.g. the player opening over this view) isn't a failure —
            // stay in the loading state and let the retry on reappear pick it up.
            guard !error.isCancellation else { return }
            errorMessage = error.localizedDescription
            isLoading = false
        }
    }

    /// Pulls the next page when the grid is scrolled to the end.
    private func loadMore() {
        guard !isLoadingMore, let token = continuation, !token.isEmpty,
              let api = settings.api else { return }
        isLoadingMore = true
        Task {
            defer { isLoadingMore = false }
            do {
                let page = try await api.channelVideos(id: channel.id, continuation: token)
                guard !Task.isCancelled else { return }
                videos = library.removingBlocked((videos + page.videos).deduplicatedByID())
                // Stop paging when the server stops giving us anything new.
                continuation = page.videos.isEmpty ? nil : page.continuation
            } catch {
                guard !error.isCancellation else { return }
                continuation = nil // don't hammer a failing endpoint
            }
        }
    }
}
