import SwiftUI

/// Fetches a video's streams and jumps straight into mpv playback — no detail page.
/// mpv plays YouTube's adaptive streams directly: reliable 1080p for regular videos
/// (H.264 video + AAC audio) and native HLS for live streams, plus quality & subtitle menus.
struct DirectPlayerView: View {
    let video: Video
    /// Start time from a pushed link's `?t=` — takes precedence over the saved resume position.
    var startOverride: Double?
    /// Pushed with the web page's incognito switch on: plays, but leaves nothing in the
    /// library — no history entry, watch date or resume point.
    var incognito = false

    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var screenTime: ScreenTime
    @Environment(\.dismiss) private var dismiss

    @State private var phase: Phase = .loading
    @State private var outOfTime = false

    @State private var sponsorSegments: [SponsorSegment] = []

    enum Phase {
        case loading
        case ready(MPVSource, detailed: Video, qualities: [PlayerQuality], captions: [Caption], audioTracks: [AudioTrack])
        case failed(String)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if outOfTime {
                // Budget spent — the animals have gone to sleep.
                SleepingAnimalView { dismiss() }
            } else {
                switch phase {
                case .loading:
                    StatusView(systemImage: "play.rectangle", title: "Loading \(video.title)…", isLoading: true)
                case let .failed(message):
                    StatusView(systemImage: "exclamationmark.triangle", title: "Can’t play video", message: message)
                case let .ready(source, detailedVideo, qualities, captions, audioTracks):
                    MPVPlayerScreen(
                        source: source,
                        title: detailedVideo.title,
                        channel: detailedVideo.author,
                        thumbnailURL: detailedVideo.thumbnailURL,
                        qualities: qualities,
                        captions: captions,
                        audioTracks: audioTracks,
                        sponsorSegments: sponsorSegments,
                        // Now Playing reaches every phone in the Home.
                        anonymousNowPlaying: incognito,
                        remote: TVRemote.Item(title: detailedVideo.title, subtitle: detailedVideo.author,
                                              thumbnailURL: detailedVideo.thumbnailURL,
                                              video: incognito ? nil : detailedVideo,
                                              isLive: detailedVideo.isLive),
                        onPlaybackTick: { seconds in
                            screenTime.addPlaybackTime(seconds)
                            if screenTime.isExhausted {
                                outOfTime = true
                                return true
                            }
                            return false
                        },
                        onProgress: { seconds, total in
                            guard !incognito else { return }
                            library.saveResume(videoID: video.id, seconds: seconds, duration: total)
                        }
                    ) {
                        dismiss()
                    }
                    .onAppear {
                        if !incognito { library.recordWatch(detailedVideo) }
                    }
                }
            }
        }
        .task {
            // Don't even start if today's budget is already spent.
            if screenTime.isExhausted {
                outOfTime = true
                return
            }
            await resolve()
        }
        // Fetched alongside the video so a slow (or down) SponsorBlock never delays playback.
        .task { await loadSponsorSegments() }
    }

    private func loadSponsorSegments() async {
        guard settings.sponsorBlockEnabled, !settings.sponsorCategories.isEmpty else { return }
        do {
            let found = try await SponsorBlockAPI.segments(
                videoID: video.id,
                categories: settings.sponsorCategories
            )
            guard !Task.isCancelled else { return }
            sponsorSegments = found
            if !found.isEmpty {
                FTLog("sponsorblock: \(found.count) segment(s) for \(video.id)")
            }
        } catch {
            // Purely optional — a failure here should never interrupt watching.
            guard !error.isCancellation else { return }
            FTLog("sponsorblock failed: \(error.localizedDescription)")
        }
    }

    private func resolve() async {
        guard let api = settings.api else {
            phase = .failed("Set an Invidious server in Options.")
            return
        }
        // A torrent item must never reach this player: its id would go to Invidious, telling
        // the YouTube side what's being watched. The coordinator routes them elsewhere, and
        // this makes that guarantee explicit rather than implied.
        guard !video.isTorrent else {
            phase = .failed("This item plays through the torrent player.")
            return
        }
        do {
            let (detailedVideo, streams, captions, audioTracks) = try await api.videoDetails(id: video.id)
            let qualities = Self.qualityOptions(streams)
            FTLog("details ok for \(video.id): live=\(detailedVideo.isLive), \(streams.count) streams, \(qualities.count) qualities, \(captions.count) captions, \(audioTracks.count) audio tracks")
            guard var source = Self.bestSource(streams, qualities: qualities, isLive: detailedVideo.isLive, preferredHeight: settings.preferredHeight) else {
                phase = .failed("No playable streams were found for this video.")
                return
            }
            // Start on the original-language audio when the video offers dubs, and pick up
            // where this profile left off.
            let resumeAt = detailedVideo.isLive
                ? 0
                : (startOverride ?? library.resumePosition(for: video.id) ?? 0)
            let audioURL = detailedVideo.isLive ? source.audioURL : (audioTracks.first?.url ?? source.audioURL)
            source = MPVSource(videoURL: source.videoURL, audioURL: audioURL,
                               label: source.label, isLive: source.isLive, startAt: resumeAt)
            if resumeAt > 0 { FTLog("resuming \(video.id) at \(Int(resumeAt))s") }
            // Put the video's original language first in the subtitle list too.
            let originalLanguage = audioTracks.first(where: \.isOriginal)?.languageCode ?? ""
            let orderedCaptions = Self.orderCaptions(captions, preferring: originalLanguage)

            phase = .ready(source, detailed: detailedVideo, qualities: qualities,
                           captions: orderedCaptions, audioTracks: audioTracks)
        } catch {
            // A cancelled request (view dismissed / task replaced) is not a failure.
            guard !error.isCancellation else { return }
            FTLog("details FAILED for \(video.id): \(error)")
            phase = .failed(error.localizedDescription)
        }
    }

    /// Initial source. Only *actual* live streams use HLS (some Invidious instances now expose
    /// an `hlsUrl` for on-demand videos too, but that proxied HLS stalls — VODs must use the
    /// reliable adaptive H.264 path). For VODs: best H.264 ≤ cap, else any adaptive, else
    /// progressive.
    static func bestSource(_ streams: [PlaybackStream], qualities: [PlayerQuality], isLive: Bool, preferredHeight cap: Int) -> MPVSource? {
        if isLive, let hls = streams.first(where: { $0.kind == .hls }) {
            return MPVSource(videoURL: hls.url, audioURL: nil, label: "Live (HLS)", isLive: true)
        }
        // Prefer H.264 within the cap (reliable hardware decode), else highest H.264, else any.
        let h264 = qualities.filter { $0.codec == "h264" }
        let pick = h264.first(where: { $0.height <= cap }) ?? h264.first ?? qualities.first
        if let q = pick {
            return MPVSource(videoURL: q.videoURL, audioURL: q.audioURL, label: q.label)
        }
        if let p = streams.filter({ $0.kind == .progressive }).sorted(by: { ($0.height ?? 0) > ($1.height ?? 0) }).first {
            return MPVSource(videoURL: p.url, audioURL: nil, label: p.height.map { "\($0)p" } ?? "Auto")
        }
        // Last resort: a stray HLS (e.g. VOD with no usable adaptive/progressive).
        if let hls = streams.first(where: { $0.kind == .hls }) {
            return MPVSource(videoURL: hls.url, audioURL: nil, label: "Auto (HLS)", isLive: isLive)
        }
        return nil
    }

    /// Sorts captions so the video's original language comes first.
    static func orderCaptions(_ captions: [Caption], preferring language: String) -> [Caption] {
        guard !language.isEmpty else { return captions }
        let base = String(language.split(separator: "-").first ?? "")
        return captions.sorted { a, b in
            let aMatch = a.languageCode.hasPrefix(base)
            let bMatch = b.languageCode.hasPrefix(base)
            if aMatch != bMatch { return aMatch }
            return a.label < b.label
        }
    }

    /// All selectable qualities across codecs/frame-rates, best first (Yattee-style detail).
    static func qualityOptions(_ streams: [PlaybackStream]) -> [PlayerQuality] {
        let adaptive = streams.filter { $0.kind == .adaptive && $0.audioURL != nil && $0.height != nil }
        // Codec preference for ordering at equal resolution: H.264, then VP9, then AV1.
        func codecRank(_ c: String?) -> Int { c == "h264" ? 0 : (c == "vp9" ? 1 : 2) }
        let sorted = adaptive.sorted {
            let ha = $0.height ?? 0, hb = $1.height ?? 0
            if ha != hb { return ha > hb }
            if ($0.fps ?? 0) != ($1.fps ?? 0) { return ($0.fps ?? 0) > ($1.fps ?? 0) }
            return codecRank($0.videoCodec) < codecRank($1.videoCodec)
        }
        var seen = Set<String>()
        return sorted.compactMap { s in
            guard let h = s.height else { return nil }
            let label = qualityLabel(height: h, fps: s.fps, codec: s.codecName)
            guard seen.insert(label).inserted else { return nil }
            return PlayerQuality(label: label, videoURL: s.url, audioURL: s.audioURL, height: h, codec: s.videoCodec, fps: s.fps)
        }
    }

    private static func qualityLabel(height: Int, fps: Int?, codec: String?) -> String {
        var res = "\(height)p"
        if let fps, fps >= 50 { res += "\(fps)" }
        if let codec { return "\(res) · \(codec)" }
        return res
    }
}
