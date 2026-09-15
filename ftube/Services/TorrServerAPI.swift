import Foundation

/// Client for [TorrServer](https://github.com/YouROK/TorrServer), which turns a magnet into an
/// ordinary HTTP stream with range support.
///
/// That HTTP endpoint is the whole reason this feature is small: mpv already plays a URL with
/// range requests, reads MKV and picks up embedded subtitle tracks, so playback needs nothing
/// new. TorrServer handles peer discovery, and re-prioritises pieces around a seek so scrubbing
/// works instead of stalling to the end of the file.
struct TorrServerAPI {
    let baseURL: URL

    init?(urlString: String) {
        let trimmed = urlString.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, let url = URL(string: trimmed), url.host != nil else { return nil }
        self.baseURL = url
    }

    /// Server version, used by Options to show whether it's reachable.
    func version() async throws -> String {
        let url = baseURL.appendingPathComponent("echo")
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        let (data, _) = try await URLSession.shared.data(for: request)
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Adds a magnet and waits for metadata, returning the files inside.
    ///
    /// Metadata arrives from peers, so the file list isn't available the moment a magnet is
    /// added — this polls until it appears rather than making the caller do it.
    func openTorrent(magnet: String, timeout: TimeInterval = 45) async throws -> Torrent {
        let added: TorrentDTO = try await post(["action": "add",
                                                "link": magnet,
                                                "save_to_db": false])
        guard let hash = added.hash, !hash.isEmpty else { throw TorrServerError.noMetadata }

        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if Task.isCancelled { throw CancellationError() }
            let torrent: TorrentDTO = try await post(["action": "get", "hash": hash])
            if let files = torrent.file_stats, !files.isEmpty {
                return Torrent(
                    hash: hash,
                    name: torrent.title ?? torrent.name ?? "Torrent",
                    files: files.map { TorrentFile(id: $0.id, path: $0.path, lengthBytes: $0.length) }
                )
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        throw TorrServerError.noMetadata
    }

    /// The playable HTTP URL for one file. mpv gets this directly.
    ///
    /// `play=true` tells TorrServer this is playback rather than a download, so it prioritises
    /// the pieces around the read head; the filename in the path is cosmetic but helps mpv pick
    /// a demuxer.
    func streamURL(hash: String, file: TorrentFile) -> URL? {
        let safeName = file.name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "video"
        guard var components = URLComponents(
            url: baseURL.appendingPathComponent("stream").appendingPathComponent(safeName),
            resolvingAgainstBaseURL: false
        ) else { return nil }
        components.queryItems = [
            URLQueryItem(name: "link", value: hash),
            URLQueryItem(name: "index", value: String(file.id)),
            URLQueryItem(name: "play", value: nil),
        ]
        return components.url
    }

    /// Drops a torrent from the server, freeing its cache.
    ///
    /// Worth doing on exit: the cache is capped, and leaving finished torrents resident evicts
    /// pieces for whatever is played next.
    func remove(hash: String) async {
        _ = try? await postRaw(["action": "rem", "hash": hash])
    }

    // MARK: - Types

    struct Torrent {
        let hash: String
        let name: String
        let files: [TorrentFile]

        /// The file you almost certainly meant: the largest real video, ignoring samples.
        var primaryVideo: TorrentFile? {
            files.filter { $0.isVideo && !$0.looksLikeSample }
                .max { $0.lengthBytes < $1.lengthBytes }
        }

        /// Video files worth offering, largest first. A season pack has many.
        var videoFiles: [TorrentFile] {
            files.filter { $0.isVideo && !$0.looksLikeSample }
                .sorted { $0.lengthBytes > $1.lengthBytes }
        }
    }

    enum TorrServerError: LocalizedError {
        case noMetadata
        case http(Int)

        var errorDescription: String? {
            switch self {
            case .noMetadata:
                return "Couldn't get the file list — the torrent may have no seeders."
            case let .http(code):
                return "TorrServer returned HTTP \(code)."
            }
        }
    }

    // MARK: - Transport

    @discardableResult
    private func postRaw(_ body: [String: Any]) async throws -> Data {
        var request = URLRequest(url: baseURL.appendingPathComponent("torrents"))
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200 ..< 300).contains(http.statusCode) {
            throw TorrServerError.http(http.statusCode)
        }
        return data
    }

    private func post<T: Decodable>(_ body: [String: Any]) async throws -> T {
        let data = try await postRaw(body)
        return try JSONDecoder().decode(T.self, from: data)
    }

    // MARK: - Wire format

    private struct TorrentDTO: Decodable {
        let hash: String?
        let title: String?
        let name: String?
        let file_stats: [FileDTO]?
    }

    private struct FileDTO: Decodable {
        let id: Int
        let path: String
        let length: Int64
    }
}
