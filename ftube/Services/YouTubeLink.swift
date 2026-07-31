import Foundation

/// Pulls a YouTube video id out of whatever the user pasted.
///
/// People paste all sorts of things — a watch URL with tracking junk on the end, a youtu.be
/// short link, a Shorts link, a link copied from an Invidious instance, or just the bare id.
/// All of them resolve to the same 11-character id, which is the only part fTube needs.
enum YouTubeLink {

    /// YouTube ids are exactly 11 characters of URL-safe base64.
    private static let idLength = 11
    private static let idCharacters = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
    )

    /// Path prefixes that carry the id as the next path component (`/shorts/ID`, `/embed/ID`, …).
    private static let idBearingPaths = ["shorts", "embed", "live", "v", "watch"]

    /// Returns the video id in `text`, or nil if there isn't one.
    static func videoID(from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // A bare id, pasted on its own.
        if isValidID(trimmed) { return trimmed }

        // Tolerate a missing scheme ("youtu.be/xyz"), which URLComponents won't parse as a host.
        let candidate = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let components = URLComponents(string: candidate) else { return nil }

        // ?v=ID — the classic watch URL, and what Invidious uses too.
        if let v = components.queryItems?.first(where: { $0.name == "v" })?.value, isValidID(v) {
            return v
        }

        let segments = components.path.split(separator: "/").map(String.init)

        // youtu.be/ID — the id is the whole path.
        if let host = components.host, host.hasSuffix("youtu.be"),
           let first = segments.first, isValidID(first) {
            return first
        }

        // /shorts/ID, /embed/ID, /live/ID …
        for (index, segment) in segments.enumerated()
        where idBearingPaths.contains(segment.lowercased()) {
            let next = segments.indices.contains(index + 1) ? segments[index + 1] : nil
            if let next, isValidID(next) { return next }
        }

        // Last resort: some share links bury the id in a redirect parameter.
        if let embedded = components.queryItems?.compactMap({ $0.value }).first(where: isValidID) {
            return embedded
        }

        return nil
    }

    /// Optional start offset, from `?t=90`, `?t=1m30s` or `?start=90`.
    static func startSeconds(from text: String) -> Int? {
        let candidate = text.contains("://") ? text : "https://\(text)"
        guard let items = URLComponents(string: candidate)?.queryItems else { return nil }
        guard let raw = items.first(where: { $0.name == "t" || $0.name == "start" })?.value else {
            return nil
        }
        if let plain = Int(raw) { return plain }

        // "1h2m3s" / "90s" — accumulate each number as its unit falls due.
        var total = 0, digits = ""
        for character in raw.lowercased() {
            if character.isNumber {
                digits.append(character)
                continue
            }
            let value = Int(digits) ?? 0
            switch character {
            case "h": total += value * 3600
            case "m": total += value * 60
            case "s": total += value
            default: break
            }
            digits = ""
        }
        if let trailing = Int(digits) { total += trailing }  // "90" with no unit
        return total > 0 ? total : nil
    }

    static func isValidID(_ string: String) -> Bool {
        string.count == idLength
            && string.unicodeScalars.allSatisfy(idCharacters.contains)
    }
}
