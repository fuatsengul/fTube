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
    /// Pushed with the web page's incognito switch on: nothing is recorded, and the torrent
    /// and any subtitle fetched for it are deleted once playback ends.
    var incognito = false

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
    /// The subtitle chosen last time for this file, resolved from the local cache or re-fetched.
    @State private var rememberedSubtitle: URL?
    /// Subtitles downloaded during an incognito watch, deleted when it ends.
    @State private var privateSubtitleIDs: [Int] = []
    @Environment(\.dismiss) private var dismiss

    /// Resume is keyed by torrent hash + file, since these have no video id.
    /// Must be the library item's id: resuming, progress bars and erase all look the
    /// position up by that. Keying it by filename left torrents out of all three.
    private var resumeKey: String { playback.libraryRef.itemID }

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
            externalSubtitle: rememberedSubtitle,
            statusLine: stats.line,
            preferredSubtitleLanguages: settings.subtitleLanguages,
            subtitleSearch: SubtitleSearchContext(
                streamURL: playback.url,
                fileSize: playback.fileSizeBytes,
                query: playback.title
            ),
            openSubtitles: OpenSubtitlesAPI(settings: settings),
            onSubtitleChosen: { fileID, language in
                guard !playback.incognito else {
                    privateSubtitleIDs.append(fileID)
                    return
                }
                library.rememberSubtitle(fileID: fileID, language: language,
                                         for: Video.forTorrent(playback.libraryRef,
                                                               title: playback.title))
            },
            onProgress: { seconds, total in
                guard !playback.incognito else { return }
                library.saveResume(videoID: resumeKey, seconds: seconds, duration: total)
            },
            onExit: {
                // The torrent stays on the server: the queue may have downloaded the whole film,
                // and dropping it here threw that away and made resuming start from zero.
                // TorrServer idles it after 30s without a reader, and the disk cache is capped;
                // it's removed for good by erasing it from history.
                stats.stop()
                dismiss()
            }
        )
        .onAppear {
            if let api = TorrServerAPI(urlString: playback.serverURL) {
                stats.start(api: api, hash: playback.hash)
            }
            guard !playback.incognito else { return }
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
        .onDisappear {
            stats.stop()
            if playback.incognito { cleanUpPrivateWatch() }
        }
        .task { await resolveRememberedSubtitle() }
    }

    /// An incognito watch leaves nothing behind: its subtitles are deleted, and the torrent is
    /// dropped from the server (its cache goes with it) — unless the same release is also in
    /// history or Saved from an ordinary watch, which still needs it.
    private func cleanUpPrivateWatch() {
        for fileID in privateSubtitleIDs { Library.removeSubtitleFile(fileID) }
        privateSubtitleIDs = []
        let hash = playback.hash
        let kept = (library.history + library.saved).contains { $0.torrent?.infoHash == hash }
        guard !kept, let api = TorrServerAPI(urlString: playback.serverURL) else { return }
        Task.detached { await api.remove(hash: hash) }
    }

    /// Finds the subtitle last used with this file: the cached copy if it's still on disk,
    /// otherwise re-fetched by id — which spends a download, but only when the cache is gone.
    private func resolveRememberedSubtitle() async {
        guard let fileID = playback.subtitleFileID else { return }
        let cached = FileManager.default.temporaryDirectory
            .appendingPathComponent("ftube-sub-\(fileID).srt")
        if FileManager.default.fileExists(atPath: cached.path) {
            rememberedSubtitle = cached
            return
        }
        guard let api = OpenSubtitlesAPI(settings: settings),
              let file = try? await api.downloadSubtitleFile(fileID: fileID) else { return }
        rememberedSubtitle = file
    }
}
