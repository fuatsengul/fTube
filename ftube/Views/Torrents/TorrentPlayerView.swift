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
    /// What that subtitle is, for the web page's remote.
    @State private var rememberedSubtitleInfo: ExternalSubtitleInfo?
    /// Subtitles downloaded during an incognito watch, deleted when it ends.
    @State private var privateSubtitleIDs: [Int] = []
    /// Saves the subtitle timing once the adjusting stops.
    @State private var delaySave: Task<Void, Never>?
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
            externalSubtitleInfo: rememberedSubtitleInfo,
            loadSubtitle: { id in await subtitleFile(id) },
            subtitleDelay: library.remembered(resumeKey)?.subtitleDelay ?? 0,
            statusLine: stats.line,
            preferredSubtitleLanguages: settings.subtitleLanguages,
            subtitleSearch: SubtitleSearchContext(
                streamURL: playback.url,
                fileSize: playback.fileSizeBytes,
                query: playback.title
            ),
            openSubtitles: OpenSubtitlesAPI(settings: settings),
            remote: TVRemote.Item(title: playback.title, subtitle: "Torrent",
                                  thumbnailURL: library.history.first { $0.id == resumeKey }?.thumbnailURL,
                                  video: playback.incognito ? nil
                                      : Video.forTorrent(playback.libraryRef, title: playback.title)),
            onSubtitleChosen: { fileID, language in
                guard !playback.incognito else {
                    privateSubtitleIDs.append(fileID)
                    return
                }
                library.rememberSubtitle(fileID: fileID, language: language,
                                         for: Video.forTorrent(playback.libraryRef,
                                                               title: playback.title))
            },
            onSubtitleDelayChanged: { delay in
                guard !playback.incognito else { return }
                delaySave?.cancel()
                delaySave = Task {
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    guard !Task.isCancelled else { return }
                    library.rememberSubtitleDelay(delay, for: Video.forTorrent(playback.libraryRef,
                                                                               title: playback.title))
                }
            },
            rememberedAudioTrack: library.remembered(resumeKey)?.audioTrack,
            rememberedSubtitleTrack: library.remembered(resumeKey)?.subtitleTrack,
            onAudioTrackChosen: { index in
                guard !playback.incognito else { return }
                library.rememberAudioTrack(index, for: Video.forTorrent(playback.libraryRef, title: playback.title))
            },
            onSubtitleTrackChosen: { index, language in
                guard !playback.incognito else { return }
                library.rememberSubtitleTrack(index, language: language,
                                              for: Video.forTorrent(playback.libraryRef, title: playback.title))
            },
            onSubtitleUploadChosen: { upload, language in
                guard !playback.incognito else { return }
                library.rememberSubtitleUpload(upload, language: language,
                                               for: Video.forTorrent(playback.libraryRef, title: playback.title))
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

    /// Finds the subtitle last used with this file, on this TV or elsewhere: a file added on the
    /// web page comes from the sync server; an OpenSubtitles one from the local cache, then the
    /// sync server's copy, and only then a fresh download, which spends one of the day's.
    private func resolveRememberedSubtitle() async {
        let ref = library.remembered(resumeKey)
        // One of the file's own tracks was chosen: mpv turns that on itself.
        if ref?.subtitleTrack != nil { return }
        let language = ref?.subtitleLanguage
        let name = language.flatMap { Locale(identifier: "en").localizedString(forLanguageCode: $0) }
        if let upload = ref?.subtitleUpload, upload.allSatisfy(\.isHexDigit),
           let file = await subtitleFile("up\(upload)") {
            rememberedSubtitleInfo = ExternalSubtitleInfo(id: "up\(upload)", title: "Your subtitle file", language: language)
            rememberedSubtitle = file
            return
        }
        guard let fileID = ref?.subtitleFileID ?? playback.subtitleFileID,
              let file = await subtitleFile("os\(fileID)") else { return }
        rememberedSubtitleInfo = ExternalSubtitleInfo(id: "os\(fileID)", title: "OpenSubtitles · \(name ?? "subtitle")",
                                                      language: language)
        rememberedSubtitle = file
    }

    /// A subtitle file by the web page's id for it: "up<id>" for one added there, which only the
    /// sync server has, or "os<file id>" for OpenSubtitles — from the local cache, then the sync
    /// server's copy, and only then a fresh download, which spends one of the day's.
    private func subtitleFile(_ id: String) async -> URL? {
        if id.hasPrefix("up") {
            let upload = String(id.dropFirst(2))
            guard !upload.isEmpty, upload.allSatisfy(\.isHexDigit) else { return nil }
            return await fromSyncServer("up/\(upload)", cacheAs: "up-\(upload)")
        }
        guard id.hasPrefix("os"), let fileID = Int(id.dropFirst(2)) else { return nil }
        if let file = await fromSyncServer("os/\(fileID)", cacheAs: "\(fileID)") { return file }
        guard let api = OpenSubtitlesAPI(settings: settings) else { return nil }
        return try? await api.downloadSubtitleFile(fileID: fileID)
    }

    /// A subtitle from the local cache, or else the sync server's copy, cached for next time.
    private func fromSyncServer(_ path: String, cacheAs name: String) async -> URL? {
        let cached = Library.subtitleCache(name)
        if FileManager.default.fileExists(atPath: cached.path) { return cached }
        guard let data = await SyncEngine.shared.fetch("api/subtitles/\(path).srt"),
              (try? data.write(to: cached, options: .atomic)) != nil else { return nil }
        return cached
    }
}
