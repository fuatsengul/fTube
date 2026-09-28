import Foundation

/// Search client for a local [Prowlarr](https://prowlarr.com) instance.
///
/// Deliberately indexer-agnostic: it asks Prowlarr what's configured and searches across that,
/// rather than knowing about any particular site. Whatever you point Prowlarr at is what this
/// returns, and adding or removing an indexer there needs no change here.
struct ProwlarrAPI {
    let baseURL: URL
    let apiKey: String

    init?(urlString: String, apiKey: String) {
        guard !apiKey.isEmpty, let url = ServerURL.parse(urlString) else { return nil }
        self.baseURL = url
        self.apiKey = apiKey
    }

    /// Indexers Prowlarr currently has enabled, for display in Options.
    func indexers() async throws -> [String] {
        let items: [IndexerDTO] = try await get("/api/v1/indexer", query: [])
        return items.filter { $0.enable ?? true }.map(\.name)
    }

    /// Newznab's category scheme, which both configured indexers advertise.
    enum Category {
        static let movies = 2000
        static let tv = 5000
        static let adult = 6000

        /// What a video search asks for.
        static let video = [movies, tv]

        /// Categories are returned as 4- and 6-digit ids, where 2040 and 100207 both sit under
        /// Movies. Only the top-level band is meaningful for filtering.
        static func band(_ id: Int) -> Int { (id / 1000) * 1000 }
    }

    /// Searches every configured indexer for video, excluding adult categories.
    ///
    /// Asked for by category rather than filtered after the fact, so unwanted results don't
    /// take up the result budget — then checked again on the way back, because indexers are
    /// inconsistent about honouring the request.
    func search(_ query: String,
                categories: [Int] = Category.video,
                limit: Int = 100) async throws -> [TorrentRelease] {
        var items = [URLQueryItem(name: "query", value: query),
                     URLQueryItem(name: "type", value: "search"),
                     URLQueryItem(name: "limit", value: String(limit))]
        for category in categories {
            items.append(URLQueryItem(name: "categories", value: String(category)))
        }
        let results: [ReleaseDTO] = try await get("/api/v1/search", query: items)
        let wanted = Set(categories)
        return results.compactMap { $0.toRelease() }
            // Torrents only — a Usenet result has nothing we can stream.
            .filter { !$0.magnet.isEmpty }
            .filter { release in
                let bands = Set(release.categoryIDs.map(Category.band))
                // Drop adult outright; otherwise keep anything in a requested band, and keep
                // untagged results rather than discarding good releases on missing metadata.
                if bands.contains(Category.adult) { return false }
                return bands.isEmpty || !bands.isDisjoint(with: wanted)
            }
            // Best-seeded first: seeders decide whether a stream keeps up at all.
            .sorted { $0.seeders > $1.seeders }
    }

    // MARK: - Transport

    private func get<T: Decodable>(_ path: String, query: [URLQueryItem]) async throws -> T {
        guard var components = URLComponents(url: baseURL.appendingPathComponent(path),
                                             resolvingAgainstBaseURL: false) else {
            throw URLError(.badURL)
        }
        components.queryItems = query.isEmpty ? nil : query
        guard let url = components.url else { throw URLError(.badURL) }

        var request = URLRequest(url: url)
        // Searching fans out to every indexer, and public ones are often slow.
        request.timeoutInterval = 60
        request.setValue(apiKey, forHTTPHeaderField: "X-Api-Key")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200 ..< 300).contains(http.statusCode) {
            throw ProwlarrError.http(http.statusCode)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    enum ProwlarrError: LocalizedError {
        case http(Int)

        var errorDescription: String? {
            switch self {
            case let .http(code) where code == 401:
                return "Prowlarr rejected the API key."
            case let .http(code):
                return "Prowlarr returned HTTP \(code)."
            }
        }
    }

    // MARK: - Wire format

    private struct IndexerDTO: Decodable {
        let name: String
        let enable: Bool?
    }

    private struct CategoryDTO: Decodable {
        let id: Int?
    }

    private struct ReleaseDTO: Decodable {
        let title: String?
        let indexer: String?
        let size: Int64?
        let seeders: Int?
        let leechers: Int?
        let guid: String?
        let magnetUrl: String?
        let infoHash: String?
        let publishDate: String?
        let categories: [CategoryDTO]?

        func toRelease() -> TorrentRelease? {
            guard let title else { return nil }
            guard let magnet = resolvedMagnet() else { return nil }
            return TorrentRelease(
                id: infoHash ?? guid ?? title,
                title: title,
                indexer: indexer ?? "Unknown",
                sizeBytes: size ?? 0,
                seeders: seeders ?? 0,
                leechers: leechers ?? 0,
                magnet: magnet,
                publishedAt: publishDate.flatMap(ISO8601DateFormatter().date(from:)),
                categoryIDs: (categories ?? []).compactMap(\.id)
            )
        }

        /// Indexers disagree about where the magnet lives. `guid` is often the magnet itself;
        /// otherwise build one from the info hash, which TorrServer can resolve using its own
        /// tracker list. A Prowlarr `magnetUrl` redirect is the last resort.
        private func resolvedMagnet() -> String? {
            if let guid, guid.hasPrefix("magnet:") { return guid }
            if let infoHash, !infoHash.isEmpty {
                let name = title?.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                return "magnet:?xt=urn:btih:\(infoHash)&dn=\(name)"
            }
            if let magnetUrl, magnetUrl.hasPrefix("magnet:") { return magnetUrl }
            return nil
        }
    }
}
