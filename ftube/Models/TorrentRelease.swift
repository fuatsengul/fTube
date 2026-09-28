import Foundation

/// A search result from an indexer, before anything has been downloaded.
///
/// Release names are the only metadata public indexers reliably give us, so quality and codec
/// are parsed out of the title. That parsing matters on this hardware: the Apple TV HD has no
/// hardware HEVC decode, so knowing the codec up front is what lets us warn or transcode.
struct TorrentRelease: Identifiable, Hashable {
    let id: String
    let title: String
    let indexer: String
    let sizeBytes: Int64
    let seeders: Int
    let leechers: Int
    /// A magnet link, or whatever the indexer gave us to resolve one.
    let magnet: String
    let publishedAt: Date?
    /// Newznab category ids, used to keep the results to video and drop adult content.
    var categoryIDs: [Int] = []

    // MARK: Parsed from the release name

    var quality: Quality { Quality(releaseName: title) }
    var codec: Codec { Codec(releaseName: title) }

    enum Quality: String {
        case uhd = "2160p", hd1080 = "1080p", hd720 = "720p", sd = "SD"

        init(releaseName: String) {
            let name = releaseName.lowercased()
            if name.contains("2160p") || name.contains("4k") || name.contains("uhd") { self = .uhd }
            else if name.contains("1080") { self = .hd1080 }
            else if name.contains("720") { self = .hd720 }
            else { self = .sd }
        }

        /// The Apple TV HD tops out at 1080p; 4K sources only waste bandwidth.
        var exceedsDisplay: Bool { self == .uhd }
    }

    enum Codec: String {
        case h264 = "H.264", hevc = "HEVC", av1 = "AV1", mpeg4 = "MPEG-4", other = "—"

        init(releaseName: String) {
            let name = releaseName.lowercased().replacingOccurrences(of: " ", with: ".")
            if name.contains("x265") || name.contains("h265") || name.contains("h.265") || name.contains("hevc") {
                self = .hevc
            } else if name.contains("av1") {
                self = .av1
            } else if name.contains("x264") || name.contains("h264") || name.contains("h.264")
                        || name.contains("avc") {
                self = .h264
            } else if name.contains("xvid") || name.contains("divx") {
                self = .mpeg4
            } else {
                self = .other
            }
        }

        /// True when the A8 can hardware-decode it. HEVC decode arrived with A9 and AV1 much
        /// later; the older MPEG-4 codecs predate both and decode fine.
        var playsDirectly: Bool { self == .h264 || self == .mpeg4 }
    }

    // MARK: Display

    var sizeText: String {
        ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
    }

    /// Seeders are the single best predictor of whether a stream will actually keep up.
    var healthText: String { "\(seeders)↑ \(leechers)↓" }

    var isHealthy: Bool { seeders >= 3 }
}

/// One file inside a torrent — what you actually pick when a release is a season pack.
struct TorrentFile: Identifiable, Hashable {
    let id: Int
    let path: String
    let lengthBytes: Int64

    /// Last path component, which is what's worth showing.
    var name: String { (path as NSString).lastPathComponent }

    var sizeText: String {
        ByteCountFormatter.string(fromByteCount: lengthBytes, countStyle: .file)
    }

    private static let videoExtensions: Set<String> = [
        "mkv", "mp4", "avi", "m4v", "mov", "ts", "webm", "wmv", "flv", "mpg", "mpeg",
    ]

    var isVideo: Bool {
        Self.videoExtensions.contains((path as NSString).pathExtension.lowercased())
    }

    /// Sample files and extras sit alongside the feature; they're never what you meant.
    var looksLikeSample: Bool {
        let name = name.lowercased()
        return name.contains("sample") || lengthBytes < 50 * 1024 * 1024
    }
}
