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
    /// Bytes per second of video, from the file size and its probed duration. Lets the banner
    /// talk in minutes of runway, which is what actually tells you whether it'll play through.
    var bytesPerSecondOfVideo: Double?

    /// Seconds of video currently cached on the server.
    var bufferedSeconds: Double? {
        guard let rate = bytesPerSecondOfVideo, rate > 0, let stats else { return nil }
        return Double(stats.cachedBytes) / rate
    }

    static func runwayText(_ seconds: Double) -> String {
        if seconds < 90 { return String(format: "%.0f sec", seconds) }
        return String(format: "%.1f min", seconds / 60)
    }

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
            if let seconds = bufferedSeconds, let stats {
                return "Buffering \(Self.runwayText(seconds)) · \(stats.downloadText)"
            }
            if let stats { return "Buffering \(stats.cachedText) · \(stats.downloadText)" }
            return String(format: "Buffering %.0f MB…", Double(bufferedBytes) / 1_000_000)
        case .ready:
            guard let stats else { return "Ready to play" }
            // Keep reporting movement: a static "Ready" looked like it had stopped.
            if let seconds = bufferedSeconds {
                // The rate only earns its space while something is actually being pulled;
                // TorrServer idles once the target's met and nothing is reading.
                return stats.downloadBytesPerSecond > 0
                    ? "Ready · \(Self.runwayText(seconds)) · \(stats.downloadText)"
                    : "Ready · \(Self.runwayText(seconds)) buffered"
            }
            if stats.downloadBytesPerSecond > 0 {
                return "Ready · \(stats.cachedText) · \(stats.downloadText)"
            }
            return "Ready · \(stats.cachedText) cached"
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

    /// Seconds of video to bank before calling it ready. A duration-based target adapts to
    /// bitrate, where a fixed byte count buffers far too little for a high-bitrate release and
    /// needlessly much for a small one.
    private let targetRunwaySeconds: Double = 45
    /// Used only until the duration is known.
    private let fallbackBufferBytes: Int64 = 16 * 1024 * 1024

    private var tasks: [UUID: Task<Void, Never>] = [:]
    /// Stats polling runs for as long as an item is queued. Stopping it at "ready" froze the
    /// banner's numbers, which read as the download having stopped — it hadn't.
    private var pollers: [UUID: Task<Void, Never>] = [:]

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
        pollers[id]?.cancel()
        pollers[id] = nil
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
        pollers[id]?.cancel()
        pollers[id] = nil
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
                $0.title = ReleaseName.display(torrent.name)
                $0.state = .buffering
            }
            startPolling(id, api: api, hash: torrent.hash)
            if let duration = await api.durationSeconds(hash: torrent.hash, index: file.id),
               duration > 0 {
                update(id) { $0.bytesPerSecondOfVideo = Double(file.lengthBytes) / duration }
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
        let rate = items.first { $0.id == id }?.bytesPerSecondOfVideo
        let target = rate.map { Int64($0 * targetRunwaySeconds) } ?? fallbackBufferBytes

        var fetched: Int64 = 0
        let chunk: Int64 = 4 * 1024 * 1024
        while fetched < target, !Task.isCancelled {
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

    /// Polls until the item leaves the queue, so a ready torrent still shows its live rate
    /// and growing cache — TorrServer keeps fetching well past our buffer target.
    private func startPolling(_ id: UUID, api: TorrServerAPI, hash: String) {
        pollers[id]?.cancel()
        pollers[id] = Task { [weak self] in
            while !Task.isCancelled {
                if let stats = try? await api.stats(hash: hash) {
                    await MainActor.run { self?.update(id) { $0.stats = stats } }
                }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    private func update(_ id: UUID, _ change: (inout QueuedTorrent) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[index])
    }
}
