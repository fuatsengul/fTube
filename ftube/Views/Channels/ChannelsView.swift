import SwiftUI

/// Browsable grid of channels. On a kids profile this is the approved list — the main way to
/// explore without typing. Selecting one opens all of its videos.
struct ChannelsView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var profiles: ProfileStore
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var coordinator: PlaybackCoordinator

    @State private var openChannel: Channel?

    private var channels: [Channel] {
        (profiles.current?.isChild ?? false) ? profiles.approvedChannels : library.watchedChannels
    }

    private let columns = [GridItem(.adaptive(minimum: 300, maximum: 360), spacing: 50)]

    var body: some View {
        VStack(spacing: 0) {
            ScreenHeader("Channels")
            if channels.isEmpty {
                StatusView(
                    systemImage: "person.2",
                    title: "No channels yet",
                    message: profiles.current?.isChild == true
                        ? "A grown-up can add channels in Options → Parental Controls."
                        : "Channels you watch will show up here."
                )
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 50) {
                        ForEach(channels) { channel in
                            ChannelTile(channel: channel) { openChannel = channel }
                        }
                    }
                    .padding(.horizontal, screenMargin)
                    .padding(.vertical, 40)
                }
            }
        }
        .fullScreenCover(item: $openChannel) { channel in
            ChannelVideosView(channel: channel)
        }
    }
}

/// A round channel tile with the channel's initial or artwork.
struct ChannelTile: View {
    let channel: Channel
    let action: () -> Void

    @FocusState private var focused: Bool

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
    }
}

/// All videos from one channel.
struct ChannelVideosView: View {
    let channel: Channel

    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var coordinator: PlaybackCoordinator
    @Environment(\.dismiss) private var dismiss

    @State private var videos: [Video] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            ScreenHeader(channel.name) {
                Button { dismiss() } label: { Label("Close", systemImage: "xmark") }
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
