import Foundation

/// A subtitle available for download.
struct SubtitleResult: Identifiable, Hashable {
    let id: Int             // file_id, what you pass to /download
    let language: String
    let release: String
    let downloads: Int
    let hearingImpaired: Bool
    /// True when it was matched by file hash rather than by title — those are cut for exactly
    /// this release, so they're almost always in sync.
    let hashMatch: Bool

    var languageName: String {
        Locale(identifier: "en").localizedString(forLanguageCode: language)?.capitalized
            ?? language.uppercased()
    }

    var subtitle: String {
        var parts: [String] = []
        if hashMatch { parts.append("exact match") }
        parts.append("\(downloads) downloads")
        if hearingImpaired { parts.append("SDH") }
        return parts.joined(separator: " · ")
    }
}

/// Client for [OpenSubtitles](https://opensubtitles.com)' REST API.
///
/// Searching needs only the API key. Downloading additionally needs a login token, and counts
/// against the account's daily quota — so a file is fetched only when one is actually chosen.
struct OpenSubtitlesAPI {
    let apiKey: String
    let username: String
    let password: String

    private static let base = URL(string: "https://api.opensubtitles.com/api/v1")!
    /// They require a descriptive User-Agent and reject the default one.
    private static let userAgent = "ftube v1.0"

    /// Cached login token. Tokens last ~24h, and repeated failed logins are rate-limited, so
    /// this is deliberately not retried on failure.
    private static var token: String?
    private static var tokenIssued: Date?

    init?(settings: AppSettings) {
        guard !settings.openSubtitlesAPIKey.isEmpty else { return nil }
        self.apiKey = settings.openSubtitlesAPIKey
        self.username = settings.openSubtitlesUsername
        self.password = settings.openSubtitlesPassword
    }

    // MARK: - Search

    /// Searches by file hash when one is known, falling back to the release name.
    ///
    /// A hash match is worth far more than a title match here: release names are noisy, and a
    /// hash-matched subtitle is cut for this exact file.
    func search(hash: String?, query: String?, languages: [String]) async throws -> [SubtitleResult] {
        var items: [URLQueryItem] = []
        if let hash, !hash.isEmpty { items.append(URLQueryItem(name: "moviehash", value: hash)) }
        if let query, !query.isEmpty { items.append(URLQueryItem(name: "query", value: query)) }
        guard !items.isEmpty else { return [] }
        if !languages.isEmpty {
            items.append(URLQueryItem(name: "languages", value: languages.joined(separator: ",")))
        }

        var components = URLComponents(url: Self.base.appendingPathComponent("subtitles"),
                                       resolvingAgainstBaseURL: false)!
        components.queryItems = items
        guard let url = components.url else { return [] }

        let (data, response) = try await URLSession.shared.data(for: request(url))
        try Self.check(response, data: data)

        let decoded = try JSONDecoder().decode(SearchResponse.self, from: data)
        return decoded.data.compactMap { item -> SubtitleResult? in
            let a = item.attributes
            guard let file = a.files?.first, let fileID = file.file_id else { return nil }
            return SubtitleResult(
                id: fileID,
                language: a.language ?? "??",
                release: a.release ?? file.file_name ?? "Subtitle",
                downloads: a.download_count ?? 0,
                hearingImpaired: a.hearing_impaired ?? false,
                hashMatch: a.moviehash_match ?? false
            )
        }
        // Hash matches first, then by popularity — the ordering that gets it right by default.
        .sorted {
            $0.hashMatch != $1.hashMatch ? $0.hashMatch : $0.downloads > $1.downloads
        }
    }

    // MARK: - Download

    /// Resolves a subtitle file to a temporary download URL. Consumes one of the day's downloads.
    func downloadURL(fileID: Int) async throws -> URL {
        let token = try await loginToken()

        var request = URLRequest(url: Self.base.appendingPathComponent("download"))
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue(apiKey, forHTTPHeaderField: "Api-Key")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["file_id": fileID])

        let (data, response) = try await URLSession.shared.data(for: request)
        try Self.check(response, data: data)

        let decoded = try JSONDecoder().decode(DownloadResponse.self, from: data)
        guard let link = decoded.link, let url = URL(string: link) else {
            throw OSError.message(decoded.message ?? "No download link returned.")
        }
        return url
    }

    /// Downloads the subtitle to a local file and returns its path.
    ///
    /// Fetched here rather than handing mpv the URL: the download CDN rejects requests without
    /// an acceptable User-Agent (verified — the wrong one gets a 403), and a local file also
    /// sidesteps the link's short lifetime.
    func downloadSubtitleFile(fileID: Int) async throws -> URL {
        let link = try await downloadURL(fileID: fileID)

        var request = URLRequest(url: link)
        request.timeoutInterval = 60
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200 ..< 300).contains(http.statusCode) {
            throw OSError.message("Couldn't fetch the subtitle file (HTTP \(http.statusCode)).")
        }
        guard !data.isEmpty else { throw OSError.message("The subtitle file was empty.") }

        // mpv picks its parser from the extension, so keep .srt.
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("ftube-sub-\(fileID).srt")
        try data.write(to: destination, options: .atomic)
        return destination
    }

    private func loginToken() async throws -> String {
        if let token = Self.token, let issued = Self.tokenIssued,
           Date().timeIntervalSince(issued) < 20 * 3600 {
            return token
        }
        guard !username.isEmpty, !password.isEmpty else {
            throw OSError.message("Add your OpenSubtitles username and password in Options.")
        }

        var request = URLRequest(url: Self.base.appendingPathComponent("login"))
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue(apiKey, forHTTPHeaderField: "Api-Key")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(
            withJSONObject: ["username": username, "password": password])

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode == 401 {
            // Repeated failures are rate-limited, so say so plainly rather than retrying.
            throw OSError.message("OpenSubtitles rejected the username or password.")
        }
        try Self.check(response, data: data)

        let decoded = try JSONDecoder().decode(LoginResponse.self, from: data)
        guard let token = decoded.token else {
            throw OSError.message(decoded.message ?? "Couldn't sign in to OpenSubtitles.")
        }
        Self.token = token
        Self.tokenIssued = Date()
        return token
    }

    // MARK: - Plumbing

    private func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue(apiKey, forHTTPHeaderField: "Api-Key")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    private static func check(_ response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else { return }
        guard (200 ..< 300).contains(http.statusCode) else {
            if let decoded = try? JSONDecoder().decode(ErrorResponse.self, from: data),
               let message = decoded.message {
                throw OSError.message(message)
            }
            throw OSError.message("OpenSubtitles returned HTTP \(http.statusCode).")
        }
    }

    enum OSError: LocalizedError {
        case message(String)
        var errorDescription: String? {
            switch self { case let .message(text): return text }
        }
    }

    // MARK: - Wire format

    private struct SearchResponse: Decodable {
        struct Item: Decodable { let attributes: Attributes }
        struct Attributes: Decodable {
            let language: String?
            let release: String?
            let download_count: Int?
            let hearing_impaired: Bool?
            let moviehash_match: Bool?
            let files: [FileRef]?
        }
        struct FileRef: Decodable {
            let file_id: Int?
            let file_name: String?
        }
        let data: [Item]
    }

    private struct LoginResponse: Decodable {
        let token: String?
        let message: String?
    }

    private struct DownloadResponse: Decodable {
        let link: String?
        let message: String?
    }

    private struct ErrorResponse: Decodable {
        let message: String?
    }
}
