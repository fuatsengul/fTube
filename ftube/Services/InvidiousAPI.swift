import Foundation

/// A lightweight, self-contained client for the Invidious REST API.
///
/// Endpoints used (all public, no auth required):
///   GET /api/v1/trending
///   GET /api/v1/popular
///   GET /api/v1/search?q=...
///   GET /api/v1/search/suggestions?q=...
///   GET /api/v1/videos/{id}
///   GET /api/v1/channels/{id}/videos
struct InvidiousAPI {
    let baseURL: URL
    /// When true, ask Invidious to proxy stream URLs through itself (`local=1`),
    /// which avoids YouTube CDN 403s caused by IP mismatch.
    let proxyStreams: Bool

    private var session: URLSession { .shared }

    // MARK: - Feeds

    func trending() async throws -> [Video] {
        let items: [IVVideo] = try await get("/api/v1/trending")
        return items.map { $0.toVideo(baseURL: baseURL) }
    }

    func popular() async throws -> [Video] {
        let items: [IVVideo] = try await get("/api/v1/popular")
        return items.map { $0.toVideo(baseURL: baseURL) }
    }

    // MARK: - Search

    func search(_ query: String, page: Int = 1) async throws -> [Video] {
        let results: [IVSearchItem] = try await get(
            "/api/v1/search",
            query: [
                URLQueryItem(name: "q", value: query),
                URLQueryItem(name: "page", value: String(page)),
                URLQueryItem(name: "type", value: "video"),
            ]
        )
        return results.compactMap { $0.video?.toVideo(baseURL: baseURL) }
    }

    /// Searches for channels (used by parental controls to build the kids allowlist).
    func searchChannels(_ query: String) async throws -> [Channel] {
        let results: [IVChannelResult] = try await get(
            "/api/v1/search",
            query: [
                URLQueryItem(name: "q", value: query),
                URLQueryItem(name: "type", value: "channel"),
            ]
        )
        return results.compactMap { $0.toChannel(baseURL: baseURL) }
    }

    func suggestions(_ query: String) async throws -> [String] {
        guard !query.isEmpty else { return [] }
        let result: IVSuggestions = try await get(
            "/api/v1/search/suggestions",
            query: [URLQueryItem(name: "q", value: query)]
        )
        return result.suggestions
    }

    // MARK: - Video details + streams

    func videoDetails(id: String) async throws
        -> (video: Video, streams: [PlaybackStream], captions: [Caption], audioTracks: [AudioTrack]) {
        var query: [URLQueryItem] = []
        if proxyStreams { query.append(URLQueryItem(name: "local", value: "true")) }
        let details: IVVideoDetails = try await get("/api/v1/videos/\(id)", query: query)
        return (
            details.toVideo(baseURL: baseURL),
            details.toStreams(baseURL: baseURL),
            details.toCaptions(baseURL: baseURL),
            details.toAudioTracks(baseURL: baseURL)
        )
    }

    // MARK: - Channel

    func channelVideos(id: String) async throws -> [Video] {
        try await channelVideos(id: id, continuation: nil).videos
    }

    /// One page of a channel's uploads, plus the token for the next page.
    func channelVideos(id: String, continuation: String?) async throws -> ChannelVideosPage {
        var query: [URLQueryItem] = []
        if let continuation, !continuation.isEmpty {
            query.append(URLQueryItem(name: "continuation", value: continuation))
        }
        let page: IVChannelVideos = try await get("/api/v1/channels/\(id)/videos", query: query)
        return ChannelVideosPage(
            videos: page.videos.map { $0.toVideo(baseURL: baseURL) },
            continuation: page.continuation
        )
    }

    /// Searches inside a single channel. Used for kids profiles, where results must never
    /// leave the set of channels a parent approved.
    func channelSearch(channelID: String, query: String) async throws -> [Video] {
        let results: [IVSearchItem] = try await get(
            "/api/v1/channels/\(channelID)/search",
            query: [URLQueryItem(name: "q", value: query)]
        )
        return results.compactMap { $0.video?.toVideo(baseURL: baseURL) }
    }

    /// Fans a query out across several channels and merges the results.
    func search(_ query: String, withinChannels channelIDs: [String]) async throws -> [Video] {
        guard !channelIDs.isEmpty else { return [] }
        var merged: [Video] = []
        var seen = Set<String>()
        try await withThrowingTaskGroup(of: [Video].self) { group in
            for id in channelIDs {
                group.addTask { (try? await channelSearch(channelID: id, query: query)) ?? [] }
            }
            for try await videos in group {
                for video in videos where seen.insert(video.id).inserted {
                    merged.append(video)
                }
            }
        }
        return merged
    }

