import Foundation
import Combine

/// User-configurable settings: the Invidious server and playback preferences.
///
/// The servers, keys and family-wide choices are shared with the other TVs through sync, by the
/// names in `share(_:_:_:)` calls; picture and playback preferences stay per TV.
final class AppSettings: ObservableObject, SyncParticipant {
    @Published var serverURLString: String {
        didSet {
            UserDefaults.standard.set(serverURLString, forKey: Keys.server)
            share("serverURL", oldValue, serverURLString)
        }
    }
    @Published var proxyStreams: Bool {
        didSet { UserDefaults.standard.set(proxyStreams, forKey: Keys.proxy) }
    }
    /// Preferred maximum vertical resolution.
    @Published var preferredHeight: Int {
        didSet { UserDefaults.standard.set(preferredHeight, forKey: Keys.height) }
    }
    /// When true, attempt 1080p adaptive (separate video+audio) before the reliable
    /// progressive stream. Adaptive can stall on older Apple TVs, so this is opt-in.
    @Published var preferHighQuality: Bool {
        didSet { UserDefaults.standard.set(preferHighQuality, forKey: Keys.highQuality) }
    }

    /// Skip sponsor segments via SponsorBlock.
    @Published var sponsorBlockEnabled: Bool {
        didSet {
            UserDefaults.standard.set(sponsorBlockEnabled, forKey: Keys.sponsorBlock)
            share("sponsorBlockEnabled", oldValue, sponsorBlockEnabled)
        }
    }
    /// Which SponsorBlock categories to skip.
    @Published var sponsorCategories: Set<SponsorCategory> {
        didSet {
            UserDefaults.standard.set(sponsorCategories.map(\.rawValue), forKey: Keys.sponsorCategories)
            share("sponsorCategories", oldValue.map(\.rawValue).sorted(), sponsorCategories.map(\.rawValue).sorted())
        }
    }

    /// Run the little web server that lets you push a link from a phone or browser.
    /// Starting and stopping it is `RootTabView`'s job — it also has to weigh the active
    /// profile, and two places driving the listener is how it ended up staying down.
    @Published var remoteEnabled: Bool {
        didSet { UserDefaults.standard.set(remoteEnabled, forKey: Keys.remote) }
    }

    // MARK: - Sync (per TV)

    /// The ftube-sync server that shares profiles, libraries, kids' screen time and these
    /// settings between the TVs. Empty = this TV keeps everything to itself.
    @Published var syncURL: String {
        didSet { UserDefaults.standard.set(syncURL, forKey: SyncEngine.Keys.url) }
    }
    @Published var syncToken: String {
        didSet { UserDefaults.standard.set(syncToken, forKey: SyncEngine.Keys.token) }
    }
    /// What this TV is called in the web page's "Play on…" list.
    @Published var tvName: String {
        didSet { UserDefaults.standard.set(tvName, forKey: SyncEngine.Keys.tvName) }
    }

    // MARK: - Torrent streaming

    /// TorrServer base URL — turns a magnet into an HTTP stream mpv can play.
    @Published var torrServerURL: String {
        didSet {
            UserDefaults.standard.set(torrServerURL, forKey: Keys.torrServer)
            share("torrServerURL", oldValue, torrServerURL)
        }
    }
    /// Prowlarr base URL and API key, used for search across whatever indexers it has.
    @Published var prowlarrURL: String {
        didSet {
            UserDefaults.standard.set(prowlarrURL, forKey: Keys.prowlarr)
            share("prowlarrURL", oldValue, prowlarrURL)
        }
    }
    @Published var prowlarrAPIKey: String {
        didSet {
            UserDefaults.standard.set(prowlarrAPIKey, forKey: Keys.prowlarrKey)
            share("prowlarrAPIKey", oldValue, prowlarrAPIKey)
        }
    }
    /// Subtitle languages to prefer, as ISO 639-1 codes, most-wanted first.
    ///
    /// Drives which embedded track is picked automatically and which languages a subtitle
    /// search asks for.
    @Published var subtitleLanguages: [String] {
        didSet {
            UserDefaults.standard.set(subtitleLanguages, forKey: Keys.subtitleLanguages)
            share("subtitleLanguages", oldValue, subtitleLanguages)
        }
    }

