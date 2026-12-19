import Foundation
import Combine
import SwiftUI

/// One torrent being prepared in the background.
struct QueuedTorrent: Identifiable, Equatable {
    let id = UUID()
    let magnet: String
    var title: String
    var hash: String?
    var file: TorrentFile?
    var state: State
    var stats: TorrServerAPI.TorrentStats?
    /// Bytes we've pulled so far. Counted here rather than read from the server because this
    /// is cumulative and monotonic — the server's cache figure moves both ways.
    var bufferedBytes: Int64 = 0
    /// Size of the file being fetched, so progress can be a percentage.
    var totalBytes: Int64 = 0
    /// True once the whole file has been pulled onto the server.
    var isComplete = false
    /// Pushed with the web page's incognito switch on; carried to the player so it records
    /// nothing and drops the torrent from the server afterwards.
    var incognito = false
    /// Start playing as soon as it's ready (sent from the web page's "Play on…").
    var autoPlay = false

    var progress: Double {
        guard totalBytes > 0 else { return 0 }
        return min(Double(bufferedBytes) / Double(totalBytes), 1)
    }
    /// Bytes per second of video, from the file size and its probed duration. Lets the banner
    /// talk in minutes of runway, which is what actually tells you whether it'll play through.
    var bytesPerSecondOfVideo: Double?

    /// Seconds of video banked so far.
    var bufferedSeconds: Double? {
        guard let rate = bytesPerSecondOfVideo, rate > 0 else { return nil }
        return Double(bufferedBytes) / rate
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
            if isComplete { return "Ready · fully downloaded" }
            let percent = Int(progress * 100)
            if let stats, stats.downloadBytesPerSecond > 0 {
                return "Ready · \(percent)% · \(stats.downloadText)"
            }
            return "Ready · \(percent)% downloaded"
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

    /// Called when an item marked `autoPlay` becomes ready.
    var onAutoPlay: (@MainActor (QueuedTorrent) -> Void)?

    var hasItems: Bool { !items.isEmpty }
    var readyCount: Int { items.filter(\.isReady).count }

    func enqueue(magnet: String, api: TorrServerAPI, title: String = "Torrent", incognito: Bool = false,
                 autoPlay: Bool = false) {
        // Pushing the same magnet twice should just surface the existing entry — though asking
        // for privacy, or to play it now, the second time still counts.
        if let index = items.firstIndex(where: { $0.magnet == magnet }) {
            if incognito { items[index].incognito = true }
            if autoPlay {
                items[index].autoPlay = true
                if items[index].isReady { onAutoPlay?(items[index]) }
            }
            return
        }
        var item = QueuedTorrent(magnet: magnet, title: title, state: .resolving)
        item.incognito = incognito
        item.autoPlay = autoPlay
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
        let playableAt = rate.map { Int64($0 * targetRunwaySeconds) } ?? fallbackBufferBytes
        update(id) { $0.totalBytes = file.lengthBytes }

        // Keep going to the end of the file rather than stopping once it's playable: the whole
        // point of the queue is that it's banked by the time you sit down. TorrServer only
        // fetches while something reads, so this loop is what keeps it moving.
        var fetched: Int64 = 0
        var markedReady = false
        let chunk: Int64 = 8 * 1024 * 1024

        while fetched < file.lengthBytes, !Task.isCancelled {
            var request = URLRequest(url: url)
            request.timeoutInterval = 120
            request.setValue("bytes=\(fetched)-\(fetched + chunk - 1)", forHTTPHeaderField: "Range")
            guard let (data, _) = try? await URLSession.shared.data(for: request), !data.isEmpty else {
                // A stalled swarm. Leave it playable and let the player deal with it, but give
                // the peers a moment before trying the same range again.
                if !markedReady {
                    update(id) { $0.state = .ready }
                    markedReady = true
                }
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                continue
            }
            fetched += Int64(data.count)
            update(id) { $0.bufferedBytes = fetched }

            if !markedReady, fetched >= playableAt {
                update(id) { $0.state = .ready }
                markedReady = true
            }
        }

        guard !Task.isCancelled else { return }
        update(id) {
            $0.state = .ready
            $0.isComplete = $0.bufferedBytes >= file.lengthBytes
        }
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
        let wasReady = items[index].isReady
        change(&items[index])
        let item = items[index]
        if !wasReady, item.isReady, item.autoPlay { onAutoPlay?(item) }
    }

    /// Plays a queued item and hands it to the player. False if it has no file yet.
    @discardableResult
    func play(_ item: QueuedTorrent, coordinator: PlaybackCoordinator, torrServerURL: String) -> Bool {
        // Playable as soon as there's a file, even mid-buffer — a healthy swarm is watchable
        // long before the target is reached.
        guard let api = TorrServerAPI(urlString: torrServerURL), let hash = item.hash, let file = item.file,
              let url = api.streamURL(hash: hash, file: file) else { return false }
        coordinator.playTorrent(TorrentPlayback(
            hash: hash, url: url, title: item.title, fileName: file.name,
            serverURL: torrServerURL, fileSizeBytes: file.lengthBytes,
            magnet: item.magnet, fileIndex: file.id, incognito: item.incognito
        ))
        handOff(item.id)
        return true
    }
}

// MARK: - Non-observing access

/// Hands the queue to views that only *act* on it, without subscribing to its changes.
///
/// `@EnvironmentObject` always observes, and the queue republishes every couple of seconds
/// while anything downloads — so a view that merely enqueues was being re-evaluated at that
/// rate. For RootTabView that meant the whole tab view.
private struct TorrentQueueKey: EnvironmentKey {
    static let defaultValue: TorrentQueue? = nil
}

extension EnvironmentValues {
    var torrentQueue: TorrentQueue? {
        get { self[TorrentQueueKey.self] }
        set { self[TorrentQueueKey.self] = newValue }
    }
}
