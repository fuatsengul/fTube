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
        if let raw = defaults.array(forKey: Keys.sponsorCategories) as? [String] {
            sponsorCategories = Set(raw.compactMap(SponsorCategory.init(rawValue:)))
        } else {
            sponsorCategories = Set(SponsorCategory.allCases.filter(\.skippedByDefault))
        }

        // One-time migration: default playback to DIRECT (proxy off). Routing streams through
        // the server proved unreliable/slow; direct YouTube CDN playback is faster on a home
        // network. Users can still turn the proxy back on in Options if their network needs it.
        if !defaults.bool(forKey: Keys.migratedDirect) {
            proxyStreams = false
            defaults.set(false, forKey: Keys.proxy)
            defaults.set(true, forKey: Keys.migratedDirect)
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
