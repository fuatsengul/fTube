import SwiftUI

/// Everything the player needs for one torrent stream.
struct TorrentPlayback: Identifiable {
    let id = UUID()
    let hash: String
    let url: URL
    let title: String
    let fileName: String
    let serverURL: String
    /// Needed to compute the OpenSubtitles hash for this exact file.
    var fileSizeBytes: Int64 = 0
    /// Kept so the item can be replayed from history after TorrServer has dropped it.
    var magnet: String = ""
    var fileIndex: Int = 0
    /// Carried through when replaying, so a remembered subtitle can be reused.
    var subtitleFileID: Int?

    /// The library's representation of this item.
    var libraryRef: TorrentRef {
        TorrentRef(magnet: magnet, infoHash: hash, fileIndex: fileIndex,
                   fileName: fileName, fileSizeBytes: fileSizeBytes,
                   subtitleFileID: subtitleFileID)
    }
}

/// Polls TorrServer for transfer stats while a torrent is playing.
///
/// Worth showing: when a stream stutters, the question is always whether the swarm is keeping
/// up, and the download rate against the video's bitrate answers it immediately.
@MainActor
final class TorrentStatsMonitor: ObservableObject {
    @Published private(set) var line: String?

    private var task: Task<Void, Never>?

    func start(api: TorrServerAPI, hash: String) {
        task?.cancel()
        task = Task { [weak self] in
            while !Task.isCancelled {
                if let stats = try? await api.stats(hash: hash) {
                    self?.line = Self.format(stats)
                }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    private static func format(_ s: TorrServerAPI.TorrentStats) -> String {
        var parts = ["↓ \(s.downloadText)", "↑ \(s.uploadText)"]
        parts.append("\(s.seeders) seed\(s.seeders == 1 ? "" : "s")")
        if s.peers > s.seeders { parts.append("\(s.peers) peers") }
        return parts.joined(separator: "   ")
    }
}

/// Plays a torrent stream through the existing mpv player.
///
/// There's no quality or audio-track list to build here: the file is whatever the release
/// contains, and mpv reads embedded subtitle and audio tracks from the container itself.
struct TorrentPlayerView: View {
    let playback: TorrentPlayback

    @EnvironmentObject private var library: Library
    @EnvironmentObject private var settings: AppSettings
    @StateObject private var stats = TorrentStatsMonitor()
    @Environment(\.dismiss) private var dismiss

    /// Resume is keyed by torrent hash + file, since these have no video id.
    private var resumeKey: String { "torrent:\(playback.hash):\(playback.fileName)" }

    var body: some View {
        MPVPlayerScreen(
            source: MPVSource(
                videoURL: playback.url,
                audioURL: nil,
                label: playback.fileName,
                isLive: false,
                startAt: library.resumePosition(for: resumeKey) ?? 0
            ),
            title: playback.title,
            channel: playback.fileName,
            // Now Playing reaches every phone in the Home, so the release name stays local.
            anonymousNowPlaying: true,
            statusLine: stats.line,
            preferredSubtitleLanguages: settings.subtitleLanguages,
            subtitleSearch: SubtitleSearchContext(
                streamURL: playback.url,
                fileSize: playback.fileSizeBytes,
                query: playback.title
            ),
            openSubtitles: OpenSubtitlesAPI(settings: settings),
            onSubtitleChosen: { fileID, language in
                library.rememberSubtitle(fileID: fileID, language: language,
                                         for: Video.forTorrent(playback.libraryRef,
                                                               title: playback.title))
            },
            onProgress: { seconds, total in
                library.saveResume(videoID: resumeKey, seconds: seconds, duration: total)
            },
            onExit: {
                releaseTorrent()
                dismiss()
            }
        )
        .onAppear {
            if let api = TorrServerAPI(urlString: playback.serverURL) {
                stats.start(api: api, hash: playback.hash)
            }
            // Torrent watches join the same history as YouTube ones.
            let item = Video.forTorrent(playback.libraryRef, title: playback.title)
            library.recordWatch(item)
            // Artwork arrives after the fact; a release name is all we start with.
            Task {
                guard let tmdb = TMDbAPI(apiKey: settings.tmdbAPIKey),
                      let art = await tmdb.artwork(forReleaseName: playback.fileName) else { return }
                library.setArtwork(art, for: item.id)
            }
        }
        .onDisappear { stats.stop() }
    }

    /// Drops the torrent from TorrServer on the way out so its cache is freed for whatever
    /// gets played next — the cache is capped, and stale torrents evict live pieces.
    private func releaseTorrent() {
        stats.stop()
        guard let api = TorrServerAPI(urlString: playback.serverURL) else { return }
        let hash = playback.hash
        Task.detached { await api.remove(hash: hash) }
    }
}
