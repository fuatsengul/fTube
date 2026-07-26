import Foundation

/// A YouTube video as surfaced through an Invidious instance.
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
        related: [Video] = []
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
