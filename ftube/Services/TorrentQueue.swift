import Foundation
import Combine

/// One torrent being prepared in the background.
struct QueuedTorrent: Identifiable, Equatable {
    let id = UUID()
    let magnet: String
    var title: String
    var hash: String?
    var file: TorrentFile?
    var state: State
    var stats: TorrServerAPI.TorrentStats?
    /// Bytes of the head we've pulled into TorrServer's cache, so playback starts smoothly.
    var bufferedBytes: Int64 = 0

    enum State: Equatable {
        case resolving          // waiting on peers for the file list
        case buffering          // metadata in hand, pulling the first pieces
        case ready
        case failed(String)
    }

    var isReady: Bool { state == .ready }

    var statusText: String {
        switch state {
        case .resolving:
            return "Looking for seeds…"
        case .buffering:
            let mb = Double(bufferedBytes) / 1_000_000
            if let stats, stats.downloadBytesPerSecond > 0 {
                return String(format: "Buffering %.0f MB · %@", mb, stats.downloadText)
            }
            return String(format: "Buffering %.0f MB…", mb)
        case .ready:
            if let stats, stats.seeders > 0 {
                return "Ready · \(stats.seeders) seed\(stats.seeders == 1 ? "" : "s")"
            }
            return "Ready to play"
        case let .failed(reason):
            return reason
        }
    }
}

/// Prepares pushed magnets in the background so nothing blocks the screen.
///
/// A magnet can take most a minute before it's playable: peers have to be found, metadata
/// fetched, then enough of the file's head pulled in that playback doesn't stall on the first
/// seek. Doing that behind a banner means you can carry on watching something else meanwhile.
@MainActor
final class TorrentQueue: ObservableObject {
    @Published private(set) var items: [QueuedTorrent] = []

    /// How much of the file's head to pull before calling it ready. Roughly ten seconds of
    /// 1080p, which is enough to absorb a thin swarm's jitter at the start.
    private let targetBufferBytes: Int64 = 16 * 1024 * 1024

    private var tasks: [UUID: Task<Void, Never>] = [:]

    var hasItems: Bool { !items.isEmpty }
    var readyCount: Int { items.filter(\.isReady).count }

    func enqueue(magnet: String, api: TorrServerAPI, title: String = "Torrent") {
        // Pushing the same magnet twice should just surface the existing entry.
        guard !items.contains(where: { $0.magnet == magnet }) else { return }
        let item = QueuedTorrent(magnet: magnet, title: title, state: .resolving)
        items.append(item)
        tasks[item.id] = Task { await prepare(item.id, api: api) }
    }

    func remove(_ id: UUID, api: TorrServerAPI?) {
        tasks[id]?.cancel()
        tasks[id] = nil
        if let hash = items.first(where: { $0.id == id })?.hash, let api {
            Task.detached { await api.remove(hash: hash) }
        }
        items.removeAll { $0.id == id }
    }

    /// Called once playback starts — the player owns the torrent from here, including
    /// dropping it from the server on exit.
    func handOff(_ id: UUID) {
        tasks[id]?.cancel()
        tasks[id] = nil
        items.removeAll { $0.id == id }
    }

    // MARK: - Preparation

    private func prepare(_ id: UUID, api: TorrServerAPI) async {
        do {
            let torrent = try await api.openTorrent(magnet: items.first { $0.id == id }?.magnet ?? "")
            guard !Task.isCancelled, let file = torrent.primaryVideo else {
                update(id) { $0.state = .failed("No video file in that torrent.") }
                return
            }
            update(id) {
                $0.hash = torrent.hash
                $0.file = file
                $0.title = torrent.name
                $0.state = .buffering
            }
            await buffer(id: id, api: api, hash: torrent.hash, file: file)
        } catch {
            guard !Task.isCancelled else { return }
            update(id) { $0.state = .failed(error.localizedDescription) }
        }
    }

    /// Pulls the head of the file so TorrServer has it cached before playback starts, polling
    /// stats as it goes. Without this the player opens and immediately stalls on a thin swarm.
    private func buffer(id: UUID, api: TorrServerAPI, hash: String, file: TorrentFile) async {
        guard let url = api.streamURL(hash: hash, file: file) else {
            update(id) { $0.state = .ready }
            return
        }
        // Poll stats alongside the fetch so the banner keeps moving.
        let poller = Task { [weak self] in
            while !Task.isCancelled {
                if let stats = try? await api.stats(hash: hash) {
                    await MainActor.run { self?.update(id) { $0.stats = stats } }
                }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
        defer { poller.cancel() }

        var fetched: Int64 = 0
        let chunk: Int64 = 4 * 1024 * 1024
        while fetched < targetBufferBytes, !Task.isCancelled {
            var request = URLRequest(url: url)
            request.timeoutInterval = 60
            request.setValue("bytes=\(fetched)-\(fetched + chunk - 1)", forHTTPHeaderField: "Range")
            guard let (data, _) = try? await URLSession.shared.data(for: request), !data.isEmpty else {
                break   // a stalled swarm — let it be playable anyway and stall in the player
            }
            fetched += Int64(data.count)
            update(id) { $0.bufferedBytes = fetched }
        }
        guard !Task.isCancelled else { return }
        update(id) { $0.state = .ready }
    }

    private func update(_ id: UUID, _ change: (inout QueuedTorrent) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[index])
    }
}
