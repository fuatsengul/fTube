import Foundation

/// Turns what someone actually types on a TV remote into a usable URL.
///
/// `URL(string:)` is unforgiving here: "192.168.1.105:8090" parses with "192.168.1.105" as the
/// *scheme* and no host, so it silently fails. Typing a bare address is the normal case on a
/// remote, so assume http:// when no scheme is given.
enum ServerURL {
    static func parse(_ raw: String) -> URL? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "http://" + text }
        // Trailing slashes break appendingPathComponent joins later.
        while text.hasSuffix("/") { text.removeLast() }
        guard let url = URL(string: text), url.host != nil else { return nil }
        return url
    }
}
