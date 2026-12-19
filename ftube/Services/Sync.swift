import Foundation
import Combine
import UIKit

// MARK: - Records

/// One synced value, as the ftube-sync server stores it (see `sync-server/README.md`). The
/// server keeps the newest version of each (ns, key) and feeds out changes in the order it took
/// them. The value stays raw JSON: the server never looks inside it, and each store decodes only
/// the namespaces it owns.
struct SyncRecord: Equatable {
    let ns: String
    let key: String
    /// The value as JSON; nil for a deletion.
    var value: Data?
    var deleted = false
    /// Milliseconds, on the server's clock. Last writer wins.
    var updatedAt: Int64
    var device: String?
    var seq: Int64 = 0

    var id: String { "\(ns)/\(key)" }

    init<T: Encodable>(_ ns: String, _ key: String, _ value: T, at: Int64) {
        self.ns = ns
        self.key = key
        self.value = try? SyncSchema.encoder.encode(value)
        self.updatedAt = at
    }

    init(deleting ns: String, _ key: String, at: Int64) {
        self.ns = ns
        self.key = key
        self.deleted = true
        self.updatedAt = at
    }

    init?(json d: [String: Any]) {
        guard let ns = d["ns"] as? String, let key = d["key"] as? String else { return nil }
        self.ns = ns
        self.key = key
        deleted = d["deleted"] as? Bool ?? false
        updatedAt = (d["updatedAt"] as? NSNumber)?.int64Value ?? 0
        device = d["device"] as? String
        seq = (d["seq"] as? NSNumber)?.int64Value ?? 0
        if let v = d["value"], !(v is NSNull) {
            value = try? JSONSerialization.data(withJSONObject: v, options: .fragmentsAllowed)
        }
    }

    var json: [String: Any] {
        var d: [String: Any] = ["ns": ns, "key": key, "updatedAt": updatedAt]
        if deleted { d["deleted"] = true }
        if let value, let object = try? JSONSerialization.jsonObject(with: value, options: .fragmentsAllowed) {
            d["value"] = object
        }
        if let device { d["device"] = device }
        if seq != 0 { d["seq"] = seq }
        return d
    }

    func decode<T: Decodable>(_ type: T.Type) -> T? {
        guard let value, !deleted else { return nil }
        return try? JSONDecoder().decode(T.self, from: value)
    }
}

/// Everything that takes part in sync: applies what other TVs changed, and offers its own data
/// when this TV first joins a server.
protocol SyncParticipant: AnyObject {
    /// Records from the server, already merged there, in the order the server took them.
    func applyRemote(_ records: [SyncRecord])
    /// Local data to upload on joining, given what the server already has.
    func seed(server: [SyncRecord]) -> [SyncRecord]
}

/// The record vocabulary, shared with the Android app, the web page and the importer.
enum SyncSchema {
    static let profile = "profile"              // key: profile id
    static let approved = "approved"            // key: channel id (family-wide, for kids)
    static let family = "family"                // key: setting name
    static let history = "history"              // key: profile/video id
    static let resume = "resume"                // key: profile/video id
    static let saved = "saved"                  // key: profile/video id
    static let liked = "liked"                  // key: profile/video id
    static let followed = "followed"            // key: profile/channel id
    static let blockedChannel = "blockedChannel"
    static let blockedVideo = "blockedVideo"
    static let searches = "searches"            // key: profile id, whole list
    static let screenLimit = "screenLimit"      // key: profile id
    static let screenUsed = "screenUsed"        // key: profile/day/device — each TV's own seconds
    static let screenReset = "screenReset"      // key: profile/day — seconds forgiven that day
    static let setting = "setting"              // key: setting name
    static let movie = "movie"                  // key: TMDb id — the household's watch list
    static let show = "show"

    static let childSearch = "childSearchEnabled"

    /// Related videos are what feed Home's suggestions; a handful is plenty to carry over.
    static let relatedCarried = 8