    // MARK: - Transport

    private func get<T: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> T {
        guard var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false) else {
            throw APIError.badURL
        }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw APIError.badURL }

        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw APIError.noResponse }
        guard (200 ..< 300).contains(http.statusCode) else {
            throw APIError.http(status: http.statusCode)
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw APIError.decoding(error)
        }
    }

    enum APIError: LocalizedError {
        case badURL
        case noResponse
        case http(status: Int)
        case decoding(Error)

        var errorDescription: String? {
            switch self {
            case .badURL: return "Invalid server URL."
            case .noResponse: return "No response from server."
            case let .http(status): return "Server returned status \(status)."
            case let .decoding(error): return "Could not read server response: \(error.localizedDescription)"
            }
        }
    }
}

/// A page of channel uploads.
struct ChannelVideosPage {
    let videos: [Video]
    let continuation: String?
}

extension Array where Element == Video {
    /// SwiftUI's `ForEach` misbehaves badly on duplicate ids — on tvOS focus jumps around the
    /// grid. Invidious can repeat a video across pages, so always de-duplicate before display.
    func deduplicatedByID() -> [Video] {
        var seen = Set<String>()
        return filter { seen.insert($0.id).inserted }
    }
}

extension Error {
    /// True when a request was cancelled (view dismissed, task replaced). These are not real
    /// failures and must never be shown to the user as "can't play" / "couldn't load".
    var isCancellation: Bool {
        if self is CancellationError { return true }
        if let urlError = self as? URLError, urlError.code == .cancelled { return true }
        return false
    }
}

// MARK: - Raw Invidious JSON models

private struct IVThumbnail: Decodable {
    let url: String
    let width: Int?
    let height: Int?

    func resolved(baseURL: URL) -> URL? {
        if url.hasPrefix("//") { return URL(string: "https:" + url) }
        if url.hasPrefix("/") { return URL(string: url, relativeTo: baseURL)?.absoluteURL }
        return URL(string: url)
    }
}

private extension Array where Element == IVThumbnail {
    /// The smallest thumbnail that still covers how large a card actually draws.
    ///
    /// Taking the largest meant every card fetched maxres (1280x720) to display it at ~265pt:
    /// several times the bytes over the wire and several times the decode and memory cost, for
    /// detail that is never visible on screen.
    func bestVideoThumbnail(baseURL: URL) -> URL? {
        let byWidth = self.sorted { ($0.width ?? 0) < ($1.width ?? 0) }
        let adequate = byWidth.first { ($0.width ?? 0) >= 640 }
        return (adequate ?? byWidth.last)?.resolved(baseURL: baseURL)
    }

    func firstResolved(baseURL: URL) -> URL? {
        first?.resolved(baseURL: baseURL)
    }
}

private struct IVVideo: Decodable {
    let videoId: String
    let title: String
    let author: String
    let authorId: String
    let lengthSeconds: Int?
    let viewCount: Int?
    let publishedText: String?
    let description: String?
    let videoThumbnails: [IVThumbnail]?
    let liveNow: Bool?

    func toVideo(baseURL: URL) -> Video {
        Video(
            id: videoId,
            title: title,
            author: author,
            authorID: authorId,
            lengthSeconds: lengthSeconds ?? 0,
            viewCount: viewCount,
            publishedText: publishedText,
            description: description,
            thumbnailURL: videoThumbnails?.bestVideoThumbnail(baseURL: baseURL),
            isLive: liveNow ?? false
        )
    }
}

private struct IVVideoDetails: Decodable {
    let videoId: String
    let title: String
    let author: String
    let authorId: String
    let authorThumbnails: [IVThumbnail]?
    let subCountText: String?
    let lengthSeconds: Int?
    let viewCount: Int?
    let likeCount: Int?
    let publishedText: String?
    let description: String?
    let videoThumbnails: [IVThumbnail]?
    let liveNow: Bool?
    let hlsUrl: String?
    let dashUrl: String?
    let formatStreams: [IVFormatStream]?
    let adaptiveFormats: [IVAdaptiveFormat]?
    let captions: [IVCaption]?
    let recommendedVideos: [IVVideo]?

