import Foundation

/// A torrent-backed item's identity and playback details.
///
/// Carried on `Video` so history, favourites, resume and the card UI work for torrents without
/// a parallel type — twelve files consume `Video` directly, including the UIKit collection
/// views that exist for the A8's sake.
struct TorrentRef: Codable, Hashable {
    /// The magnet, not just the hash: TorrServer needs it to re-add the torrent after a
    /// restart, so without it a history entry can't be replayed at all.
    let magnet: String
    let infoHash: String
    let fileIndex: Int
    let fileName: String
    let fileSizeBytes: Int64
    /// The subtitle last used with this file, so replaying doesn't spend another download.
    var subtitleFileID: Int?
    var subtitleLanguage: String?
    /// A subtitle file someone added from the web page, kept by the sync server under this id.
    /// Wins over `subtitleFileID` when both are set.
    var subtitleUpload: String?
    /// Seconds the subtitle is shifted by (positive shows it later), as mpv's sub-delay.
    var subtitleDelay: Double?
    /// One of the file's own subtitle tracks, counting its subtitle tracks from 0 in file order.
    var subtitleTrack: Int?
    /// The file's audio track to play, counting its audio tracks from 0 in file order.
    var audioTrack: Int?

    var hasRememberedSubtitle: Bool { subtitleFileID != nil || subtitleUpload != nil || subtitleTrack != nil }

    /// Stable id for the library, distinct from any YouTube video id.
    var itemID: String { "torrent:\(infoHash):\(fileIndex)" }
}

/// A YouTube video as surfaced through an Invidious instance, or a torrent-backed item.
struct Video: Identifiable, Hashable, Codable {
    let id: String            // videoId
    var title: String
    var author: String
    var authorID: String
    var lengthSeconds: Int
    var viewCount: Int?
    var publishedText: String?
    var description: String?
    var thumbnailURL: URL?
    var isLive: Bool

    // Populated only when fetching full details.
    var authorThumbnailURL: URL?
    var subCountText: String?
    var likeCount: Int?
    var related: [Video] = []

    /// Set for torrent-backed items; `nil` means this came from YouTube.
    ///
    /// Anything that talks to Invidious must check this first — a torrent's id must never be
    /// sent to the YouTube side.
    var torrent: TorrentRef?

    var isTorrent: Bool { torrent != nil }

    init(
        id: String,
        title: String,
        author: String,
        authorID: String,
        lengthSeconds: Int,
        viewCount: Int? = nil,
        publishedText: String? = nil,
        description: String? = nil,
        thumbnailURL: URL? = nil,
        isLive: Bool = false,
        authorThumbnailURL: URL? = nil,
        subCountText: String? = nil,
        likeCount: Int? = nil,
        related: [Video] = [],
        torrent: TorrentRef? = nil
    ) {
        self.id = id
        self.title = title
        self.author = author
        self.authorID = authorID
        self.lengthSeconds = lengthSeconds
        self.viewCount = viewCount
        self.publishedText = publishedText
        self.description = description
        self.thumbnailURL = thumbnailURL
        self.isLive = isLive
        self.authorThumbnailURL = authorThumbnailURL
        self.subCountText = subCountText
        self.likeCount = likeCount
        self.related = related
        self.torrent = torrent
    }

    /// Builds a library item for a torrent file.
    static func forTorrent(_ ref: TorrentRef, title: String, durationSeconds: Int = 0,
                           thumbnailURL: URL? = nil) -> Video {
        Video(
            id: ref.itemID,
            title: title,
            // No channel concept here; the release group is the closest honest equivalent.
            author: ReleaseName.group(ref.fileName) ?? "Torrent",
            authorID: "",
            lengthSeconds: durationSeconds,
            thumbnailURL: thumbnailURL,
            torrent: ref
        )
    }

    /// A copy without the related-videos payload, to keep persisted data small.
    var strippingRelated: Video {
        var copy = self
        copy.related = []
        return copy
    }

    var durationText: String {
        guard lengthSeconds > 0 else { return isLive ? "LIVE" : "" }
        let h = lengthSeconds / 3600
        let m = (lengthSeconds % 3600) / 60
        let s = lengthSeconds % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }

    var viewCountText: String? {
        guard let viewCount, viewCount > 0 else { return nil }
        return Self.abbreviate(viewCount) + " views"
    }

    /// Published text, ignoring empty/placeholder values some instances return for trending.
    var publishedDisplay: String? {
        guard let publishedText,
              !publishedText.isEmpty,
              !publishedText.hasPrefix("0 second") else { return nil }
        return publishedText
    }

    static func abbreviate(_ n: Int) -> String {
        let num = Double(n)
        switch num {
        case 1_000_000_000...: return String(format: "%.1fB", num / 1_000_000_000)
        case 1_000_000...: return String(format: "%.1fM", num / 1_000_000)
        case 1_000...: return String(format: "%.1fK", num / 1_000)
        default: return "\(n)"
        }
    }
}

/// A YouTube channel.
struct Channel: Identifiable, Hashable, Codable {
    let id: String
    var name: String
    var thumbnailURL: URL?
    var subCountText: String?
}

/// A subtitle/caption track for a video.
struct Caption: Identifiable, Hashable {
    var id: String { label }
    let label: String
    let languageCode: String
    let url: URL
}
