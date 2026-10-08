import SwiftUI

/// Top-right banner listing torrents being prepared in the background.
///
/// Appears only while something is queued. Each row is focusable: select a ready one to start
/// playing it, or a failed one to dismiss it.
struct TorrentQueueBanner: View {
    @EnvironmentObject private var queue: TorrentQueue
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var coordinator: PlaybackCoordinator

    var body: some View {
        if queue.hasItems {
            VStack(alignment: .trailing, spacing: 10) {
                ForEach(queue.items) { item in
                    TorrentQueueRow(item: item) { select(item) }
                        .contextMenu {
                            // The banner is where the queue lives now that the tab is gone, so
                            // cancelling has to be possible from here.
                            Button(role: .destructive) {
                                queue.remove(item.id, api: TorrServerAPI(urlString: settings.torrServerURL))
                            } label: {
                                Label("Remove from queue", systemImage: "trash")
                            }
                        }
                }
            }
            // Its own focus section, so moving right from the content reaches the banner
            // instead of the focus engine hunting through cards.
            .focusSection()
            .transition(.move(edge: .trailing).combined(with: .opacity))
            .animation(.easeOut(duration: 0.25), value: queue.items)
        }
    }

    private func select(_ item: QueuedTorrent) {
        let api = TorrServerAPI(urlString: settings.torrServerURL)
        switch item.state {
        case .failed:
            queue.remove(item.id, api: api)
        case .resolving, .buffering, .ready:
            // Playable as soon as there's a file, even mid-buffer — waiting is a choice, not
            // a requirement, and a healthy swarm is ready long before the target is hit.
            guard let api, let hash = item.hash, let file = item.file,
                  let url = api.streamURL(hash: hash, file: file) else { return }
            coordinator.playTorrent(TorrentPlayback(
                hash: hash, url: url, title: item.title,
                fileName: file.name, serverURL: settings.torrServerURL,
                fileSizeBytes: file.lengthBytes, magnet: item.magnet, fileIndex: file.id,
                incognito: item.incognito
            ))
            queue.handOff(item.id)
        }
    }
}

/// Styled to match the sidebar's section pill in the opposite corner — same capsule, same
/// height, just wider to fit a title and its status. Keeping it in that chrome band is what
/// stops it sitting on top of the content grid.
private struct TorrentQueueRow: View {
    let item: QueuedTorrent
    let action: () -> Void

    @FocusState private var focused: Bool

    private var isFailed: Bool {
        if case .failed = item.state { return true }
        return false
    }

    private var icon: String {
        switch item.state {
        case .resolving, .buffering: return "arrow.down"
        case .ready: return "play.fill"
        case .failed: return "exclamationmark"
        }
    }

    private var tint: Color {
        if isFailed { return .orange }
        return item.isReady ? .green : .white
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(focused ? .black.opacity(0.10) : .white.opacity(0.15))
                        .frame(width: 40, height: 40)
                    if case .resolving = item.state {
                        ProgressView().scaleEffect(0.7)
                    } else {
                        Image(systemName: icon)
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(focused ? .black : tint)
                    }
                }

                Text(item.title)
                    .font(.system(size: 24, weight: .bold))
                    .lineLimit(1)
                    .layoutPriority(1)    // the name is what identifies it — never sacrifice it

                Text(item.statusText)
                    .font(.system(size: 20).monospacedDigit())
                    .foregroundStyle(focused ? .black.opacity(0.55) : .white.opacity(0.55))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(-1)
            }
            .foregroundStyle(focused ? .black : .white)
            .padding(.leading, 10)
            .padding(.trailing, 22)
            .padding(.vertical, 9)
            .frame(maxWidth: 640)
            .background(Capsule().fill(focused ? .white : .black.opacity(0.55)))
            .overlay(Capsule().strokeBorder(.white.opacity(focused ? 0 : 0.12), lineWidth: 1))
            .scaleEffect(focused ? 1.04 : 1)
            .animation(.easeOut(duration: 0.15), value: focused)
        }
        .buttonStyle(BareButtonStyle())
        .focusEffectDisabled()
        .focused($focused)
    }
}