    /// Dated at the dawn of time: on joining, the server's copy always wins.
    static let seedTime: Int64 = 1

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.withoutEscapingSlashes]
        return e
    }()

    static func item(_ profile: UUID, _ item: String) -> String { "\(ProfileWireID.wire(profile))/\(item)" }

    /// Splits a "profile/rest" key. Profile ids never contain a slash; the rest may.
    static func split(_ key: String) -> (profile: UUID, rest: String)? {
        guard let slash = key.firstIndex(of: "/"), slash != key.startIndex else { return nil }
        let rest = key[key.index(after: slash)...]
        guard !rest.isEmpty, let profile = ProfileWireID.remember(String(key[..<slash])) else { return nil }
        return (profile, String(rest))
    }

    static var nowMillis: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    struct ProfileValue: Codable {
        var id: String
        var name: String
        var kind: String          // "ADULT" | "CHILD"
        var colorIndex: Int
        var symbol: String
        var pin: String?
    }
    struct HistoryValue: Codable { var video: WireVideo; var watchedAt: Int64 }
    struct ResumeValue: Codable { var seconds: Double }
    struct VideoValue: Codable { var video: WireVideo }
    struct ChannelValue: Codable { var channel: WireChannel }
    /// Android leaves `on` out when it's the default, so it has to be optional here.
    struct FlagValue: Codable { var on: Bool? = true }
    struct TermsValue: Codable { var terms: [String] }
    struct MinutesValue: Codable { var minutes: Int }
    struct SecondsValue: Codable { var seconds: Double }
    struct BoolValue: Codable { var value: Bool }
}

// MARK: - Wire shapes

/// `Video` as the other clients spell it: their keys are `authorId`/`thumbnailUrl`, and every
/// field with a default may be missing.
struct WireVideo: Codable {
    var id: String
    var title: String
    var author: String
    var authorId: String
    var lengthSeconds: Int
    var viewCount: Int?
    var publishedText: String?
    var thumbnailUrl: String?
    var isLive: Bool?
    var authorThumbnailUrl: String?
    var related: [WireVideo]?
    var torrent: WireTorrent?

    /// What a history entry carries to other TVs: the video and a few of its suggestions.
    init(_ v: Video, related: Bool = true) {
        id = v.id
        title = v.title
        author = v.author
        authorId = v.authorID
        lengthSeconds = v.lengthSeconds
        viewCount = v.viewCount
        publishedText = v.publishedText
        thumbnailUrl = v.thumbnailURL?.absoluteString
        isLive = v.isLive ? true : nil
        authorThumbnailUrl = v.authorThumbnailURL?.absoluteString
        let carried = related ? v.related.prefix(SyncSchema.relatedCarried).map { WireVideo($0, related: false) } : []
        self.related = carried.isEmpty ? nil : carried
        torrent = v.torrent.map(WireTorrent.init)
    }

    var video: Video {
        Video(id: id, title: title, author: author, authorID: authorId, lengthSeconds: lengthSeconds,
              viewCount: viewCount, publishedText: publishedText,
              thumbnailURL: thumbnailUrl.flatMap(URL.init(string:)), isLive: isLive ?? false,
              authorThumbnailURL: authorThumbnailUrl.flatMap(URL.init(string:)),
              related: (related ?? []).map(\.video), torrent: torrent?.ref)
    }
}

struct WireTorrent: Codable {
    var magnet: String
    var infoHash: String
    var fileIndex: Int
    var fileName: String
    var fileSizeBytes: Int64
    var subtitleFileId: Int?
    var subtitleLanguage: String?
    var subtitleUpload: String?
    var subtitleDelay: Double?
    var subtitleTrack: Int?
    var audioTrack: Int?

    init(_ t: TorrentRef) {
        magnet = t.magnet
        infoHash = t.infoHash
        fileIndex = t.fileIndex
        fileName = t.fileName
        fileSizeBytes = t.fileSizeBytes
        subtitleFileId = t.subtitleFileID
        subtitleLanguage = t.subtitleLanguage
        subtitleUpload = t.subtitleUpload
        subtitleDelay = t.subtitleDelay
        subtitleTrack = t.subtitleTrack
        audioTrack = t.audioTrack
    }