    func toCaptions(baseURL: URL) -> [Caption] {
        (captions ?? []).compactMap { c in
            guard let url = Self.resolveURL(c.url, baseURL: baseURL) else { return nil }
            return Caption(label: c.label, languageCode: c.languageCode ?? "", url: url)
        }
    }

    func toVideo(baseURL: URL) -> Video {
        var v = Video(
            id: videoId,
            title: title,
            author: author,
            authorID: authorId,
            lengthSeconds: lengthSeconds ?? 0,
            viewCount: viewCount,
            publishedText: publishedText,
            description: description,
            thumbnailURL: videoThumbnails?.bestVideoThumbnail(baseURL: baseURL),
            isLive: liveNow ?? false,
            authorThumbnailURL: authorThumbnails?.firstResolved(baseURL: baseURL),
            subCountText: subCountText,
            likeCount: likeCount
        )
        v.related = recommendedVideos?.prefix(12).map { $0.toVideo(baseURL: baseURL) } ?? []
        return v
    }

    func toStreams(baseURL: URL) -> [PlaybackStream] {
        var streams: [PlaybackStream] = []

        // Live streams: HLS is adaptive and plays natively on tvOS.
        if let hlsUrl, let url = Self.resolveURL(hlsUrl, baseURL: baseURL) {
            streams.append(PlaybackStream(url: url, kind: .hls, height: nil, container: "hls"))
        }

        // Adaptive (DASH) — separate video-only + AAC audio, combined at playback time by mpv.
        // We surface every video codec (H.264 / VP9 / AV1) and frame rate so the quality menu
        // can show full detail, mirroring Yattee.
        let adaptive = adaptiveFormats ?? []
        if let audioURL = Self.bestAudioURL(adaptive, baseURL: baseURL) {
            for f in adaptive where f.isVideo {
                guard let urlString = f.url,
                      let videoURL = Self.resolveURL(urlString, baseURL: baseURL),
                      let height = f.heightValue else { continue }
                streams.append(PlaybackStream(
                    url: videoURL,
                    audioURL: audioURL,
                    kind: .adaptive,
                    height: height,
                    container: f.isWebM ? "webm" : "mp4",
                    videoCodec: f.codecFamily,
                    fps: f.fps
                ))
            }
        }

        // Combined audio+video progressive streams (typically ≤720p) — the safe fallback.
        for f in formatStreams ?? [] {
            guard let urlString = f.url, let url = Self.resolveURL(urlString, baseURL: baseURL) else { continue }
            let height = f.resolution.flatMap { Int($0.replacingOccurrences(of: "p", with: "")) }
            streams.append(PlaybackStream(
                url: url,
                kind: .progressive,
                height: height,
                container: f.container ?? "mp4"
            ))
        }
        return streams
    }

    /// Highest-bitrate AAC (mp4a) audio-only track, resolved to an absolute URL.
    private static func bestAudioURL(_ formats: [IVAdaptiveFormat], baseURL: URL) -> URL? {
        let audio = formats
            .filter { $0.isAACAudio }
            .sorted { ($0.bitrateValue) > ($1.bitrateValue) }
        guard let urlString = audio.first?.url else { return nil }
        return resolveURL(urlString, baseURL: baseURL)
    }

    /// One entry per audio language, keeping the highest bitrate of each.
    /// The original track sorts first so it can be the default.
    func toAudioTracks(baseURL: URL) -> [AudioTrack] {
        let aac = (adaptiveFormats ?? []).filter(\.isAACAudio)
        var best: [String: AudioTrack] = [:]
        for format in aac {
            guard let urlString = format.url,
                  let url = Self.resolveURL(urlString, baseURL: baseURL) else { continue }
            let info = format.audioInfo
            let track = AudioTrack(
                url: url,
                languageCode: info.language,
                displayName: info.name,
                isOriginal: info.isOriginal,
                bitrate: format.bitrateValue
            )
            let key = info.language.isEmpty ? "default" : info.language
            if let existing = best[key], existing.bitrate >= track.bitrate { continue }
            best[key] = track
        }
        return best.values.sorted {
            if $0.isOriginal != $1.isOriginal { return $0.isOriginal }
            return $0.displayName < $1.displayName
        }
    }

