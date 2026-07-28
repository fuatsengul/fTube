import Foundation

/// A selectable audio track — YouTube exposes the original plus dubbed/auto-dubbed languages.
struct AudioTrack: Identifiable, Hashable {
    var id: URL { url }
    let url: URL
    /// BCP-47-ish code from the stream, e.g. "en-US". Empty when the server doesn't say.
    let languageCode: String
    /// "English (Original)", "German (Auto-dubbed)", …
    let displayName: String
    let isOriginal: Bool
    let bitrate: Int

    /// Human name for a language code, with a suffix describing how it was produced.
    static func name(languageCode: String, contentType: String?) -> String {
        let locale = Locale(identifier: "en")
        let language: String
        if !languageCode.isEmpty,
           let full = locale.localizedString(forIdentifier: languageCode) ?? locale
               .localizedString(forLanguageCode: String(languageCode.split(separator: "-").first ?? "")) {
            language = full
        } else {
            language = languageCode.isEmpty ? "Default" : languageCode
        }
        switch contentType {
        case "original": return "\(language) (Original)"
        case "dubbed-auto": return "\(language) (Auto-dubbed)"
        case "dubbed": return "\(language) (Dubbed)"
        default: return language
        }
    }
}

/// A playable stream resolved from an Invidious video response.
struct PlaybackStream: Identifiable, Hashable {
    var id: URL { url }
    /// Video (or, for progressive/HLS, the complete) stream URL.
    let url: URL
    /// Separate audio track URL — present only for `.adaptive` streams (Yattee-style
    /// DASH: video-only + audio-only combined at playback time via AVMutableComposition).
    let audioURL: URL?
    let kind: Kind
    /// Vertical resolution in pixels (e.g. 1080). nil for adaptive manifests.
    let height: Int?
    let container: String
    /// Video codec family for adaptive streams: "h264", "vp9", "av01".
    var videoCodec: String?
    var fps: Int?

    enum Kind: String {
        case hls          // adaptive m3u8 (livestreams)
        case adaptive     // separate video + audio, combined by the player
        case progressive  // combined audio+video mp4 (typically ≤720p)
    }

    init(url: URL, audioURL: URL? = nil, kind: Kind, height: Int?, container: String, videoCodec: String? = nil, fps: Int? = nil) {
        self.url = url
        self.audioURL = audioURL
        self.kind = kind
        self.height = height
        self.container = container
        self.videoCodec = videoCodec
        self.fps = fps
    }

    /// Human codec name, e.g. "H.264", "VP9", "AV1".
    var codecName: String? {
        switch videoCodec {
        case "h264": return "H.264"
        case "vp9": return "VP9"
        case let c? where c.hasPrefix("av01") || c == "av1": return "AV1"
        default: return videoCodec
        }
    }

    var qualityLabel: String {
        switch kind {
        case .hls: return "Auto (HLS)"
        case .adaptive:
            if let height { return "\(height)p" }
            return "Adaptive"
        case .progressive:
            if let height { return "\(height)p" }
            return container.uppercased()
        }
    }
}
