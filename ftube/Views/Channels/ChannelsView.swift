import SwiftUI

/// Browsable grid of channels. On a kids profile this is the approved list — the main way to
/// explore without typing. Selecting one opens all of its videos.
struct ChannelsView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var profiles: ProfileStore
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var coordinator: PlaybackCoordinator

    private var isChild: Bool { profiles.current?.isChild ?? false }

    /// Channels the profile follows (kids: the approved list, which they can't change).
    private var following: [Channel] {
        isChild ? profiles.approvedChannels : library.followed
    }

    /// Watched-but-not-followed channels, offered as suggestions to follow.
    private var suggestions: [Channel] {
        guard !isChild else { return [] }
        let followedIDs = Set(library.followed.map(\.id))
        return library.watchedChannels.filter { !followedIDs.contains($0.id) }
    }

    private let columns = [GridItem(.adaptive(minimum: 300, maximum: 360), spacing: 50)]

    var body: some View {
        VStack(spacing: 0) {
            ScreenHeader("Channels")
            if following.isEmpty && suggestions.isEmpty {
                StatusView(
                    systemImage: "person.2",
                    title: "No channels yet",
                    message: isChild
                        ? "A grown-up can add channels in Options → Parental Controls."
                        : "Follow a channel from any video (long-press → Follow) and it'll appear here."
                )
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 44) {
                        if !following.isEmpty {
                            section(isChild ? "Your Channels" : "Following", channels: following)
                        }
                        if !suggestions.isEmpty {
                            section("From Your History", channels: suggestions)
                        }
                    }
                    .padding(.vertical, 40)
                }
            }
        }
    }

    private func section(_ title: String, channels: [Channel]) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title)
                .font(.title2.weight(.semibold))
                .padding(.horizontal, screenMargin)
            LazyVGrid(columns: columns, spacing: 50) {
                ForEach(channels) { channel in
                    ChannelTile(channel: channel, showsFollowState: !isChild) {
                        coordinator.openChannel(id: channel.id, name: channel.name)
                    }
                }
            }
            .padding(.horizontal, screenMargin)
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
                VideoGrid(videos: videos) { coordinator.play($0) }
            }
        }
        .background(Color.black.ignoresSafeArea())
        .task { await load() }
    }

    private func load() async {
        guard let api = settings.api else {
            errorMessage = "Set an Invidious server in Options."
            isLoading = false
            return
        }
        defer { isLoading = false }
        do {
            videos = try await api.channelVideos(id: channel.id)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