    /// OpenSubtitles needs a per-application key for every request; there's no anonymous access.
    @Published var openSubtitlesAPIKey: String {
        didSet {
            UserDefaults.standard.set(openSubtitlesAPIKey, forKey: Keys.osAPIKey)
            share("openSubtitlesAPIKey", oldValue, openSubtitlesAPIKey)
        }
    }
    @Published var openSubtitlesUsername: String {
        didSet {
            UserDefaults.standard.set(openSubtitlesUsername, forKey: Keys.osUsername)
            share("openSubtitlesUsername", oldValue, openSubtitlesUsername)
        }
    }
    @Published var openSubtitlesPassword: String {
        didSet {
            UserDefaults.standard.set(openSubtitlesPassword, forKey: Keys.osPassword)
            share("openSubtitlesPassword", oldValue, openSubtitlesPassword)
        }
    }

    var subtitleSearchConfigured: Bool { !openSubtitlesAPIKey.isEmpty }

    /// TMDb, used only to find artwork for torrent items — they arrive with a release name and
    /// nothing else, which looks bare beside YouTube's thumbnails.
    @Published var tmdbAPIKey: String {
        didSet {
            UserDefaults.standard.set(tmdbAPIKey, forKey: Keys.tmdbKey)
            share("tmdbAPIKey", oldValue, tmdbAPIKey)
        }
    }

    /// Languages offered in the picker, in the order most useful here.
    static let subtitleLanguageChoices: [(code: String, name: String)] = [
        ("tr", "Turkish"), ("en", "English"), ("de", "German"), ("fr", "French"),
        ("es", "Spanish"), ("it", "Italian"), ("ar", "Arabic"), ("ru", "Russian"),
    ]

    /// Hide releases this Apple TV can't decode in hardware.
    ///
    /// The A8 has no HEVC decode, so an x265 release either needs transcoding on the server or
    /// won't play watchably. On by default because the failure is otherwise silent and ugly.
    @Published var hideUnplayableReleases: Bool {
        didSet { UserDefaults.standard.set(hideUnplayableReleases, forKey: Keys.hideUnplayable) }
    }

    var torrentStreamingConfigured: Bool {
        TorrServerAPI(urlString: torrServerURL) != nil
    }

    private enum Keys {
        static let server = "futube.serverURL"
        static let torrServer = "ftube.torrServerURL"
        static let prowlarr = "ftube.prowlarrURL"
        static let prowlarrKey = "ftube.prowlarrAPIKey"
        static let hideUnplayable = "ftube.hideUnplayableReleases"
        static let subtitleLanguages = "ftube.subtitleLanguages"
        static let osAPIKey = "ftube.openSubtitlesAPIKey"
        static let osUsername = "ftube.openSubtitlesUsername"
        static let osPassword = "ftube.openSubtitlesPassword"
        static let tmdbKey = "ftube.tmdbAPIKey"
        static let sponsorBlock = "ftube.sponsorBlockEnabled"
        static let sponsorCategories = "ftube.sponsorCategories"
        static let remote = "ftube.remoteEnabled"
        static let proxy = "futube.proxyStreams"
        static let height = "futube.preferredHeight"
        static let highQuality = "futube.preferHighQuality"
        static let migratedDirect = "futube.migratedDirectV1"
    }

    /// Public Invidious instances offered as quick presets in Options. You can also enter your
    /// own instance (a self-hosted server generally gives the most reliable playback).
    static let suggestedServers = [
        "https://inv.nadeko.net",
        "https://invidious.nerdvpn.de",
        "https://yewtu.be",
        "https://invidious.privacyredirect.com",
    ]

    // Apple TV HD (pre-4K) tops out at 1080p.
    static let resolutionChoices = [1080, 720, 480, 360]

