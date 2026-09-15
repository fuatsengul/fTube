import SwiftUI

/// Plays a torrent stream through the existing mpv player.
///
/// There's no quality or audio-track list to build here: the file is whatever the release
/// contains, and mpv reads embedded subtitle and audio tracks from the container itself.
struct TorrentPlayerView: View {
    let playback: TorrentPlayback

    @EnvironmentObject private var library: Library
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
            onProgress: { seconds, total in
                library.saveResume(videoID: resumeKey, seconds: seconds, duration: total)
            },
            onExit: {
                releaseTorrent()
                dismiss()
            }
        )
    }

    /// Drops the torrent from TorrServer on the way out so its cache is freed for whatever
    /// gets played next — the cache is capped, and stale torrents evict live pieces.
    private func releaseTorrent() {
        guard let api = TorrServerAPI(urlString: playback.serverURL) else { return }
        let hash = playback.hash
        Task.detached { await api.remove(hash: hash) }
    }
}
