import Foundation
import CryptoKit

/// Segment categories SponsorBlock reports.
enum SponsorCategory: String, CaseIterable, Codable {
    case sponsor
    case selfpromo
    case interaction
    case intro
    case outro
    case preview
    case musicOfftopic = "music_offtopic"
    case filler

    var title: String {
        switch self {
        case .sponsor: return "Sponsor"
        case .selfpromo: return "Self-promotion"
        case .interaction: return "Subscribe reminders"
        case .intro: return "Intros"
        case .outro: return "Outros / endcards"
        case .preview: return "Recaps & previews"
        case .musicOfftopic: return "Non-music sections"
        case .filler: return "Filler / tangents"
        }
    }

    var detail: String {
        switch self {
        case .sponsor: return "Paid promotion or a paid mention."
        case .selfpromo: return "The creator promoting themselves or their merch."
        case .interaction: return "“Like and subscribe” reminders."
        case .intro: return "Title cards and intro animations."
        case .outro: return "Credits and end screens."
        case .preview: return "Recaps of earlier content, or previews of what's coming."
        case .musicOfftopic: return "Non-music parts of music videos."
        case .filler: return "Tangents and jokes that aren't needed."
        }
    }

    /// Sensible defaults: the promotional stuff, not creative content.
    var skippedByDefault: Bool {
        switch self {
        case .sponsor, .selfpromo, .interaction, .musicOfftopic: return true
        case .intro, .outro, .preview, .filler: return false
        }
    }
}

/// A stretch of video to skip.
struct SponsorSegment: Identifiable, Equatable {
    let id: String
    let category: SponsorCategory
    let start: Double
    let end: Double

    func contains(_ time: Double) -> Bool {
        time >= start && time < end - 0.25
    }
}

/// Client for [SponsorBlock](https://sponsor.ajay.app).
///
/// Uses the privacy-preserving hash-prefix endpoint: we send only the first four hex characters
/// of SHA-256(videoID), so the server is told a bucket of ~thousands of videos rather than the
/// one being watched. The full list for that prefix comes back and we filter locally.
struct SponsorBlockAPI {
    static let baseURL = URL(string: "https://sponsor.ajay.app")!

    static func segments(videoID: String, categories: Set<SponsorCategory>) async throws -> [SponsorSegment] {
        guard !categories.isEmpty else { return [] }

        let digest = SHA256.hash(data: Data(videoID.utf8))
        let prefix = digest.map { String(format: "%02x", $0) }.joined().prefix(4)

        let categoryList = categories.map(\.rawValue).sorted()
        let categoriesJSON = String(data: try JSONEncoder().encode(categoryList), encoding: .utf8) ?? "[]"

        var components = URLComponents(
            url: baseURL.appendingPathComponent("/api/skipSegments/\(prefix)"),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [
            URLQueryItem(name: "categories", value: categoriesJSON),
            URLQueryItem(name: "actionTypes", value: "[\"skip\"]"),
        ]
        guard let url = components.url else { return [] }

        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await URLSession.shared.data(for: request)
        // 404 simply means nobody has submitted segments for this bucket.
        if let http = response as? HTTPURLResponse, http.statusCode == 404 { return [] }

        let buckets = try JSONDecoder().decode([SBBucket].self, from: data)
        let mine = buckets.first { $0.videoID == videoID }
        return (mine?.segments ?? []).compactMap { raw in
            guard raw.actionType == "skip",
                  raw.segment.count == 2,
                  let category = SponsorCategory(rawValue: raw.category),
                  categories.contains(category),
                  raw.segment[1] > raw.segment[0] else { return nil }
            return SponsorSegment(id: raw.UUID, category: category,
                                  start: raw.segment[0], end: raw.segment[1])
        }
        .sorted { $0.start < $1.start }
    }

    // MARK: - Wire format

    private struct SBBucket: Decodable {
        let videoID: String
        let segments: [SBSegment]
    }

    private struct SBSegment: Decodable {
        let UUID: String
        let category: String
        let actionType: String
        let segment: [Double]
    }
}
