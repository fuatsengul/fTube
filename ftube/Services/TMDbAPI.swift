import Foundation

/// Artwork lookup for torrent items, which arrive with nothing but a release name.
///
/// Backdrops are preferred over posters: the video cards are 16:9, and a 2:3 poster crops to
/// something unrecognisable in that frame. A poster is the fallback when no backdrop exists.
actor TMDbAPI {
    private let apiKey: String
    private static let base = URL(string: "https://api.themoviedb.org/3")!
    /// Sizes come from /configuration, but they're stable and this avoids a call per launch.
    private static let backdropBase = "https://image.tmdb.org/t/p/w780"
    private static let posterBase = "https://image.tmdb.org/t/p/w500"

    /// Cache keyed by the cleaned title, so a repeated lookup costs nothing. Misses are cached
    /// too — most failures are films TMDb simply doesn't have, and retrying every time is waste.
    private var cache: [String: URL?] = [:]

    init?(apiKey: String) {
        guard !apiKey.isEmpty else { return nil }
        self.apiKey = apiKey
    }

    /// Finds artwork for a release name, searching films then television.
    func artwork(forReleaseName raw: String) async -> URL? {
        let parsed = ReleaseName.titleAndYear(raw)
        let key = "\(parsed.title.lowercased())|\(parsed.year.map(String.init) ?? "")"
        if let cached = cache[key] { return cached }

        // `??` won't do here: its right side is an autoclosure, which can't be async.
        var found = await lookup(title: parsed.title, year: parsed.year, kind: "movie")
        if found == nil {
            found = await lookup(title: parsed.title, year: parsed.year, kind: "tv")
        }
        cache[key] = found
        return found
    }

    private func lookup(title: String, year: Int?, kind: String) async -> URL? {
        guard var components = URLComponents(
            url: Self.base.appendingPathComponent("search").appendingPathComponent(kind),
            resolvingAgainstBaseURL: false
        ) else { return nil }

        var items = [URLQueryItem(name: "api_key", value: apiKey),
                     URLQueryItem(name: "query", value: title),
                     URLQueryItem(name: "include_adult", value: "false")]
        if let year {
            // The parameter differs between the two endpoints.
            items.append(URLQueryItem(name: kind == "movie" ? "year" : "first_air_date_year",
                                      value: String(year)))
        }
        components.queryItems = items
        guard let url = components.url else { return nil }

        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let decoded = try? JSONDecoder().decode(SearchResponse.self, from: data),
              let best = decoded.results.first else { return nil }

        if let backdrop = best.backdrop_path {
            return URL(string: Self.backdropBase + backdrop)
        }
        if let poster = best.poster_path {
            return URL(string: Self.posterBase + poster)
        }
        return nil
    }

    private struct SearchResponse: Decodable {
        struct Result: Decodable {
            let backdrop_path: String?
            let poster_path: String?
        }
        let results: [Result]
    }
}
