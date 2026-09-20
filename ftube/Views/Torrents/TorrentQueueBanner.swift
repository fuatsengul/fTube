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
                fileName: file.name, serverURL: settings.torrServerURL
            ))
            queue.handOff(item.id)
        }
    }
}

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
        case .resolving, .buffering: return "arrow.down.circle"
        case .ready: return "play.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        }
    }

    private var tint: Color {
        if isFailed { return .orange }
        return item.isReady ? .green : .white
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                if case .resolving = item.state {
                    ProgressView().scaleEffect(0.8).frame(width: 26)
                } else {
                    Image(systemName: icon)
                        .font(.system(size: 24))
                        .foregroundStyle(focused ? .black : tint)
                        .frame(width: 26)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.system(size: 22, weight: .semibold))
                        .lineLimit(1)
                    Text(item.statusText)
                        .font(.system(size: 18).monospacedDigit())
                        .foregroundStyle(focused ? .black.opacity(0.6) : .white.opacity(0.6))
                        .lineLimit(1)
                }
            }
            .foregroundStyle(focused ? .black : .white)
            .frame(maxWidth: 420, alignment: .leading)
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(focused ? .white : .black.opacity(0.8))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(.white.opacity(focused ? 0 : 0.2), lineWidth: 1)
            )
            .scaleEffect(focused ? 1.04 : 1)
            .animation(.easeOut(duration: 0.15), value: focused)
        }
        .buttonStyle(BareButtonStyle())
        .focusEffectDisabled()
        .focused($focused)
    }
}
