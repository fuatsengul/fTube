import Foundation
import Combine

/// User-configurable settings: the Invidious server and playback preferences.
final class AppSettings: ObservableObject {
    @Published var serverURLString: String {
        didSet { UserDefaults.standard.set(serverURLString, forKey: Keys.server) }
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
        didSet { UserDefaults.standard.set(sponsorBlockEnabled, forKey: Keys.sponsorBlock) }
    }
    /// Which SponsorBlock categories to skip.
    @Published var sponsorCategories: Set<SponsorCategory> {
        didSet {
            UserDefaults.standard.set(sponsorCategories.map(\.rawValue), forKey: Keys.sponsorCategories)
        }
    }

    /// Run the little web server that lets you push a link from a phone or browser.
    /// Starting and stopping it is `RootTabView`'s job — it also has to weigh the active
    /// profile, and two places driving the listener is how it ended up staying down.
    @Published var remoteEnabled: Bool {
        didSet { UserDefaults.standard.set(remoteEnabled, forKey: Keys.remote) }
    }

    // MARK: - Torrent streaming

    /// TorrServer base URL — turns a magnet into an HTTP stream mpv can play.
    @Published var torrServerURL: String {
        didSet { UserDefaults.standard.set(torrServerURL, forKey: Keys.torrServer) }
    }
    /// Prowlarr base URL and API key, used for search across whatever indexers it has.
    @Published var prowlarrURL: String {
        didSet { UserDefaults.standard.set(prowlarrURL, forKey: Keys.prowlarr) }
    }
    @Published var prowlarrAPIKey: String {
        didSet { UserDefaults.standard.set(prowlarrAPIKey, forKey: Keys.prowlarrKey) }
    }
    /// Subtitle languages to prefer, as ISO 639-1 codes, most-wanted first.
    ///
    /// Drives which embedded track is picked automatically and which languages a subtitle
    /// search asks for.
    @Published var subtitleLanguages: [String] {
        didSet { UserDefaults.standard.set(subtitleLanguages, forKey: Keys.subtitleLanguages) }
    }

    /// OpenSubtitles needs a per-application key for every request; there's no anonymous access.
    @Published var openSubtitlesAPIKey: String {
        didSet { UserDefaults.standard.set(openSubtitlesAPIKey, forKey: Keys.osAPIKey) }
    }
    @Published var openSubtitlesUsername: String {
        didSet { UserDefaults.standard.set(openSubtitlesUsername, forKey: Keys.osUsername) }
    }
    @Published var openSubtitlesPassword: String {
        didSet { UserDefaults.standard.set(openSubtitlesPassword, forKey: Keys.osPassword) }
    }

    var subtitleSearchConfigured: Bool { !openSubtitlesAPIKey.isEmpty }

    /// TMDb, used only to find artwork for torrent items — they arrive with a release name and
    /// nothing else, which looks bare beside YouTube's thumbnails.
    @Published var tmdbAPIKey: String {
        didSet { UserDefaults.standard.set(tmdbAPIKey, forKey: Keys.tmdbKey) }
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
}
