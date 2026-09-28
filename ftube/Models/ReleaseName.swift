import Foundation

/// Turns a scene release name into something readable.
///
/// `Show.Name.S03E07.1080p.WEB-DL.x264-GROUP` is mostly technical metadata, which the UI already
/// shows as separate badges. Cutting it at the first such token leaves the part a person
/// actually reads, and makes it short enough to sit beside a status line.
enum ReleaseName {
    /// Tokens that mark the end of the human-readable part of a release name.
    private static let technicalTokens: Set<String> = [
        "1080p", "720p", "2160p", "480p", "360p", "4k", "uhd", "hd",
        "bluray", "blu-ray", "brrip", "bdrip", "bdremux", "remux", "web", "webrip",
        "web-dl", "webdl", "hdtv", "dvdrip", "dvdscr", "cam", "ts", "telesync",
        "x264", "x265", "h264", "h265", "h", "hevc", "avc", "xvid", "divx", "av1",
        "aac", "ac3", "eac3", "dts", "dd", "ddp", "ddp5", "dd5", "truehd", "atmos", "flac",
        "10bit", "8bit", "hdr", "hdr10", "dv", "sdr", "proper", "repack", "extended",
        "internal", "limited", "unrated", "multi", "dual", "dubbed", "subbed",
    ]

    /// Splits a release name into a searchable title and its year.
    ///
    /// The year is what separates a remake from the original, so it's worth pulling out rather
    /// than leaving in the query string where it reads as part of the title.
    static func titleAndYear(_ raw: String) -> (title: String, year: Int?) {
        let cleaned = display(raw)
        let words = cleaned.split(separator: " ").map(String.init)
        // Films are released between the dawn of cinema and a little ahead of now.
        let thisYear = Calendar.current.component(.year, from: Date())
        for (index, word) in words.enumerated().reversed() {
            let bare = word.trimmingCharacters(in: CharacterSet(charactersIn: "()[]"))
            if let year = Int(bare), (1900 ... thisYear + 1).contains(year) {
                var remaining = Array(words[..<index])
                // Some names repeat the year ("Interstellar.2014.2014"); drop the duplicate so
                // it doesn't end up inside the search title.
                while let last = remaining.last, Int(last) == year { remaining.removeLast() }
                let title = remaining.joined(separator: " ")
                return (title.isEmpty ? cleaned : title, year)
            }
        }
        return (cleaned, nil)
    }

    /// The release group, which scene names put after the final dash.
    static func group(_ raw: String) -> String? {
        let name = (raw as NSString).deletingPathExtension
        guard let dash = name.lastIndex(of: "-") else { return nil }
        let candidate = String(name[name.index(after: dash)...])
            .trimmingCharacters(in: .whitespaces)
        // Guard against hyphenated titles: a group tag is short and has no spaces.
        guard !candidate.isEmpty, candidate.count <= 20, !candidate.contains(" ") else { return nil }
        return candidate
    }

    static func display(_ raw: String, maxWords: Int = 9) -> String {
        let spaced = raw
            .replacingOccurrences(of: ".", with: " ")
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "+", with: " ")

        var kept: [String] = []
        for word in spaced.split(separator: " ") {
            let bare = word
                .trimmingCharacters(in: CharacterSet(charactersIn: "[](){}-"))
                .lowercased()
            if bare.isEmpty { continue }
            // Stop at the first technical token, or at a resolution-like "1080i" form.
            if technicalTokens.contains(bare) || bare.range(of: "^\\d{3,4}[pi]$", options: .regularExpression) != nil {
                break
            }
            kept.append(String(word))
            if kept.count >= maxWords { break }
        }

        let cleaned = kept.joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: " -"))
        // Never return nothing: some names are entirely tokens we'd have cut.
        return cleaned.isEmpty ? raw : cleaned
    }
}
