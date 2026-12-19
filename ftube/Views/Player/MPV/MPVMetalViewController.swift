import Foundation
import UIKit
import Libmpv

enum ScrubPhase { case began, changed, ended }

/// Minimal libmpv player rendered via MoltenVK into a CAMetalLayer.
/// Adapted from the MPVKit tvOS demo, with support for a separate audio track
/// (so we can play YouTube's split video-only + audio-only adaptive streams) and
/// buffering / end-of-file callbacks.
final class MPVMetalViewController: UIViewController {
    var metalLayer = MetalLayer()
    var mpv: OpaquePointer!
    private lazy var queue = DispatchQueue(label: "mpv", qos: .userInitiated)

    /// Set before the view loads. `audioURL` is an optional separate audio track.
    var playURL: URL?
    var audioURL: URL?
    /// Seconds to resume from on first load.
    var startAt: Double = 0

    var onBuffering: ((Bool) -> Void)?
    var onEndFile: (() -> Void)?
    var onFileLoaded: (() -> Void)?
    /// Horizontal pan on the remote touch surface: (phase, translationX, velocityX).
    var onPan: ((ScrubPhase, CGFloat, CGFloat) -> Void)?
    private var panRecognizer: UIPanGestureRecognizer?

    /// Enable pan-scrubbing only while the scrub bar is focused, so swipes otherwise pass
    /// through to the focus engine for navigating between controls.
    func setPanEnabled(_ enabled: Bool) {
        panRecognizer?.isEnabled = enabled
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        metalLayer.frame = view.frame
        metalLayer.contentsScale = UIScreen.main.nativeScale
        metalLayer.framebufferOnly = true
        metalLayer.backgroundColor = UIColor.black.cgColor
        view.layer.addSublayer(metalLayer)

        // Keep the screen awake during playback (mpv, unlike AVPlayer, doesn't do this for us).
        UIApplication.shared.isIdleTimerDisabled = true

        // Kinetic scrubbing: horizontal pan on the remote touch surface. Disabled until the
        // scrub bar is focused so it doesn't swallow swipes meant for control navigation.
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.isEnabled = false
        view.addGestureRecognizer(pan)
        panRecognizer = pan

        // Note: tap-to-skip is driven by tvOS's left/right move commands (which is what side
        // taps on the touch surface produce), not by a tap recogniser here.

        setupMpv()

        if let url = playURL {
            loadFile(url, audioURL: audioURL, startAt: startAt)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        metalLayer.frame = view.frame
    }

    @objc private func handlePan(_ g: UIPanGestureRecognizer) {
        let tx = g.translation(in: view).x
        let vx = g.velocity(in: view).x
        switch g.state {
        case .began: onPan?(.began, tx, vx)
        case .changed: onPan?(.changed, tx, vx)
        case .ended, .cancelled, .failed: onPan?(.ended, tx, vx)
        default: break
        }
    }

    private func setupMpv() {
        mpv = mpv_create()
        if mpv == nil {
            FTLog("mpv: failed creating context")
            return
        }
        FTLog("mpv: context created")

#if DEBUG
        checkError(mpv_request_log_messages(mpv, "info"))
#else
        checkError(mpv_request_log_messages(mpv, "no"))
#endif
        checkError(mpv_set_option(mpv, "wid", MPV_FORMAT_INT64, &metalLayer))
        checkError(mpv_set_option_string(mpv, "subs-match-os-language", "yes"))
        checkError(mpv_set_option_string(mpv, "subs-fallback", "yes"))
        // Subtitle styling. libass needs an explicit font on tvOS — without one it renders
        // nothing at all. Sized and outlined for reading across a room.
        checkError(mpv_set_option_string(mpv, "sub-font", "sans-serif"))
        checkError(mpv_set_option_string(mpv, "sub-font-size", "46"))
        checkError(mpv_set_option_string(mpv, "sub-color", "#FFFFFFFF"))
        checkError(mpv_set_option_string(mpv, "sub-border-color", "#FF000000"))
        checkError(mpv_set_option_string(mpv, "sub-border-size", "3"))
        checkError(mpv_set_option_string(mpv, "sub-shadow-offset", "1"))
        checkError(mpv_set_option_string(mpv, "sub-visibility", "yes"))
        checkError(mpv_set_option_string(mpv, "sub-ass-override", "force"))
        checkError(mpv_set_option_string(mpv, "vo", "gpu-next"))
        checkError(mpv_set_option_string(mpv, "gpu-api", "vulkan"))
        checkError(mpv_set_option_string(mpv, "gpu-context", "moltenvk"))
        checkError(mpv_set_option_string(mpv, "hwdec", "videotoolbox"))
        checkError(mpv_set_option_string(mpv, "video-rotate", "no"))
        // Reasonable network caching for smooth streaming.
        checkError(mpv_set_option_string(mpv, "cache", "yes"))
        checkError(mpv_set_option_string(mpv, "demuxer-max-bytes", "64MiB"))
        checkError(mpv_set_option_string(mpv, "user-agent",
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"))

        checkError(mpv_initialize(mpv))
        FTLog("mpv: initialized (vo=gpu-next, moltenvk, hwdec=videotoolbox)")

        mpv_observe_property(mpv, 0, "paused-for-cache", MPV_FORMAT_FLAG)
        mpv_set_wakeup_callback(self.mpv, { ctx in
            let client = unsafeBitCast(ctx, to: MPVMetalViewController.self)
            client.readEvents()
        }, UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque()))
    }

    func loadFile(_ url: URL, audioURL: URL? = nil, startAt: Double = 0) {
        // mpv loadfile: <url> <flags> <index> <options>. The options list is comma-separated
        // key=value, so the audio URL (which contains commas) must use mpv's %<len>% escaping.
        var options: [String] = []
        if startAt > 0 { options.append("start=\(Int(startAt))") }
        if let audioURL {
            let value = audioURL.absoluteString
            options.append("audio-file=%\(value.utf8.count)%\(value)")
        }
        var args: [String] = [url.absoluteString, "replace"]
        if !options.isEmpty {
            args.append("0") // index
            args.append(options.joined(separator: ","))
        }
        command("loadfile", args: args)
    }

    /// Reloads with a different quality (video URL + optional audio), resuming at `startAt`.
    func reload(videoURL: URL, audioURL: URL?, startAt: Double) {
        var options = ["start=\(Int(max(startAt, 0)))"]
        if let audioURL {
            let value = audioURL.absoluteString
            options.append("audio-file=%\(value.utf8.count)%\(value)")
        }
        command("loadfile", args: [videoURL.absoluteString, "replace", "0", options.joined(separator: ",")])
    }

    // MARK: - Embedded tracks

    /// Audio and subtitle tracks carried inside the container.
    ///
    /// Read via indexed sub-properties (`track-list/N/...`) rather than the whole `track-list`
    /// node, which would mean parsing mpv's node format by hand for no benefit.
    func tracks() -> [MPVTrack] {
        guard mpv != nil else { return [] }
        let count = getInt("track-list/count")
        guard count > 0 else { return [] }

        return (0 ..< count).compactMap { index in
            let prefix = "track-list/\(index)/"
            guard let type = getString(prefix + "type") else { return nil }
            return MPVTrack(
                id: getInt(prefix + "id"),
                type: type,
                title: getString(prefix + "title"),
                language: getString(prefix + "lang"),
                codec: getString(prefix + "codec"),
                isSelected: getFlag(prefix + "selected"),
                isExternal: getFlag(prefix + "external"),
                channels: getInt(prefix + "demux-channel-count"),
                isForced: getFlag(prefix + "forced")
            )
        }
    }

    /// Switches the active audio track. `nil` picks mpv's default.
    func selectAudioTrack(id: Int?) {
        guard mpv != nil else { return }
        mpv_set_property_string(mpv, "aid", id.map(String.init) ?? "auto")
    }

    /// Switches the active embedded subtitle track. `nil` turns subtitles off.
    func selectSubtitleTrack(id: Int?) {
        guard mpv != nil else { return }
        mpv_set_property_string(mpv, "sid", id.map(String.init) ?? "no")
        if id != nil { mpv_set_property_string(mpv, "sub-visibility", "yes") }
    }

    /// Subtitle timing offset in seconds. Positive shows them later.
    ///
    /// Release subtitles are frequently cut for a different version of the same film, so being
    /// able to nudge them is the difference between usable and useless.
    var subtitleDelay: Double {
        get { getDouble("sub-delay") }
        set {
            guard mpv != nil else { return }
            var value = newValue
            mpv_set_property(mpv, "sub-delay", MPV_FORMAT_DOUBLE, &value)
        }
    }

    /// Adds and selects an external subtitle track.
    func addSubtitle(_ url: URL) {
        guard mpv != nil else { return }
        FTLog("mpv: sub-add \(url.absoluteString.prefix(90))")
        command("sub-add", args: [url.absoluteString, "select"])
        mpv_set_property_string(mpv, "sub-visibility", "yes")
    }

    func disableSubtitles() {
        guard mpv != nil else { return }
        mpv_set_property_string(mpv, "sid", "no")
    }

    // MARK: - Volume and what's on screen

    /// mpv's own volume, 0–100. (The TV's or the receiver's volume is theirs.)
    var volume: Double {
        get { getDouble("volume") }
        set {
            guard mpv != nil else { return }
            var value = min(100, max(0, newValue))
            mpv_set_property(mpv, "volume", MPV_FORMAT_DOUBLE, &value)
        }
    }

    var isMuted: Bool {
        get { mpv != nil && getFlag("mute") }
        set { setFlag("mute", newValue) }
    }

    /// What's playing, for the web page's remote: width, height, codec, fps, hdr, audio.
    func streamInfo() -> [String: Any] {
        guard mpv != nil else { return [:] }
        var out: [String: Any] = [:]
        let w = getInt("video-params/w"), h = getInt("video-params/h")
        if w > 0, h > 0 { out["width"] = w; out["height"] = h }
        if let format = getString("video-format") { out["codec"] = Self.codecName(format) }
        let fps = getDouble("container-fps")
        if fps > 0 { out["fps"] = (fps * 1000).rounded() / 1000 }
        switch getString("video-params/gamma") {
        case "pq": out["hdr"] = "HDR10"
        case "hlg": out["hdr"] = "HLG"
        default: break
        }
        if let audio = getString("audio-codec-name") {
            let channels = getInt("audio-params/channel-count")
            let layout = [1: "mono", 2: "stereo", 6: "5.1", 8: "7.1"][channels] ?? (channels > 0 ? "\(channels) ch" : nil)
            out["audio"] = [Self.codecName(audio), layout].compactMap { $0 }.joined(separator: " ")
        }
        return out
    }

    private static func codecName(_ codec: String) -> String {
        let names = ["hevc": "HEVC", "h264": "H.264", "av1": "AV1", "vp9": "VP9", "vp8": "VP8", "mpeg2video": "MPEG-2",
                     "eac3": "E-AC-3", "ac3": "AC-3", "aac": "AAC", "dts": "DTS", "truehd": "TrueHD", "opus": "Opus",
                     "flac": "FLAC", "mp3": "MP3", "vorbis": "Vorbis"]
        return names[codec.lowercased()] ?? codec.uppercased()
    }

    func togglePause() { getFlag("pause") ? play() : pause() }
    func play() { setFlag("pause", false) }
    func pause() { setFlag("pause", true) }

    var currentTime: Double { getDouble("time-pos") }
    var duration: Double { getDouble("duration") }
    var isPaused: Bool { getFlag("pause") }

    /// Seeks relative to the current position (seconds; negative = back).
    func seek(by seconds: Double) {
        command("seek", args: [String(seconds), "relative"])
    }

    /// Seeks to an absolute position (seconds).
    func seek(to seconds: Double) {
        command("seek", args: [String(seconds), "absolute"])
    }

    private func getInt(_ name: String) -> Int {
        guard mpv != nil else { return 0 }
        var data = Int64()
        guard mpv_get_property(mpv, name, MPV_FORMAT_INT64, &data) >= 0 else { return 0 }
        return Int(data)
    }

    private func getString(_ name: String) -> String? {
        guard mpv != nil, let raw = mpv_get_property_string(mpv, name) else { return nil }
        defer { mpv_free(raw) }
        let value = String(cString: raw)
        return value.isEmpty ? nil : value
    }

    private func getDouble(_ name: String) -> Double {
        guard mpv != nil else { return 0 }
        var data = Double()
        mpv_get_property(mpv, name, MPV_FORMAT_DOUBLE, &data)
        return data.isNaN ? 0 : data
    }

    func stop() {
        UIApplication.shared.isIdleTimerDisabled = false
        guard mpv != nil else { return }
        command("stop", args: [])
        mpv_terminate_destroy(mpv)
        mpv = nil
    }

    // MARK: - mpv helpers

    private func getFlag(_ name: String) -> Bool {
        var data = Int64()
        mpv_get_property(mpv, name, MPV_FORMAT_FLAG, &data)
        return data > 0
    }

    private func setFlag(_ name: String, _ flag: Bool) {
        guard mpv != nil else { return }
        var data: Int = flag ? 1 : 0
        mpv_set_property(mpv, name, MPV_FORMAT_FLAG, &data)
    }

    private func command(_ command: String, args: [String?] = []) {
        guard mpv != nil else { return }
        var cargs = makeCArgs(command, args).map { $0.flatMap { UnsafePointer<CChar>(strdup($0)) } }
        defer { for ptr in cargs where ptr != nil { free(UnsafeMutablePointer(mutating: ptr!)) } }
        checkError(mpv_command(mpv, &cargs))
    }

    private func makeCArgs(_ command: String, _ args: [String?]) -> [String?] {
        var strArgs = args
        strArgs.insert(command, at: 0)
        strArgs.append(nil)
        return strArgs
    }

    private func readEvents() {
        queue.async { [weak self] in
            guard let self else { return }
            while self.mpv != nil {
                let event = mpv_wait_event(self.mpv, 0)
                if event?.pointee.event_id == MPV_EVENT_NONE { break }
                switch event!.pointee.event_id {
                case MPV_EVENT_PROPERTY_CHANGE:
                    let dataOpaquePtr = OpaquePointer(event!.pointee.data)
                    if let property = UnsafePointer<mpv_event_property>(dataOpaquePtr)?.pointee {
                        let name = String(cString: property.name)
                        if name == "paused-for-cache" {
                            let buffering = UnsafePointer<Bool>(OpaquePointer(property.data))?.pointee ?? false
                            DispatchQueue.main.async { self.onBuffering?(buffering) }
                        }
                    }
                case MPV_EVENT_FILE_LOADED:
                    FTLog("mpv: file loaded")
                    DispatchQueue.main.async { self.onFileLoaded?() }
                case MPV_EVENT_END_FILE:
                    let ef = UnsafePointer<mpv_event_end_file>(OpaquePointer(event!.pointee.data))?.pointee
                    let reason = ef?.reason
                    FTLog("mpv: end-file reason=\(reason?.rawValue ?? 999) err=\(ef?.error ?? 0)")
                    // Only a genuine end-of-stream means "finished". Switching quality or audio
                    // uses `loadfile … replace`, which ends the old file with reason STOP —
                    // treating that as EOF would close the player mid-watch.
                    if reason == MPV_END_FILE_REASON_EOF {
                        DispatchQueue.main.async { self.onEndFile?() }
                    }
                case MPV_EVENT_SHUTDOWN:
                    mpv_terminate_destroy(self.mpv)
                    self.mpv = nil
                case MPV_EVENT_LOG_MESSAGE:
                    let msg = UnsafeMutablePointer<mpv_event_log_message>(OpaquePointer(event!.pointee.data))
                    if let msg {
                        print("[mpv] \(String(cString: msg.pointee.prefix)) \(String(cString: msg.pointee.level)): \(String(cString: msg.pointee.text))", terminator: "")
                    }
                default:
                    break
                }
            }
        }
    }

    private func checkError(_ status: CInt) {
        if status < 0 {
            FTLog("mpv API error: \(String(cString: mpv_error_string(status)))")
        }
    }
}
