import Foundation

/// Shows the web page what this TV is playing, and takes its remote's buttons.
///
/// The player says when something starts, how it's going on every tick, and when it ends.
/// That goes on to the sync server straight away for anything a person would notice (a pause,
/// a seek, a new video), and otherwise every 15 seconds: the page moves the position along by
/// itself in between. The buttons come back as `control` commands through the sync engine's
/// command poll. The player's menus go along too — audio, subtitles, quality and the subtitle
/// timing, with what's chosen — straight away whenever they change, and the page's choices come
/// back as `control` commands of their own, which the player handles as if chosen on the TV.
@MainActor
final class TVRemote {
    static let shared = TVRemote()

    /// What to show for the video playing.
    struct Item {
        var title: String
        var subtitle: String
        var thumbnailURL: URL?
        /// The library's video, so the page can carry on with it elsewhere. Nil for a private
        /// (incognito) watch, which also hides the title.
        var video: Video?
        var isLive = false
    }

    /// What the page's buttons do to the player playing now.
    struct Controls {
        var play: () -> Void
        var pause: () -> Void
        var toggle: () -> Void
        var seek: (Double) -> Void
        var skip: (Double) -> Void
        var stop: () -> Void
        /// audio, subtitle, quality, delay and volume.
        var choose: (RemoteCommand) -> Void = { _ in }
    }

    /// Which profile is watching (set by the app).
    var profileID: () -> String? = { nil }

    private var token: UUID?
    private var item: Item?
    private var controls: Controls?
    private var state = (position: 0.0, duration: 0.0, paused: false, buffering: false)
    private var tracks: [String: Any]?
    private var tracksJSON: Data?
    private var player: [String: Any] = [:]
    private var playerJSON: Data?
    private var lastSent: (at: Date, position: Double, duration: Double, paused: Bool, buffering: Bool)?

    private static let refresh: TimeInterval = 15
    private static let drift: Double = 2.5

    private init() {}

    /// A player opened. Returns a token for `end`, so an old player closing late doesn't clear
    /// the one that replaced it.
    func begin(_ item: Item, controls: Controls) -> UUID {
        let token = UUID()
        self.token = token
        self.item = item
        self.controls = controls
        state = (0, 0, false, true)
        tracks = nil
        tracksJSON = nil
        player = [:]
        playerJSON = nil
        send()
        return token
    }

    /// The player's menus as the page's remote shows them (see `MPVPlayerScreen.remoteTracks`);
    /// sent at once when they change.
    func setTracks(_ tracks: [String: Any]) {
        guard item != nil,
              let json = try? JSONSerialization.data(withJSONObject: tracks, options: .sortedKeys),
              json != tracksJSON else { return }
        self.tracks = tracks
        tracksJSON = json
        send()
    }

    /// The player's volume and what's on screen (see `MPVMetalViewController.streamInfo`); sent
    /// at once when they change.
    func setPlayer(volume: Double, muted: Bool, stream: [String: Any]) {
        guard item != nil else { return }
        let next: [String: Any] = ["volume": volume.rounded(), "muted": muted, "stream": stream]
        guard let json = try? JSONSerialization.data(withJSONObject: next, options: .sortedKeys), json != playerJSON else { return }
        player = next
        playerJSON = json
        send()
    }

    func update(position: Double, duration: Double, paused: Bool, buffering: Bool) {
        guard item != nil else { return }
        state = (position, duration, paused, buffering)
        guard let last = lastSent else { return send() }
        let elapsed = Date().timeIntervalSince(last.at)
        let expected = last.paused || last.buffering ? last.position : last.position + elapsed
        let noticeable = paused != last.paused
            || abs(position - expected) > Self.drift
            || (last.duration <= 0 && duration > 0)
        if noticeable || (elapsed >= Self.refresh && !paused) { send() }
    }

    func end(_ token: UUID?) {
        guard let token, token == self.token else { return }
        self.token = nil
        item = nil
        controls = nil
        lastSent = nil
        tracks = nil
        tracksJSON = nil
        player = [:]
        playerJSON = nil
        SyncEngine.shared.reportNowPlaying(nil)
    }

    /// A button pressed on the web page.
    func handle(_ command: RemoteCommand) {
        guard let controls else { return }
        let seconds = command.seconds ?? 0
        switch command.action {
        case "play": controls.play()
        case "pause": controls.pause()
        case "toggle": controls.toggle()
        case "seek": controls.seek(max(0, seconds))
        case "skip": controls.skip(seconds)
        case "stop": controls.stop()
        case "audio", "subtitle", "quality", "delay", "volume": controls.choose(command)
        default: return
        }
    }

    private func send() {
        guard let item else { return }
        lastSent = (Date(), state.position, state.duration, state.paused, state.buffering)
        let isPrivate = item.video == nil
        var playing: [String: Any] = [
            "title": isPrivate ? "Private video" : item.title,
            "subtitle": isPrivate ? "" : item.subtitle,
            "position": state.position,
            "duration": state.duration,
            "paused": state.paused,
            "buffering": state.buffering,
            "live": item.isLive,
        ]
        if !isPrivate, let thumbnail = item.thumbnailURL { playing["thumbnailUrl"] = thumbnail.absoluteString }
        if let profile = profileID() { playing["profile"] = profile }
        if let tracks { playing["tracks"] = tracks }
        for (key, value) in player { playing[key] = value }
        if let video = item.video,
           let data = try? JSONEncoder().encode(WireVideo(video, related: false)),
           let object = try? JSONSerialization.jsonObject(with: data) {
            playing["video"] = object
        }
        SyncEngine.shared.reportNowPlaying(playing)
    }
}