    /// Resolves a stream URL. With `local=true`, Invidious returns proxied paths that may be
    /// relative (`/videoplayback?...`); these must be resolved against the instance base URL.
    static func resolveURL(_ string: String, baseURL: URL) -> URL? {
        if string.hasPrefix("//") { return URL(string: "https:" + string) }
        if string.hasPrefix("/") { return URL(string: string, relativeTo: baseURL)?.absoluteURL }
        return URL(string: string)
    }
}

private struct IVFormatStream: Decodable {
    let url: String?
    let container: String?
    let resolution: String?
}

/// A channel result from `/api/v1/search?type=channel`.
private struct IVChannelResult: Decodable {
    let author: String?
    let authorId: String?
    let authorThumbnails: [IVThumbnail]?
    let subCount: Int?

    func toChannel(baseURL: URL) -> Channel? {
        guard let authorId, let author, !authorId.isEmpty else { return nil }
        return Channel(
            id: authorId,
            name: author,
            thumbnailURL: authorThumbnails?.bestVideoThumbnail(baseURL: baseURL),
            subCountText: subCount.map { Video.abbreviate($0) + " subscribers" }
        )
    }
}

private struct IVCaption: Decodable {
    let label: String
    let languageCode: String?
    let url: String
}

private struct IVAudioTrack: Decodable {
    let id: String?
    let displayName: String?
    let audioIsDefault: Bool?
}

private struct IVAdaptiveFormat: Decodable {
    let url: String?
    let type: String?          // e.g. video/mp4; codecs="avc1.640028"
    let resolution: String?    // e.g. "1080p"
    let bitrate: String?
    let fps: Int?
    let encoding: String?      // "h264" | "vp9" | "av01" (Invidious-provided)
    let audioTrack: IVAudioTrack?

    /// Language / track info for audio streams. YouTube puts it in the URL's `xtags`
    /// (`acont=original:lang=en-US`), with `audioTrack` as a fallback.
    var audioInfo: (language: String, name: String, isOriginal: Bool) {
        let tags = Self.xtags(from: url ?? "")
        let language = tags["lang"] ?? ""
        let contentType = tags["acont"]
        let isOriginal = contentType == "original" || audioTrack?.audioIsDefault == true
        let name = audioTrack?.displayName
            ?? AudioTrack.name(languageCode: language, contentType: contentType)
        return (language, name, isOriginal)
    }

    /// Parses `xtags=acont=original:drc=1:lang=en-US` out of a stream URL.
    private static func xtags(from urlString: String) -> [String: String] {
        guard let range = urlString.range(of: "xtags=") else { return [:] }
        let start = range.upperBound
        let end = urlString[start...].firstIndex(of: "&") ?? urlString.endIndex
        guard let decoded = String(urlString[start ..< end]).removingPercentEncoding else { return [:] }
        return decoded.split(separator: ":").reduce(into: [:]) { result, pair in
            let parts = pair.split(separator: "=", maxSplits: 1)
            if parts.count == 2 { result[String(parts[0])] = String(parts[1]) }
        }
    }

    var isVideo: Bool { type?.hasPrefix("video/") == true }
    var isWebM: Bool { type?.contains("webm") == true }

    var isAACAudio: Bool {
        guard let type else { return false }
        return type.contains("audio/mp4") || type.contains("mp4a")
    }

    /// Codec family, from Invidious `encoding` or parsed from the mime type.
    var codecFamily: String? {
        if let encoding { return encoding }
        guard let type else { return nil }
        if type.contains("avc1") { return "h264" }
        if type.contains("vp9") || type.contains("vp09") { return "vp9" }
        if type.contains("av01") { return "av01" }
        return nil
    }

    var heightValue: Int? {
        resolution.flatMap { Int($0.replacingOccurrences(of: "p", with: "")) }
    }

    var bitrateValue: Int {
        bitrate.flatMap { Int($0) } ?? 0
    }
}

private struct IVChannelVideos: Decodable {
    let videos: [IVVideo]
    let continuation: String?
}

/// Search returns a heterogeneous array (videos, channels, playlists). We only keep videos.
private struct IVSearchItem: Decodable {
    let type: String?
    let video: IVVideo?

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decodeIfPresent(String.self, forKey: .type)
        self.type = type
        if type == "video" || type == nil {
            self.video = try? IVVideo(from: decoder)
        } else {
            self.video = nil
        }
    }

    private enum CodingKeys: String, CodingKey { case type }
}

private struct IVSuggestions: Decodable {
    let suggestions: [String]
}