    init() {
        let defaults = UserDefaults.standard
        serverURLString = defaults.string(forKey: Keys.server) ?? Self.suggestedServers[0]
        proxyStreams = defaults.object(forKey: Keys.proxy) as? Bool ?? false
        preferredHeight = defaults.object(forKey: Keys.height) as? Int ?? 1080
        preferHighQuality = defaults.object(forKey: Keys.highQuality) as? Bool ?? false
        sponsorBlockEnabled = defaults.object(forKey: Keys.sponsorBlock) as? Bool ?? true
        remoteEnabled = defaults.object(forKey: Keys.remote) as? Bool ?? true
        torrServerURL = defaults.string(forKey: Keys.torrServer) ?? ""
        prowlarrURL = defaults.string(forKey: Keys.prowlarr) ?? ""
        prowlarrAPIKey = defaults.string(forKey: Keys.prowlarrKey) ?? ""
        hideUnplayableReleases = defaults.object(forKey: Keys.hideUnplayable) as? Bool ?? true
        subtitleLanguages = defaults.stringArray(forKey: Keys.subtitleLanguages) ?? ["tr", "en"]
        openSubtitlesAPIKey = defaults.string(forKey: Keys.osAPIKey) ?? ""
        openSubtitlesUsername = defaults.string(forKey: Keys.osUsername) ?? ""
        openSubtitlesPassword = defaults.string(forKey: Keys.osPassword) ?? ""
        tmdbAPIKey = defaults.string(forKey: Keys.tmdbKey) ?? ""
        syncURL = defaults.string(forKey: SyncEngine.Keys.url) ?? ""
        syncToken = defaults.string(forKey: SyncEngine.Keys.token) ?? ""
        tvName = defaults.string(forKey: SyncEngine.Keys.tvName) ?? ""
        if let raw = defaults.array(forKey: Keys.sponsorCategories) as? [String] {
            sponsorCategories = Set(raw.compactMap(SponsorCategory.init(rawValue:)))
        } else {
            sponsorCategories = Set(SponsorCategory.allCases.filter(\.skippedByDefault))
        }

        importProvisionedSecrets()

        // One-time migration: default playback to DIRECT (proxy off). Routing streams through
        // the server proved unreliable/slow; direct YouTube CDN playback is faster on a home
        // network. Users can still turn the proxy back on in Options if their network needs it.
        if !defaults.bool(forKey: Keys.migratedDirect) {
            proxyStreams = false
            defaults.set(false, forKey: Keys.proxy)
            defaults.set(true, forKey: Keys.migratedDirect)
        }
    }

    /// Accepts credentials passed as launch arguments and stores them persistently.
    ///
    /// Typing an API key and password on a TV remote is miserable, and this repo is public —
    /// so secrets are provisioned at install time rather than committed. The values live in the
    /// launch command, never in source:
    ///
    ///     xcrun devicectl device process launch --device <id> com.futube.app \
    ///         -provisionOpenSubtitlesKey <key> \
    ///         -provisionOpenSubtitlesUser <user> \
    ///         -provisionOpenSubtitlesPassword <password>
    ///
    /// UserDefaults exposes `-key value` arguments in the argument domain, which isn't
    /// persisted, so each is copied into the app's own store on first sight.
    private func importProvisionedSecrets() {
        let defaults = UserDefaults.standard
        let provisioned: [(argument: String, apply: (String) -> Void)] = [
            ("provisionOpenSubtitlesKey", { self.openSubtitlesAPIKey = $0 }),
            ("provisionOpenSubtitlesUser", { self.openSubtitlesUsername = $0 }),
            ("provisionOpenSubtitlesPassword", { self.openSubtitlesPassword = $0 }),
            ("provisionTorrServerURL", { self.torrServerURL = $0 }),
            ("provisionProwlarrURL", { self.prowlarrURL = $0 }),
            ("provisionProwlarrKey", { self.prowlarrAPIKey = $0 }),
            ("provisionTMDbKey", { self.tmdbAPIKey = $0 }),
            ("provisionServerURL", { self.serverURLString = $0 }),
            ("provisionSyncURL", { self.syncURL = $0 }),
            ("provisionSyncToken", { self.syncToken = $0 }),
            // The name Xcode knows the Apple TV by; only until someone names it here.
            ("provisionTVName", { if self.tvName.isEmpty { self.tvName = $0 } }),
        ]
        for entry in provisioned {
            guard let value = defaults.string(forKey: entry.argument), !value.isEmpty else { continue }
            entry.apply(value)   // the property's didSet writes it to the persistent store
        }
    }

    var serverURL: URL? {
        URL(string: serverURLString.trimmingCharacters(in: .whitespaces))
    }

    var api: InvidiousAPI? {
        guard let serverURL else { return nil }
        return InvidiousAPI(baseURL: serverURL, proxyStreams: proxyStreams)
    }