    var ref: TorrentRef {
        TorrentRef(magnet: magnet, infoHash: infoHash, fileIndex: fileIndex, fileName: fileName,
                   fileSizeBytes: fileSizeBytes, subtitleFileID: subtitleFileId, subtitleLanguage: subtitleLanguage,
                   subtitleUpload: subtitleUpload, subtitleDelay: subtitleDelay,
                   subtitleTrack: subtitleTrack, audioTrack: audioTrack)
    }
}

struct WireChannel: Codable {
    var id: String
    var name: String
    var thumbnailUrl: String?
    var subCountText: String?

    init(_ c: Channel) {
        id = c.id
        name = c.name
        thumbnailUrl = c.thumbnailURL?.absoluteString
        subCountText = c.subCountText
    }

    var channel: Channel {
        Channel(id: id, name: name, thumbnailURL: thumbnailUrl.flatMap(URL.init(string:)), subCountText: subCountText)
    }
}

/// Profile ids as the rest of the house spells them.
///
/// This app keeps profile ids as `UUID`s, which print in upper case; Android and the web page
/// make lower-case ones. Keys on the server are compared as text, so a profile that came from
/// elsewhere has to be written back exactly as it arrived.
enum ProfileWireID {
    private static let storeKey = "ftube.sync.profileWireIDs"
    private static var map: [UUID: String] = {
        let raw = UserDefaults.standard.dictionary(forKey: storeKey) as? [String: String] ?? [:]
        return Dictionary(uniqueKeysWithValues: raw.compactMap { k, v in UUID(uuidString: k).map { ($0, v) } })
    }()

    static func wire(_ id: UUID) -> String { map[id] ?? id.uuidString }

    /// Parses an id from the server, remembering its spelling.
    static func remember(_ text: String) -> UUID? {
        guard let id = UUID(uuidString: text) else { return nil }
        if text != id.uuidString, map[id] != text {
            map[id] = text
            UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: map.map { ($0.key.uuidString, $0.value) }),
                                      forKey: storeKey)
        }
        return id
    }
}

// MARK: - Commands

/// Something the web page asks this TV to do ("Play on Living Room").
struct RemoteCommand: Decodable {
    let id: String
    let kind: String
    var videoId: String?
    var magnet: String?
    var title: String?
    var profile: String?
    var startSeconds: Double?
    /// For "control": play, pause, toggle, seek (to `seconds`), skip (by `seconds`) or stop;
    /// and the player's menus: audio, subtitle or quality (`track`, an id from this TV's own
    /// report), delay (`seconds`), or subtitle with an OpenSubtitles file (`fileId`) or one added
    /// on the web page (`upload`), both fetched from the sync server.
    var action: String?
    var seconds: Double?
    var track: String?
    var fileId: Int?
    var upload: String?
    var language: String?
    var label: String?
    /// For "volume": the player's volume (0–100) and/or muting.
    var volume: Double?
    var muted: Bool?
}

// MARK: - Engine

/// Keeps this TV's profiles, libraries, kids' screen time and household settings in step with
/// the other TVs through an ftube-sync server.
///
/// Local changes queue in an outbox (kept in UserDefaults — files are purgeable on tvOS) and go
/// up with the next sync; each sync then pulls what changed since the last one. While the app is
/// on screen it syncs every 20 seconds, a moment after a change that asks to go soon, and keeps a
/// long poll open so the web page can send it things to play. Everything runs on the main thread.
final class SyncEngine: ObservableObject {
    static let shared = SyncEngine()

    struct Status: Equatable {
        var lastSuccess: Date?
        var error: String?
        var syncing = false
        var pending = 0
        var serverRecords: Int64?
    }

    @Published private(set) var status = Status()

    /// Profiles first, so their records land before their libraries'.
    var participants: [SyncParticipant] = []
    /// "Play on this TV" from the web page.
    var onCommand: ((RemoteCommand) -> Void)?

    /// This install's identity, which also names its share of each kid's screen time.
    let deviceID: String

    enum Keys {
        static let url = "ftube.syncURL"
        static let token = "ftube.syncToken"
        static let tvName = "ftube.tvName"
        static let deviceID = "ftube.sync.deviceID"
        static let cursor = "ftube.sync.cursor"
        static let joined = "ftube.sync.joinedServer"
        static let offset = "ftube.sync.clockOffset"
        static let outbox = "ftube.sync.outbox"
    }