    func resolutionLabel(_ height: Int) -> String {
        height == 0 ? "Highest available" : "\(height)p"
    }

    // MARK: - Sync

    private var applyingRemote = false

    /// Hands a household setting to the other TVs when someone here changes it.
    private func share<T: Encodable & Equatable>(_ name: String, _ old: T, _ new: T) {
        guard !applyingRemote, old != new else { return }
        SyncEngine.shared.put(SyncSchema.setting, name, new)
    }

    /// The UserDefaults key behind each shared setting, so only what someone actually set is
    /// offered on joining: a fresh TV's defaults mustn't overwrite the house's.
    private static let sharedKeys: [String: String] = [
        "serverURL": Keys.server, "sponsorBlockEnabled": Keys.sponsorBlock,
        "sponsorCategories": Keys.sponsorCategories, "torrServerURL": Keys.torrServer,
        "prowlarrURL": Keys.prowlarr, "prowlarrAPIKey": Keys.prowlarrKey,
        "subtitleLanguages": Keys.subtitleLanguages, "openSubtitlesAPIKey": Keys.osAPIKey,
        "openSubtitlesUsername": Keys.osUsername, "openSubtitlesPassword": Keys.osPassword,
        "tmdbAPIKey": Keys.tmdbKey,
    ]

    func applyRemote(_ records: [SyncRecord]) {
        applyingRemote = true
        defer { applyingRemote = false }
        func string(_ r: SyncRecord, _ apply: (String) -> Void) { if let v = r.decode(String.self) { apply(v) } }
        for r in records where r.ns == SyncSchema.setting && !r.deleted {
            switch r.key {
            case "serverURL": string(r) { if $0 != serverURLString { serverURLString = $0 } }
            case "torrServerURL": string(r) { if $0 != torrServerURL { torrServerURL = $0 } }
            case "prowlarrURL": string(r) { if $0 != prowlarrURL { prowlarrURL = $0 } }
            case "prowlarrAPIKey": string(r) { if $0 != prowlarrAPIKey { prowlarrAPIKey = $0 } }
            case "openSubtitlesAPIKey": string(r) { if $0 != openSubtitlesAPIKey { openSubtitlesAPIKey = $0 } }
            case "openSubtitlesUsername": string(r) { if $0 != openSubtitlesUsername { openSubtitlesUsername = $0 } }
            case "openSubtitlesPassword": string(r) { if $0 != openSubtitlesPassword { openSubtitlesPassword = $0 } }
            case "tmdbAPIKey": string(r) { if $0 != tmdbAPIKey { tmdbAPIKey = $0 } }
            case "subtitleLanguages":
                if let v = r.decode([String].self), v != subtitleLanguages { subtitleLanguages = v }
            case "sponsorBlockEnabled":
                if let v = r.decode(Bool.self), v != sponsorBlockEnabled { sponsorBlockEnabled = v }
            case "sponsorCategories":
                if let v = r.decode([String].self) {
                    let set = Set(v.compactMap(SponsorCategory.init(rawValue:)))
                    if set != sponsorCategories { sponsorCategories = set }
                }
            default:
                break
            }
        }
    }

    func seed(server: [SyncRecord]) -> [SyncRecord] {
        let defaults = UserDefaults.standard
        let at = SyncSchema.seedTime
        var out: [SyncRecord] = []
        func add<T: Encodable>(_ name: String, _ value: T) {
            guard let key = Self.sharedKeys[name], defaults.object(forKey: key) != nil else { return }
            out.append(SyncRecord(SyncSchema.setting, name, value, at: at))
        }
        add("serverURL", serverURLString)
        add("torrServerURL", torrServerURL)
        add("prowlarrURL", prowlarrURL)
        add("prowlarrAPIKey", prowlarrAPIKey)
        add("subtitleLanguages", subtitleLanguages)
        add("openSubtitlesAPIKey", openSubtitlesAPIKey)
        add("openSubtitlesUsername", openSubtitlesUsername)
        add("openSubtitlesPassword", openSubtitlesPassword)
        add("tmdbAPIKey", tmdbAPIKey)
        add("sponsorBlockEnabled", sponsorBlockEnabled)
        add("sponsorCategories", sponsorCategories.map(\.rawValue).sorted())
        return out
    }
}