    private let defaults = UserDefaults.standard
    private var outbox: [SyncRecord] = []
    /// Server clock minus ours, so TVs with drifting clocks still compare.
    private var clockOffset: Int64
    private var loopTask: Task<Void, Never>?
    private var commandTask: Task<Void, Never>?
    private var wakeRequested = false
    private var inFlight = false
    /// The latest now-playing report not yet sent (`.some(nil)`: nothing playing).
    private var pendingReport: [String: Any]??
    private var reporting = false
    private var saveScheduled = false

    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 60
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    private static let interval: TimeInterval = 20
    private static let debounce: TimeInterval = 1.5

    private init() {
        if let id = defaults.string(forKey: Keys.deviceID) {
            deviceID = id
        } else {
            deviceID = UUID().uuidString.lowercased()
            defaults.set(deviceID, forKey: Keys.deviceID)
        }
        clockOffset = (defaults.object(forKey: Keys.offset) as? NSNumber)?.int64Value ?? 0
        if let data = defaults.data(forKey: Keys.outbox),
           let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            outbox = list.compactMap(SyncRecord.init(json:))
        }
        status.pending = outbox.count
    }

    var serverURL: URL? { ServerURL.parse(defaults.string(forKey: Keys.url) ?? "") }
    private var token: String { (defaults.string(forKey: Keys.token) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    var isEnabled: Bool { serverURL != nil }

    func now() -> Int64 { SyncSchema.nowMillis + clockOffset }

    // MARK: Outbox

    /// Queues a local change. `at` is when it happened (nil = now). `soon` asks for a quick
    /// push; frequent ticks like playback progress leave it off and ride the regular sync.
    func put<T: Encodable>(_ ns: String, _ key: String, _ value: T, at: Int64? = nil, soon: Bool = true) {
        guard isEnabled else { return }
        enqueue(SyncRecord(ns, key, value, at: at ?? now()), soon: soon)
    }

    func delete(_ ns: String, _ key: String, at: Int64? = nil, soon: Bool = true) {
        guard isEnabled else { return }
        enqueue(SyncRecord(deleting: ns, key, at: at ?? now()), soon: soon)
    }

    private func enqueue(_ record: SyncRecord, soon: Bool) {
        outbox.removeAll { $0.id == record.id }
        outbox.append(record)
        status.pending = outbox.count
        saveOutboxSoon()
        if soon { requestSync() }
    }

    private func saveOutboxSoon() {
        guard !saveScheduled else { return }
        saveScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            self?.saveScheduled = false
            self?.saveOutbox()
        }
    }

    private func saveOutbox() {
        if let data = try? JSONSerialization.data(withJSONObject: outbox.map(\.json)) {
            defaults.set(data, forKey: Keys.outbox)
        }
    }

    // MARK: Scheduling

    /// The app came on screen: sync now, then every 20 seconds, and listen for commands.
    func start() {
        startListening()
        guard loopTask == nil else { return }
        loopTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.syncNow()
                // Sleep until the interval passes or a change asks to go sooner.
                var waited: TimeInterval = 0
                while waited < Self.interval, !self.wakeRequested, !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    waited += 0.5
                }
                if self.wakeRequested {
                    try? await Task.sleep(nanoseconds: UInt64(Self.debounce * 1_000_000_000))
                    self.wakeRequested = false
                }
            }
        }
    }

    /// The app left the screen: push what's queued and stop polling.
    func stop() {
        commandTask?.cancel()
        commandTask = nil
        loopTask?.cancel()
        loopTask = nil
        guard isEnabled else { return }
        var background = UIBackgroundTaskIdentifier.invalid
        background = UIApplication.shared.beginBackgroundTask(withName: "ftube.sync") {
            UIApplication.shared.endBackgroundTask(background)
        }
        Task { @MainActor [weak self] in
            await self?.syncNow()
            UIApplication.shared.endBackgroundTask(background)
        }
    }

    func requestSync() {
        wakeRequested = true
    }

    /// The address changed: the next sync joins it afresh.
    func serverChanged() {
        defaults.removeObject(forKey: Keys.cursor)
        defaults.removeObject(forKey: Keys.joined)
        status = Status(pending: outbox.count)
        restartListening()
        requestSync()
    }

    /// The TV's name changed: reconnect so the web page shows the new one.
    func restartListening() {
        commandTask?.cancel()
        commandTask = nil
        if loopTask != nil { startListening() }
    }

    // MARK: Now playing

    /// Tells the server what the player shows, for the web page's remote. Reports go one at a
    /// time; one made meanwhile replaces any still waiting.
    func reportNowPlaying(_ playing: [String: Any]?) {
        guard serverURL != nil else { return }
        pendingReport = .some(playing)
        guard !reporting else { return }
        reporting = true
        Task { @MainActor [weak self] in
            while let self, let next = self.pendingReport, let url = self.serverURL {
                self.pendingReport = nil
                var request = URLRequest(url: url.appendingPathComponent("v1/nowplaying"))
                request.httpMethod = "POST"
                request.timeoutInterval = 10
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                self.authorize(&request)
                let body: [String: Any] = ["device": self.deviceID, "playing": next ?? NSNull()]
                request.httpBody = try? JSONSerialization.data(withJSONObject: body)
                _ = try? await self.session.data(for: request)
            }
            self?.reporting = false
        }
    }

    /// Fetches a file the server keeps, such as a subtitle added on the web page.
    func fetch(_ path: String) async -> Data? {
        guard let url = serverURL else { return nil }
        var request = URLRequest(url: url.appendingPathComponent(path))
        request.timeoutInterval = 20
        authorize(&request)
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    // MARK: Commands

    private func startListening() {
        guard commandTask == nil else { return }
        commandTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                guard let url = self.serverURL else {
                    try? await Task.sleep(nanoseconds: 10_000_000_000)
                    continue
                }
                do {
                    for command in try await self.pollCommands(url) {
                        FTLog("sync: command \(command.kind)")
                        self.onCommand?(command)
                    }
                } catch {
                    if Task.isCancelled { return }
                    try? await Task.sleep(nanoseconds: 5_000_000_000)
                }
            }
        }
    }

    var tvName: String {
        let name = (defaults.string(forKey: Keys.tvName) ?? "").trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? "Apple TV" : name
    }

    private static let model: String = {
        var info = utsname()
        uname(&info)
        let machine = withUnsafeBytes(of: &info.machine) { raw in
            String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
        return "Apple TV (\(machine))"
    }()

    private func pollCommands(_ url: URL) async throws -> [RemoteCommand] {
        var components = URLComponents(url: url.appendingPathComponent("v1/commands"), resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "device", value: deviceID),
            URLQueryItem(name: "name", value: tvName),
            URLQueryItem(name: "model", value: Self.model),
        ]
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 60
        authorize(&request)
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw SyncError.http((response as? HTTPURLResponse)?.statusCode ?? 0) }
        struct Commands: Decodable { var commands: [RemoteCommand]? }
        return try JSONDecoder().decode(Commands.self, from: data).commands ?? []
    }

    // MARK: Syncing

    enum SyncError: LocalizedError {
        case http(Int), unauthorized, badResponse
        var errorDescription: String? {
            switch self {
            case .unauthorized: return "The sync server rejected the token."
            case let .http(code): return "Sync server: HTTP \(code)"
            case .badResponse: return "The sync server sent something unexpected."
            }
        }
    }

    /// One round: join if this TV hasn't yet, otherwise push the outbox and pull changes.
    @MainActor @discardableResult
    func syncNow() async -> Bool {
        guard let url = serverURL else { return false }
        guard !inFlight else {
            requestSync()
            return false
        }
        inFlight = true
        status.syncing = true
        defer {
            inFlight = false
            status.syncing = false
        }
        do {
            if defaults.string(forKey: Keys.joined) != url.absoluteString { try await join(url) }
            try await exchange(url)
            status.lastSuccess = Date()
            status.error = nil
            status.pending = outbox.count
            return true
        } catch {
            if !(error is CancellationError) {
                FTLog("sync: failed — \(error.localizedDescription)")
                status.error = error.localizedDescription
            }
            status.pending = outbox.count
            return false
        }
    }

    /// First contact with a server: take everything it has, let each store decide what of its
    /// own to add (a fresh install's unused default profiles shouldn't join the family's), then
    /// apply what the server had.
    @MainActor
    private func join(_ url: URL) async throws {
        var server: [SyncRecord] = []
        var since: Int64 = 0
        var more = true
        while more {
            let response = try await post(url, since: since, changes: [])
            server += response.changes
            since = response.seq
            more = response.more
        }
        let onServer = Set(server.map(\.id))
        // What the server already has (or has deleted) wins; the rest of this TV's data goes up.
        let seed = participants.flatMap { $0.seed(server: server) }.filter { !onServer.contains($0.id) }
        apply(server)
        // Anything changed locally since configuring sync is already queued, and newer.
        let queued = Set(outbox.map(\.id))
        outbox += seed.filter { !queued.contains($0.id) }
        saveOutbox()
        defaults.set(NSNumber(value: since), forKey: Keys.cursor)
        defaults.set(url.absoluteString, forKey: Keys.joined)
        FTLog("sync: joined — \(server.count) records from the server, \(seed.count) from this TV")
    }

    @MainActor
    private func exchange(_ url: URL) async throws {
        let batch = outbox
        var since = (defaults.object(forKey: Keys.cursor) as? NSNumber)?.int64Value ?? 0
        var first = true
        var more = true
        while more {
            let response = try await post(url, since: since, changes: first ? batch : [])
            if first {
                // Drop what went up, unless it changed again while we were away.
                outbox.removeAll { record in batch.contains(record) }
                saveOutbox()
                first = false
            }
            // This TV's own changes come back in the feed too; they're already applied here.
            apply(response.changes.filter { $0.device != deviceID })
            since = response.seq
            defaults.set(NSNumber(value: since), forKey: Keys.cursor)
            status.serverRecords = response.seq
            more = response.more
        }
    }

    /// Hands remote records to the stores, except ones this TV has newer, unsent versions of.
    private func apply(_ records: [SyncRecord]) {
        guard !records.isEmpty else { return }
        let pending = Set(outbox.map(\.id))
        let fresh = records.filter { !pending.contains($0.id) }
        guard !fresh.isEmpty else { return }
        for participant in participants { participant.applyRemote(fresh) }
    }

    private struct Response {
        var seq: Int64
        var now: Int64
        var changes: [SyncRecord]
        var more: Bool
    }

    private func authorize(_ request: inout URLRequest) {
        if !token.isEmpty { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
    }

    private func post(_ url: URL, since: Int64, changes: [SyncRecord], token override: String? = nil) async throws -> Response {
        var request = URLRequest(url: url.appendingPathComponent("v1/sync"))
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let override {
            if !override.isEmpty { request.setValue("Bearer \(override)", forHTTPHeaderField: "Authorization") }
        } else {
            authorize(&request)
        }
        let body: [String: Any] = ["device": deviceID, "since": since, "changes": changes.map(\.json)]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let sent = SyncSchema.nowMillis
        let (data, response) = try await session.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 { throw SyncError.unauthorized }
        guard code == 200, let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw code == 200 ? SyncError.badResponse : SyncError.http(code)
        }
        let received = SyncSchema.nowMillis
        let serverNow = (object["now"] as? NSNumber)?.int64Value ?? received
        clockOffset = serverNow - (sent + received) / 2
        defaults.set(NSNumber(value: clockOffset), forKey: Keys.offset)
        return Response(
            seq: (object["seq"] as? NSNumber)?.int64Value ?? since,
            now: serverNow,
            changes: (object["changes"] as? [[String: Any]] ?? []).compactMap(SyncRecord.init(json:)),
            more: object["more"] as? Bool ?? false
        )
    }

    /// Checks an address and token without changing anything; returns the server's record count.
    func test(address: String, token: String) async -> Result<Int64, Error> {
        guard let url = ServerURL.parse(address) else { return .failure(URLError(.badURL)) }
        do {
            let response = try await post(url, since: Int64.max / 2, changes: [],
                                          token: token.trimmingCharacters(in: .whitespacesAndNewlines))
            return .success(response.seq)
        } catch {
            return .failure(error)
        }
    }
}
