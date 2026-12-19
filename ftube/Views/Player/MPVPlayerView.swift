import SwiftUI
import os

/// Lightweight logger for diagnosing playback (visible via `log show --info`).
func FTLog(_ message: String) {
    os_log("%{public}@", log: OSLog(subsystem: "com.futube.app", category: "playback"), type: .info, message)
}

/// A resolved source for mpv: a primary URL and an optional separate audio track.
struct MPVSource: Equatable {
    let videoURL: URL
    let audioURL: URL?
    let label: String
    var isLive: Bool = false
    /// Seconds to resume from ("continue where you left off").
    var startAt: Double = 0
}

/// An audio or subtitle track carried inside the media file itself.
///
/// Torrent releases routinely ship several audio languages and a handful of subtitle tracks in
/// one MKV; these are what mpv finds there, as opposed to the separate streams Invidious hands
/// out for YouTube.
struct MPVTrack: Identifiable, Hashable {
    let id: Int
    /// "audio", "sub" or "video".
    let type: String
    let title: String?
    let language: String?
    let codec: String?
    let isSelected: Bool
    /// Loaded from a separate file (`sub-add`), not one of the file's own tracks.
    var isExternal = false
    var channels = 0
    var isForced = false

    var isAudio: Bool { type == "audio" }
    var isSubtitle: Bool { type == "sub" }

    /// Something readable: a language name where there is one, falling back to the embedded
    /// title, then to the track number.
    var displayName: String {
        var parts: [String] = []
        if let language, !language.isEmpty {
            let locale = Locale(identifier: "en")
            parts.append(locale.localizedString(forLanguageCode: language)?.capitalized
                         ?? language.uppercased())
        }
        if let title, !title.isEmpty, !parts.contains(title) { parts.append(title) }
        if parts.isEmpty { parts.append("Track \(id)") }
        return parts.joined(separator: " — ")
    }
}

/// A subtitle file shown over the video rather than one of its own tracks: `id` is "os<file id>"
/// for OpenSubtitles or "up<id>" for one added on the web page, as the web page's remote names it.
struct ExternalSubtitleInfo: Equatable {
    let id: String
    let title: String
    var language: String?
}

/// A selectable quality (a video-only stream paired with the shared audio track).
struct PlayerQuality: Identifiable, Hashable {
    var id: String { label }
    let label: String
    let videoURL: URL
    let audioURL: URL?
    let height: Int
    let codec: String?
    let fps: Int?
}

/// Holds a weak reference to the live mpv view controller so SwiftUI can drive it.
@MainActor
final class MPVHolder: ObservableObject {
    weak var controller: MPVMetalViewController?
}

private enum PField: Hashable {
    case surface, scrubber, scrubCapture, play, quality, audio, subtitles, option(String)
}

private enum Popup { case quality, audio, subtitles, subtitleSearch }

/// What a subtitle search needs to identify this file.
struct SubtitleSearchContext {
    /// Used to compute the OpenSubtitles hash, which matches this exact file.
    var streamURL: URL?
    var fileSize: Int64 = 0
    /// Fallback when there's no hash, or the hash finds nothing.
    var query: String = ""
}

/// Full-screen mpv player.
///
/// Controls are standard focusable buttons navigated with the clickpad. The scrub bar is a
/// button: click it to **unlock** scrubbing (left/right or swipe move the playhead), click
/// again to **lock** it and jump there — the play/pause state is preserved. When controls are
/// hidden, left/right seek directly.
struct MPVPlayerScreen: View {
    let source: MPVSource
    let title: String
    var channel: String = ""
    var thumbnailURL: URL?
    var qualities: [PlayerQuality] = []
    var captions: [Caption] = []
    var audioTracks: [AudioTrack] = []
    /// SponsorBlock segments to skip past.
    var sponsorSegments: [SponsorSegment] = []
    /// An extra line under the title in the OSD — used for live torrent transfer rates.
    var statusLine: String?
    /// Subtitle languages to prefer, most-wanted first (ISO 639-1).
    var preferredSubtitleLanguages: [String] = []
    /// A subtitle file to load as soon as playback starts — the one remembered for this item.
    /// May arrive after the file opens if it had to be re-fetched.
    var externalSubtitle: URL?
    /// What `externalSubtitle` is, for the web page's remote.
    var externalSubtitleInfo: ExternalSubtitleInfo?
    /// Fetches a subtitle chosen on the web page's remote ("os<file id>" or "up<id>") as a local
    /// file; nil when this player can't take one.
    var loadSubtitle: ((String) async -> URL?)?
    /// Set to enable searching OpenSubtitles from the subtitles popup.
    var subtitleSearch: SubtitleSearchContext?
    var openSubtitles: OpenSubtitlesAPI?
    /// Publish generic metadata to the system instead of the real title.
    ///
    /// Now Playing is device-level: every member of the Home sees it on their lock screen,
    /// whichever tvOS user is signed in. For torrent playback that would broadcast the raw
    /// release name, so only the on-screen title stays real.
    var anonymousNowPlaying = false
    /// What the web page's remote shows for this video; nil keeps it off the remote.
    var remote: TVRemote.Item?
    let onExit: () -> Void

    /// Called on each tick while video is actually playing (drives kids' screen-time budget).
    /// Return `true` when the budget has run out, and playback stops.
    var onPlaybackTick: ((Double) -> Bool)?
    /// Reports a downloaded subtitle so it can be bound to the item and reused.
    var onSubtitleChosen: ((Int, String) -> Void)?
    /// Reports a change to the subtitle timing, so it can be kept with the item.
    var onSubtitleDelayChanged: ((Double) -> Void)?
    /// The file's own audio and subtitle tracks chosen for this item before (counted from 0 in
    /// file order, as the web page and Android count them), and reports of new choices.
    var rememberedAudioTrack: Int?
    var rememberedSubtitleTrack: Int?
    var onAudioTrackChosen: ((Int) -> Void)?
    var onSubtitleTrackChosen: ((Int, String?) -> Void)?
    /// Reports a subtitle file added on the web page and chosen on its remote.
    var onSubtitleUploadChosen: ((String, String?) -> Void)?
    /// Reports the playback position so it can be resumed later.
    var onProgress: ((Double, Double) -> Void)?

    @StateObject private var holder = MPVHolder()
    @Environment(\.scenePhase) private var scenePhase
    @FocusState private var focus: PField?

    @State private var buffering = true
    @State private var controlsVisible = true
    @State private var popup: Popup?
    @State private var scrubMode = false
    @State private var currentTime: Double = 0
    @State private var duration: Double = 0
    @State private var isPaused = false
    @State private var currentQuality: String
    @State private var currentCaption = "off"
    // Track the active video/audio URLs so switching one preserves the other.
    @State private var currentVideoURL: URL
    @State private var currentAudioURL: URL?
    @State private var hideTask: Task<Void, Never>?
    @State private var seekStep: Double = 10
    @State private var lastSeekAt = Date.distantPast
    @State private var scrubTime: Double = 0
    @State private var scrubStart: Double = 0
    @State private var lastLiveSeek = Date.distantPast
    @State private var lastProgressSave = Date.distantPast
    @State private var lastSkippedSegmentID: String?
    @State private var sponsorToast: String?
    @State private var sponsorToastTask: Task<Void, Never>?
    /// Audio/subtitle tracks mpv found inside the file. Torrent releases carry theirs here,
    /// where YouTube hands out separate streams.
    @State private var embeddedTracks: [MPVTrack] = []
    @State private var currentEmbeddedAudio: Int?
    @State private var currentEmbeddedSub: Int?
    /// Subtitle timing offset, in seconds. Release subs are often cut for a different version.
    @State private var subtitleDelay: Double = 0
    @State private var fileLoaded = false
    /// `externalSubtitle`, kept as state: mpv's file-loaded callback is the closure from the
    /// player's first render, which still sees that render's properties — so a subtitle that
    /// arrived before the file opened (any cache hit) was never put on.
    @State private var externalSubtitleFile: URL?
    /// Subtitle files shown during this watch, and which of them is on (`ExternalSubtitleInfo.id`).
    @State private var externals: [(info: ExternalSubtitleInfo, file: URL)] = []
    @State private var currentExternal: String?
    @State private var subtitleResults: [SubtitleResult] = []
    @State private var isSearchingSubtitles = false
    @State private var subtitleSearchError: String?
    @State private var downloadingSubtitleID: Int?
    /// Editable search term. Starts from the file's name, because a release name often isn't
    /// what the subtitle is filed under — especially for non-English titles.
    @State private var subtitleQuery = ""
    @State private var hasSearchedOnce = false

    // Tap-to-skip: a burst of taps on one side of the touch surface.
    @State private var tapSide = 0            // -1 back, +1 forward
    @State private var tapCount = 0
    @State private var lastTapAt = Date.distantPast
    @State private var skipHint: (side: Int, seconds: Int)?
    @State private var hintTask: Task<Void, Never>?
    @State private var remoteToken: UUID?

    /// Offsets applied as taps continue: double-tap = 10s, then 30, 60, 120.
    private static let skipSteps: [Double] = [10, 30, 60, 120]
    /// Taps further apart than this start a new burst.
    private static let tapBurstWindow: TimeInterval = 1.2

    private let ticker = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

    init(source: MPVSource,
         title: String,
         channel: String = "",
         thumbnailURL: URL? = nil,
         qualities: [PlayerQuality] = [],
         captions: [Caption] = [],
         audioTracks: [AudioTrack] = [],
         sponsorSegments: [SponsorSegment] = [],
         anonymousNowPlaying: Bool = false,
         externalSubtitle: URL? = nil,
         externalSubtitleInfo: ExternalSubtitleInfo? = nil,
         loadSubtitle: ((String) async -> URL?)? = nil,
         subtitleDelay: Double = 0,
         statusLine: String? = nil,
         preferredSubtitleLanguages: [String] = [],
         subtitleSearch: SubtitleSearchContext? = nil,
         openSubtitles: OpenSubtitlesAPI? = nil,
         remote: TVRemote.Item? = nil,
         onPlaybackTick: ((Double) -> Bool)? = nil,
         onSubtitleChosen: ((Int, String) -> Void)? = nil,
         onSubtitleDelayChanged: ((Double) -> Void)? = nil,
         rememberedAudioTrack: Int? = nil,
         rememberedSubtitleTrack: Int? = nil,
         onAudioTrackChosen: ((Int) -> Void)? = nil,
         onSubtitleTrackChosen: ((Int, String?) -> Void)? = nil,
         onSubtitleUploadChosen: ((String, String?) -> Void)? = nil,
         onProgress: ((Double, Double) -> Void)? = nil,
         onExit: @escaping () -> Void) {
        self.source = source
        self.title = title
        self.channel = channel
        self.thumbnailURL = thumbnailURL
        self.qualities = qualities
        self.captions = captions
        self.audioTracks = audioTracks
        self.sponsorSegments = sponsorSegments
        self.anonymousNowPlaying = anonymousNowPlaying
        self.externalSubtitle = externalSubtitle
        self.externalSubtitleInfo = externalSubtitleInfo
        self.loadSubtitle = loadSubtitle
        self.statusLine = statusLine
        self.preferredSubtitleLanguages = preferredSubtitleLanguages
        self.subtitleSearch = subtitleSearch
        self.openSubtitles = openSubtitles
        self.remote = remote
        self.onPlaybackTick = onPlaybackTick
        self.onSubtitleChosen = onSubtitleChosen
        self.onSubtitleDelayChanged = onSubtitleDelayChanged
        self.rememberedAudioTrack = rememberedAudioTrack
        self.rememberedSubtitleTrack = rememberedSubtitleTrack
        self.onAudioTrackChosen = onAudioTrackChosen
        self.onSubtitleTrackChosen = onSubtitleTrackChosen
        self.onSubtitleUploadChosen = onSubtitleUploadChosen
        self.onProgress = onProgress
        self.onExit = onExit
        _subtitleDelay = State(initialValue: subtitleDelay)
        _externalSubtitleFile = State(initialValue: externalSubtitle)
        _currentQuality = State(initialValue: source.label)
        _currentVideoURL = State(initialValue: source.videoURL)
        _currentAudioURL = State(initialValue: source.audioURL)
    }

    private var isLive: Bool { source.isLive }

    // What the system — and so every lock screen in the Home — is told. The player's own UI
    // always shows the real title; only this is held back.
    private var publishedTitle: String { anonymousNowPlaying ? "fTube Player" : title }
    private var publishedChannel: String { anonymousNowPlaying ? "" : channel }
    private var publishedArtwork: URL? { anonymousNowPlaying ? nil : thumbnailURL }
    private var displayTime: Double { scrubMode ? scrubTime : currentTime }
    private var progress: Double { duration > 0 ? min(max(displayTime / duration, 0), 1) : 0 }
    private var scrubberHot: Bool { scrubMode || focus == .scrubber }

    private var embeddedAudio: [MPVTrack] { embeddedTracks.filter { $0.isAudio && !$0.isExternal } }
    private var embeddedSubs: [MPVTrack] { embeddedTracks.filter { $0.isSubtitle && !$0.isExternal } }
    /// Show the Audio button when there's a real choice, from either source.
    private var hasAudioChoice: Bool { audioTracks.count > 1 || embeddedAudio.count > 1 }
    /// Search counts as a choice: a file with no subtitles at all is exactly when you want to
    /// go looking for some, and gating the button on existing tracks hid the only way in.
    private var canSearchSubtitles: Bool { openSubtitles != nil && subtitleSearch != nil }
    private var hasSubtitleChoice: Bool {
        !captions.isEmpty || !embeddedSubs.isEmpty || canSearchSubtitles
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            MPVContainer(source: source, holder: holder,
                         onBuffering: { buffering = $0 },
                         onFileLoaded: handleFileLoaded,
                         onEnd: onExit,
                         onPan: handlePan)
                .ignoresSafeArea()

            if buffering && !scrubMode { ProgressView().scaleEffect(1.6).tint(.white) }
            skipHintOverlay
            sponsorToastOverlay

            if controlsVisible {
                controlBar
            } else {
                // Controls hidden: side taps skip (tvOS reports them as left/right moves);
                // anything else reveals the controls.
                Color.clear
                    .contentShape(Rectangle())
                    .focusable()
                    .focused($focus, equals: .surface)
                    .onMoveCommand { d in
                        switch d {
                        case .left where !isLive: handleSideTap(-1)
                        case .right where !isLive: handleSideTap(1)
                        default: showControls()
                        }
                    }
                    .onTapGesture { showControls() }
                    .onExitCommand { onExit() }
            }

            // Scrub-mode input capture: grabs left/right so focus can't move while scrubbing.
            if scrubMode {
                Color.clear
                    .contentShape(Rectangle())
                    .focusable()
                    .focused($focus, equals: .scrubCapture)
                    .onMoveCommand { d in
                        if d == .left { scrubBy(-1) } else if d == .right { scrubBy(1) }
                    }
                    .onTapGesture { commitScrub() }
                    .onExitCommand { commitScrub() }
            }

            if let popup { popupOverlay(popup) }
        }
        .onPlayPauseCommand { togglePause() }
        .onReceive(ticker) { _ in tick() }
        .onAppear {
            controlsVisible = true
            focus = .play
            scheduleHide()
            startNowPlaying()
        }
        // A remembered subtitle that had to be re-fetched arrives after the file opens.
        .onChange(of: externalSubtitle) { _, file in
            externalSubtitleFile = file
            applyExternalSubtitle(file)
        }
        .onDisappear {
            NowPlaying.shared.end()
            TVRemote.shared.end(remoteToken)
            // Remember where we stopped so the video can be resumed.
            if !isLive { onProgress?(currentTime, duration) }
        }
        // Leaving with the Home button doesn't tear the player down: the view stays in the
        // hierarchy, so `onDisappear` never runs, and `UIBackgroundModes = audio` — which is
        // there so Now Playing and the Control Centre transport work — happily keeps mpv
        // playing to an empty room. Pause explicitly instead.
        .onChange(of: scenePhase) { _, phase in
            guard phase == .background else { return }   // .inactive is transient; ignore it
            if !isPaused {
                holder.controller?.pause()
                isPaused = true
                NowPlaying.shared.update(elapsed: currentTime, duration: duration, isPaused: true)
                TVRemote.shared.update(position: currentTime, duration: duration, paused: true, buffering: false)
            }
            // Save position here too: a suspended app can be killed without warning, and
            // `onDisappear` would then never run.
            if !isLive { onProgress?(currentTime, duration) }
        }
    }

    // MARK: - Control bar

    private var controlBar: some View {
        VStack(spacing: 0) {
            Spacer()
            VStack(alignment: .leading, spacing: 24) {
                Text(title)
                    .font(.system(size: 42, weight: .bold))
                    .lineLimit(1)
                    .shadow(color: .black.opacity(0.5), radius: 6, y: 1)

                if let statusLine {
                    Text(statusLine)
                        .font(.system(size: 24, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.7))
                        .shadow(color: .black.opacity(0.5), radius: 4, y: 1)
                }

                if isLive {
                    HStack(spacing: 12) {
                        Circle().fill(.red).frame(width: 16, height: 16)
                        Text("LIVE").font(.title3.weight(.bold))
                        Spacer()
                        Text(source.label).font(.callout).foregroundStyle(.white.opacity(0.6))
                    }
                } else {
                    VStack(spacing: 12) {
                        Button { toggleScrub() } label: { progressBar }
                            .buttonStyle(.plain)
                            .focused($focus, equals: .scrubber)
                        HStack(spacing: 12) {
                            Text(timeString(displayTime))
                                .foregroundStyle(scrubberHot ? .white : .white.opacity(0.7))
                            Spacer()
                            if scrubberHot {
                                Text(scrubMode ? "◀ ▶ scrub · click to set" : "click to scrub")
                                    .foregroundStyle(.white.opacity(0.55))
                                Spacer()
                            }
                            Text(timeString(duration)).foregroundStyle(.white.opacity(0.7))
                        }
                        .font(.callout.monospacedDigit())
                    }
                }

                HStack(spacing: 18) {
                    iconButton(isPaused ? "play.fill" : "pause.fill", .play) { togglePause() }
                    if !qualities.isEmpty {
                        textButton("Quality", .quality) { openPopup(.quality) }
                    }
                    if hasAudioChoice {
                        textButton("Audio", .audio) { openPopup(.audio) }
                    }
                    if hasSubtitleChoice {
                        textButton("Subtitles", .subtitles) {
                            if captions.isEmpty, embeddedSubs.isEmpty, canSearchSubtitles {
                                // Nothing to list — skip the empty popup.
                                if subtitleQuery.isEmpty { subtitleQuery = subtitleSearch?.query ?? "" }
                                openPopup(.subtitleSearch)
                                if !hasSearchedOnce { Task { await searchSubtitles(useHash: true) } }
                            } else {
                                openPopup(.subtitles)
                            }
                        }
                    }
                    Spacer()
                    Text(currentQuality).font(.callout.weight(.medium)).foregroundStyle(.white.opacity(0.6))
                }
            }
            .padding(.horizontal, 80)
            .padding(.top, 170)
            .padding(.bottom, 66)
            .background(
                LinearGradient(colors: [.clear, .black.opacity(0.35), .black.opacity(0.7), .black.opacity(0.95)],
                               startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea()
            )
        }
        .transition(.opacity)
        .onExitCommand { hideControls() }
    }

    private var progressBar: some View {
        let barHeight: CGFloat = scrubMode ? 12 : 7
        let knob: CGFloat = scrubMode ? 28 : (scrubberHot ? 22 : 0)
        return GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(scrubberHot ? 0.3 : 0.22)).frame(height: barHeight)
                Capsule().fill(.white).frame(width: max(barHeight, w * progress), height: barHeight)
                if knob > 0 {
                    Circle().fill(.white)
                        .frame(width: knob, height: knob)
                        .offset(x: w * progress - knob / 2)
                        .shadow(color: .black.opacity(0.45), radius: 4, y: 1)
                }
            }
            .frame(height: 30, alignment: .center)
        }
        .frame(height: 30)
        .frame(maxWidth: .infinity)
        .animation(.easeOut(duration: 0.15), value: scrubberHot)
        .animation(.easeOut(duration: 0.15), value: scrubMode)
    }

    private func iconButton(_ systemName: String, _ target: PField, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName).font(.title3).frame(width: 46, height: 26).padding(12)
        }
        .buttonStyle(.card)
        .focused($focus, equals: target)
    }

    private func textButton(_ label: String, _ target: PField, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(.callout.weight(.medium)).padding(.horizontal, 24).padding(.vertical, 14)
        }
        .buttonStyle(.card)
        .focused($focus, equals: target)
    }

    // MARK: - Popups

    private func popupOverlay(_ p: Popup) -> some View {
        VStack {
            Spacer()
            HStack { popupCard(p); Spacer() }
                .padding(.leading, 40)
                .padding(.bottom, 210)
        }
    }

    @ViewBuilder
    private func popupCard(_ p: Popup) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(popupTitle(p))
                .font(.headline).foregroundStyle(.secondary).padding(.bottom, 4)
            ScrollView {
                VStack(spacing: 4) {
                    switch p {
                    case .quality:
                        ForEach(qualities) { q in
                            popupRow(q.label, selected: q.label == currentQuality, id: q.id) { selectQuality(q) }
                        }
                    case .audio:
                        // Embedded tracks when the file carries them, otherwise the separate
                        // streams Invidious provides.
                        if embeddedAudio.count > 1 {
                            ForEach(embeddedAudio) { track in
                                popupRow(track.displayName,
                                         selected: track.id == currentEmbeddedAudio,
                                         id: "a\(track.id)") { selectEmbeddedAudio(track) }
                            }
                        } else {
                            ForEach(audioTracks) { track in
                                popupRow(track.displayName,
                                         selected: track.url == currentAudioURL,
                                         id: track.id.absoluteString) { selectAudio(track) }
                            }
                        }
                    case .subtitleSearch:
                        // Editable: the release name frequently isn't the title it's filed
                        // under, so being able to type the real one matters.
                        HStack(spacing: 12) {
                            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                            TextField("Film or show name", text: $subtitleQuery)
                                .autocorrectionDisabled()
                                .onSubmit { Task { await searchSubtitles(useHash: false) } }
                        }
                        .padding(.vertical, 6)
                        popupRow("Search for “\(subtitleQuery)”", selected: false, id: "go") {
                            Task { await searchSubtitles(useHash: false) }
                        }
                        Divider().padding(.vertical, 4)

                        if isSearchingSubtitles {
                            HStack(spacing: 12) { ProgressView(); Text("Searching…") }
                                .padding(.vertical, 10)
                        } else if let subtitleSearchError {
                            Text(subtitleSearchError)
                                .font(.callout)
                                .foregroundStyle(.orange)
                                .padding(.vertical, 10)
                        } else if subtitleResults.isEmpty {
                            Text("Nothing found for this file.")
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 10)
                        } else {
                            ForEach(subtitleResults) { result in
                                popupRow("\(result.languageName) — \(result.subtitle)",
                                         selected: downloadingSubtitleID == result.id,
                                         id: "os\(result.id)") {
                                    Task { await useSubtitle(result) }
                                }
                            }
                        }
                    case .subtitles:
                        popupRow("Off", selected: currentCaption == "off" && currentEmbeddedSub == nil,
                                 id: "off") { selectCaption(nil) }
                        ForEach(embeddedSubs) { track in
                            popupRow(track.displayName,
                                     selected: track.id == currentEmbeddedSub,
                                     id: "s\(track.id)") { selectEmbeddedSub(track) }
                        }
                        ForEach(captions) { c in
                            popupRow(c.label, selected: c.id == currentCaption, id: c.id) { selectCaption(c) }
                        }

                        if canSearchSubtitles {
                            Divider().padding(.vertical, 6)
                            popupRow("Search online…", selected: false, id: "search") {
                                if subtitleQuery.isEmpty {
                                    subtitleQuery = subtitleSearch?.query ?? ""
                                }
                                openPopup(.subtitleSearch)
                                // The first look uses the file hash, which needs no typing and
                                // is exact when it hits.
                                if !hasSearchedOnce { Task { await searchSubtitles(useHash: true) } }
                            }
                        }

                        if currentCaption != "off" || currentEmbeddedSub != nil {
                            Divider().padding(.vertical, 6)
                            Text(delayLabel)
                                .font(.callout.weight(.medium))
                                .foregroundStyle(.white.opacity(0.6))
                                .padding(.bottom, 2)
                            // These deliberately leave the popup open: you nudge, watch, nudge.
                            popupRow("Subtitles earlier (−0.5s)", selected: false, id: "delay-") {
                                adjustSubtitleDelay(by: -0.5)
                            }
                            popupRow("Subtitles later (+0.5s)", selected: false, id: "delay+") {
                                adjustSubtitleDelay(by: 0.5)
                            }
                            if subtitleDelay != 0 {
                                popupRow("Reset timing", selected: false, id: "delay0") {
                                    setSubtitleDelay(0)
                                }
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: 520)
        }
        .padding(24)
        .frame(width: 480)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .onExitCommand { closePopup() }
    }

    private func popupRow(_ label: String, selected: Bool, id: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(label).lineLimit(1)
                Spacer()
                if selected { Image(systemName: "checkmark") }
            }
            .frame(maxWidth: .infinity)
        }
        .focused($focus, equals: .option(id))
    }

    // MARK: - Playback state

    /// Publishes this video to the system so Control Centre and the iPhone Remote can drive it.
    private func startNowPlaying() {
        let np = NowPlaying.shared
        np.onPlay = { holder.controller?.play(); isPaused = false }
        np.onPause = { holder.controller?.pause(); isPaused = true }
        np.onTogglePlayPause = { togglePause() }
        np.onSeek = { position in
            holder.controller?.seek(to: position)
            currentTime = position
        }
        np.onSkip = { delta in
            holder.controller?.seek(by: delta)
            currentTime = clampTime(currentTime + delta)
        }
        np.begin(title: publishedTitle, channel: publishedChannel,
                 duration: duration, artworkURL: publishedArtwork)

        // The web page's remote: the same moves, and Stop leaves the player. Each shows the
        // controls for a moment, so whoever is watching sees what just happened.
        if let remote {
            remoteToken = TVRemote.shared.begin(remote, controls: TVRemote.Controls(
                play: { holder.controller?.play(); isPaused = false; poke() },
                pause: { holder.controller?.pause(); isPaused = true; poke() },
                toggle: { togglePause() },
                seek: { position in
                    guard !isLive else { return }
                    holder.controller?.seek(to: position)
                    currentTime = clampTime(position)
                    poke()
                },
                skip: { delta in
                    guard !isLive else { return }
                    holder.controller?.seek(by: delta)
                    currentTime = clampTime(currentTime + delta)
                    poke()
                },
                stop: { onExit() },
                choose: { command in chooseFromRemote(command) }
            ))
        }
    }

    // MARK: - The web page's remote

    /// The menus as the web page's remote shows them. Ids: "a<n>" for the file's own audio
    /// tracks and "s<n>" for its subtitle tracks (counted from 0 in file order, as the library
    /// remembers them), "ya<n>" and "yt<n>" for YouTube's audio tracks and captions, "q<n>" for
    /// qualities, "os<file id>" and "up<id>" for subtitle files, and "off".
    private func remoteTracks() -> [String: Any] {
        var out: [String: Any] = [:]
        if embeddedAudio.count > 1 {
            out["audio"] = embeddedAudio.enumerated().map { i, t -> [String: Any] in
                var entry: [String: Any] = ["id": "a\(i)", "title": t.displayName]
                if let language = t.language { entry["language"] = language }
                if let codec = t.codec { entry["codec"] = codec }
                if t.channels > 0 { entry["channels"] = t.channels }
                return entry
            }
            if let i = embeddedAudio.firstIndex(where: { $0.id == currentEmbeddedAudio }) { out["audioSelected"] = "a\(i)" }
        } else if audioTracks.count > 1 {
            out["audio"] = audioTracks.enumerated().map { i, t in
                ["id": "ya\(i)", "title": t.displayName, "language": t.languageCode] as [String: Any]
            }
            if let i = audioTracks.firstIndex(where: { $0.url == currentAudioURL }) { out["audioSelected"] = "ya\(i)" }
        }
        if qualities.count > 1 {
            out["qualities"] = qualities.enumerated().map { i, q in ["id": "q\(i)", "title": q.label] }
            if let i = qualities.firstIndex(where: { $0.label == currentQuality }) { out["quality"] = "q\(i)" }
        }
        var list: [[String: Any]] = embeddedSubs.enumerated().map { i, t in
            var entry: [String: Any] = ["id": "s\(i)", "title": t.displayName, "kind": "file"]
            if let language = t.language { entry["language"] = language }
            if t.isForced { entry["forced"] = true }
            return entry
        }
        list += captions.enumerated().map { i, c in
            ["id": "yt\(i)", "title": c.label, "language": c.languageCode, "kind": "youtube"] as [String: Any]
        }
        list += externals.map { e in
            var entry: [String: Any] = ["id": e.info.id, "title": e.info.title,
                                        "kind": e.info.id.hasPrefix("up") ? "added" : "opensubtitles"]
            if let language = e.info.language { entry["language"] = language }
            return entry
        }
        out["subtitles"] = list
        let selected: String
        if let i = embeddedSubs.firstIndex(where: { $0.id == currentEmbeddedSub }) {
            selected = "s\(i)"
        } else if let i = captions.firstIndex(where: { $0.id == currentCaption }) {
            selected = "yt\(i)"
        } else if currentCaption != "off", let currentExternal {
            selected = currentExternal
        } else {
            selected = "off"
        }
        out["subtitle"] = selected
        out["delay"] = subtitleDelay
        out["delayable"] = selected != "off"
        out["search"] = loadSubtitle != nil
        return out
    }

    /// A choice made on the web page's remote, handled as if made in the menus here — so it's
    /// remembered the same way.
    private func chooseFromRemote(_ command: RemoteCommand) {
        func number(_ id: String?, _ prefix: String) -> Int? {
            guard let id, id.hasPrefix(prefix) else { return nil }
            return Int(id.dropFirst(prefix.count))
        }
        let id = command.track
        switch command.action {
        case "audio":
            if let n = number(id, "a"), embeddedAudio.indices.contains(n) {
                if embeddedAudio[n].id != currentEmbeddedAudio { selectEmbeddedAudio(embeddedAudio[n]) }
            } else if let n = number(id, "ya"), audioTracks.indices.contains(n) {
                if audioTracks[n].url != currentAudioURL { selectAudio(audioTracks[n]) }
            }
        case "quality":
            if let n = number(id, "q"), qualities.indices.contains(n), qualities[n].label != currentQuality {
                selectQuality(qualities[n])
            }
        case "delay":
            setSubtitleDelay(command.seconds ?? 0)
        case "volume":
            if let volume = command.volume { holder.controller?.volume = volume }
            if let muted = command.muted { holder.controller?.isMuted = muted }
        case "subtitle":
            if let fileID = command.fileId {
                let title = command.label ?? "OpenSubtitles"
                Task { await useRemoteSubtitle(ExternalSubtitleInfo(id: "os\(fileID)", title: title, language: command.language)) }
            } else if let upload = command.upload, upload.allSatisfy(\.isHexDigit) {
                let title = command.label ?? "Your subtitle file"
                Task { await useRemoteSubtitle(ExternalSubtitleInfo(id: "up\(upload)", title: title, language: command.language)) }
            } else if id == "off" {
                selectCaption(nil)
            } else if let n = number(id, "s"), embeddedSubs.indices.contains(n) {
                selectEmbeddedSub(embeddedSubs[n])
            } else if let n = number(id, "yt"), captions.indices.contains(n) {
                selectCaption(captions[n])
            } else if let known = externals.first(where: { $0.info.id == id }) {
                Task { await useRemoteSubtitle(known.info) }
            }
        default:
            return
        }
    }

    /// A subtitle file chosen on the remote: fetched (or reused), shown and remembered.
    private func useRemoteSubtitle(_ info: ExternalSubtitleInfo) async {
        let file: URL
        if let known = externals.first(where: { $0.info.id == info.id }) {
            file = known.file
        } else if let fetched = await loadSubtitle?(info.id) {
            file = fetched
        } else {
            FTLog("remote: couldn't fetch subtitle \(info.id)")
            return
        }
        currentEmbeddedSub = nil
        currentCaption = "online-\(info.id)"
        holder.controller?.addSubtitle(file)
        noteExternal(info, file)
        if info.id.hasPrefix("os"), let fileID = Int(info.id.dropFirst(2)) {
            onSubtitleChosen?(fileID, info.language ?? "")
        } else if info.id.hasPrefix("up") {
            onSubtitleUploadChosen?(String(info.id.dropFirst(2)), info.language)
        }
        if subtitleDelay != 0 { setSubtitleDelay(0) }
        poke()
    }

    /// Lists a subtitle file as the one showing.
    private func noteExternal(_ info: ExternalSubtitleInfo, _ file: URL) {
        externals.removeAll { $0.info.id == info.id }
        externals.append((info, file))
        currentExternal = info.id
    }

    private func tick() {
        guard let c = holder.controller else { return }
        if !scrubMode { currentTime = c.currentTime }
        duration = c.duration
        isPaused = c.isPaused
        c.setPanEnabled(scrubMode) // swipe only scrubs while unlocked
        NowPlaying.shared.update(elapsed: currentTime, duration: duration, isPaused: isPaused)
        TVRemote.shared.update(position: c.currentTime, duration: duration, paused: isPaused, buffering: buffering)
        if remoteToken != nil, fileLoaded {
            TVRemote.shared.setTracks(remoteTracks())
            TVRemote.shared.setPlayer(volume: c.volume, muted: c.isMuted, stream: c.streamInfo())
        }
        skipSponsorIfNeeded()

        // Screen-time only accrues while video is genuinely playing — not paused, not
        // buffering, not scrubbing, and not sitting in a menu.
        if !isPaused && !buffering && !scrubMode && popup == nil {
            if onPlaybackTick?(0.5) == true {
                c.pause()
                isPaused = true
            }
            // Checkpoint the position every few seconds so a crash or power-off still resumes,
            // and re-assert the audio session — mpv can reconfigure it after startup, which
            // drops us as the system's Now Playing app.
            if Date().timeIntervalSince(lastProgressSave) > 5 {
                lastProgressSave = Date()
                if !isLive { onProgress?(currentTime, duration) }
                NowPlaying.shared.activateAudioSession()
            }
        }
    }

    private func togglePause() {
        holder.controller?.togglePause()
        isPaused.toggle()
        poke()
    }

    // MARK: - SponsorBlock

    /// Jumps past a sponsor segment when playback reaches one, and says what it skipped.
    private func skipSponsorIfNeeded() {
        // Never fight a manual scrub, and don't act on live streams.
        guard !sponsorSegments.isEmpty, !scrubMode, !isLive, duration > 0 else { return }
        guard let segment = sponsorSegments.first(where: { $0.contains(currentTime) }),
              segment.id != lastSkippedSegmentID else { return }

        lastSkippedSegmentID = segment.id
        holder.controller?.seek(to: segment.end)
        currentTime = segment.end
        showSponsorToast(segment.category)
    }

    private func showSponsorToast(_ category: SponsorCategory) {
        withAnimation(.easeOut(duration: 0.15)) { sponsorToast = category.title }
        sponsorToastTask?.cancel()
        sponsorToastTask = Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if !Task.isCancelled {
                withAnimation(.easeOut(duration: 0.3)) { sponsorToast = nil }
            }
        }
    }

    @ViewBuilder
    private var sponsorToastOverlay: some View {
        if let sponsorToast {
            VStack {
                HStack(spacing: 12) {
                    Image(systemName: "forward.end.alt.fill")
                    Text("Skipped \(sponsorToast.lowercased())")
                        .font(.callout.weight(.medium))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 26)
                .padding(.vertical, 14)
                .background(Capsule().fill(.black.opacity(0.75)))
                .overlay(Capsule().strokeBorder(.white.opacity(0.2), lineWidth: 1))
                .padding(.top, 120)
                Spacer()
            }
            .transition(.opacity)
            .allowsHitTesting(false)
        }
    }

    // MARK: - Tap to skip

    /// With the controls hidden, a double tap on one side of the remote's touch surface jumps
    /// 10s that way; continuing to tap escalates the jump to 30, 60 then 120.
    ///
    /// tvOS delivers side taps as left/right move commands, so that's what drives this — the
    /// controls deliberately stay hidden while skipping.
    private func handleSideTap(_ side: Int) {
        guard !controlsVisible, popup == nil, !scrubMode, duration > 0 else { return }

        let now = Date()
        let continues = side == tapSide && now.timeIntervalSince(lastTapAt) <= Self.tapBurstWindow
        tapSide = side
        lastTapAt = now
        tapCount = continues ? tapCount + 1 : 1

        // The first tap only arms the burst — the jump starts on the double tap.
        guard tapCount >= 2 else { return }

        let step = Self.skipSteps[min(tapCount - 2, Self.skipSteps.count - 1)]
        let delta = Double(side) * step
        holder.controller?.seek(by: delta)
        currentTime = clampTime(currentTime + delta)
        showSkipHint(side: side, seconds: Int(step))
    }

    private func showSkipHint(side: Int, seconds: Int) {
        withAnimation(.easeOut(duration: 0.12)) { skipHint = (side, seconds) }
        hintTask?.cancel()
        hintTask = Task {
            try? await Task.sleep(nanoseconds: 900_000_000)
            if !Task.isCancelled {
                withAnimation(.easeOut(duration: 0.25)) { skipHint = nil }
            }
        }
    }

    /// Big skip badge on the side being jumped.
    @ViewBuilder
    private var skipHintOverlay: some View {
        if let hint = skipHint {
            HStack {
                if hint.side > 0 { Spacer() }
                VStack(spacing: 8) {
                    Image(systemName: hint.side > 0 ? "goforward" : "gobackward")
                        .font(.system(size: 72, weight: .light))
                    Text("\(hint.seconds)")
                        .font(.system(size: 50, weight: .bold).monospacedDigit())
                }
                .foregroundStyle(.white)
                .frame(width: 220, height: 220)
                .background(Circle().fill(.black.opacity(0.6)))
                .padding(.horizontal, 130)
                if hint.side < 0 { Spacer() }
            }
            .transition(.opacity)
            .allowsHitTesting(false)
        }
    }

    // MARK: - Scrubbing

    private func toggleScrub() {
        if scrubMode { commitScrub() } else { enterScrub() }
    }

    private func enterScrub() {
        guard !isLive, duration > 0 else { return }
        scrubMode = true
        scrubTime = currentTime
        scrubStart = currentTime
        withAnimation { controlsVisible = true }
        hideTask?.cancel()
        focus = .scrubCapture
    }

    private func commitScrub() {
        holder.controller?.seek(to: scrubTime)
        currentTime = scrubTime
        scrubMode = false
        focus = .scrubber      // return to the (locked) scrub bar; play state unchanged
        poke()
    }

    /// Discrete left/right scrub with acceleration (used while unlocked).
    private func scrubBy(_ sign: Double) {
        let now = Date()
        seekStep = now.timeIntervalSince(lastSeekAt) < 0.6 ? min(seekStep * 1.6, 120) : 10
        lastSeekAt = now
        scrubTime = clampTime(scrubTime + sign * seekStep)
        if Date().timeIntervalSince(lastLiveSeek) > 0.1 {
            holder.controller?.seek(to: scrubTime)
            lastLiveSeek = Date()
        }
    }

    /// Kinetic swipe scrub (only while unlocked — the pan recognizer is disabled otherwise).
    private func handlePan(_ phase: ScrubPhase, _ tx: CGFloat, _ vx: CGFloat) {
        guard scrubMode, duration > 0 else { return }
        let secPerPoint = min(max(duration / 3200.0, 0.025), 1.0)
        switch phase {
        case .began:
            scrubStart = scrubTime
        case .changed:
            scrubTime = clampTime(scrubStart + Double(tx) * secPerPoint)
            if Date().timeIntervalSince(lastLiveSeek) > 0.12 {
                holder.controller?.seek(to: scrubTime)
                lastLiveSeek = Date()
            }
        case .ended:
            scrubTime = clampTime(scrubStart + Double(tx) * secPerPoint + Double(vx) * secPerPoint * 0.25)
            holder.controller?.seek(to: scrubTime)
        }
    }

    /// Direct accelerating seek used when controls are hidden.
    private func seek(_ sign: Double) {
        let now = Date()
        seekStep = now.timeIntervalSince(lastSeekAt) < 0.6 ? min(seekStep * 1.6, 120) : 10
        lastSeekAt = now
        let delta = sign * seekStep
        holder.controller?.seek(by: delta)
        if duration > 0 { currentTime = min(max(currentTime + delta, 0), duration) }
        poke()
    }

    private func clampTime(_ t: Double) -> Double { min(max(t, 0), duration) }

    // MARK: - Options

    private func popupTitle(_ p: Popup) -> String {
        switch p {
        case .quality: return "Quality"
        case .audio: return "Audio Language"
        case .subtitles: return "Subtitles"
        case .subtitleSearch: return "Search Subtitles"
        }
    }

    private func openPopup(_ p: Popup) {
        hideTask?.cancel()
        withAnimation { popup = p }
        switch p {
        case .quality: focus = .option(qualities.first?.id ?? "off")
        case .audio:
            focus = .option(embeddedAudio.count > 1
                            ? "a\(embeddedAudio[0].id)"
                            : (audioTracks.first?.id.absoluteString ?? "off"))
        case .subtitles: focus = .option("off")
        case .subtitleSearch: focus = .option(subtitleResults.first.map { "os\($0.id)" } ?? "off")
        }
    }

    private func closePopup() {
        let p = popup
        withAnimation { popup = nil }
        switch p {
        case .quality: focus = .quality
        case .audio: focus = .audio
        default: focus = .subtitles
        }
        poke()
    }

    private func selectQuality(_ q: PlayerQuality) {
        currentQuality = q.label
        currentVideoURL = q.videoURL
        // Keep whatever audio language is playing rather than reverting to the default.
        reloadStreams()
        withAnimation { popup = nil }
        focus = .quality
        poke()
    }

    private func selectEmbeddedAudio(_ track: MPVTrack) {
        currentEmbeddedAudio = track.id
        holder.controller?.selectAudioTrack(id: track.id)
        if let index = embeddedAudio.firstIndex(of: track) { onAudioTrackChosen?(index) }
        withAnimation { popup = nil }
        focus = .audio
        poke()
    }

    /// Looks up subtitles for this file, preferring a hash match over the release name.
    private func searchSubtitles(useHash: Bool) async {
        guard let api = openSubtitles, let context = subtitleSearch else { return }
        isSearchingSubtitles = true
        hasSearchedOnce = true
        subtitleSearchError = nil
        subtitleResults = []
        defer { isSearchingSubtitles = false }

        var hash: String?
        if useHash, let url = context.streamURL, context.fileSize > 0 {
            hash = await MovieHash.compute(url: url, fileSize: context.fileSize)
        }
        let typed = subtitleQuery.trimmingCharacters(in: .whitespaces)
        do {
            var found = try await api.search(hash: hash, query: hash == nil ? typed : nil,
                                             languages: preferredSubtitleLanguages)
            // A hash that OpenSubtitles doesn't know returns nothing; fall back to the name.
            if found.isEmpty, !typed.isEmpty {
                found = try await api.search(hash: nil, query: typed,
                                             languages: preferredSubtitleLanguages)
            }
            subtitleResults = Array(found.prefix(20))
        } catch {
            subtitleSearchError = error.localizedDescription
        }
    }

    /// Downloads a chosen subtitle and hands the file to mpv.
    private func useSubtitle(_ result: SubtitleResult) async {
        guard let api = openSubtitles else { return }
        downloadingSubtitleID = result.id
        defer { downloadingSubtitleID = nil }
        do {
            let file = try await api.downloadSubtitleFile(fileID: result.id)
            currentEmbeddedSub = nil
            currentCaption = "online-\(result.id)"
            holder.controller?.addSubtitle(file)
            noteExternal(ExternalSubtitleInfo(id: "os\(result.id)", title: "\(result.languageName) — \(result.subtitle)",
                                              language: result.language), file)
            onSubtitleChosen?(result.id, result.language)
            // A different file brings its own timing.
            if subtitleDelay != 0 { setSubtitleDelay(0) }
            withAnimation { popup = nil }
            focus = .subtitles
            poke()
        } catch {
            subtitleSearchError = error.localizedDescription
        }
    }

    private var delayLabel: String {
        if subtitleDelay == 0 { return "Timing: in sync" }
        return String(format: "Timing: %+.1fs", subtitleDelay)
    }

    private func adjustSubtitleDelay(by amount: Double) {
        setSubtitleDelay(subtitleDelay + amount)
    }

    private func setSubtitleDelay(_ value: Double) {
        subtitleDelay = (value * 10).rounded() / 10     // keep it to one decimal
        holder.controller?.subtitleDelay = subtitleDelay
        onSubtitleDelayChanged?(subtitleDelay)
        poke()      // keep the controls up while adjusting
    }

    private func selectEmbeddedSub(_ track: MPVTrack) {
        currentEmbeddedSub = track.id
        currentExternal = nil
        currentCaption = "off"      // an embedded track and an external file are exclusive
        holder.controller?.selectSubtitleTrack(id: track.id)
        if let index = embeddedSubs.firstIndex(of: track) {
            onSubtitleTrackChosen?(index, track.language)
            // A different track brings its own timing.
            if subtitleDelay != 0 { setSubtitleDelay(0) }
        }
        withAnimation { popup = nil }
        focus = .subtitles
        poke()
    }

    private func selectAudio(_ track: AudioTrack) {
        currentAudioURL = track.url
        reloadStreams()
        withAnimation { popup = nil }
        focus = .audio
        poke()
    }

    /// Reloads mpv with the current video+audio pair, resuming where we left off.
    private func reloadStreams() {
        holder.controller?.reload(videoURL: currentVideoURL, audioURL: currentAudioURL, startAt: currentTime)
        buffering = true
    }

    /// Once mpv has the file open we know the duration, and mpv has finished setting up audio —
    /// so refresh Now Playing and re-assert the session, then restore any chosen subtitle.
    private func handleFileLoaded() {
        NowPlaying.shared.activateAudioSession()
        NowPlaying.shared.begin(title: publishedTitle, channel: publishedChannel,
                                duration: holder.controller?.duration ?? duration,
                                artworkURL: publishedArtwork)
        // Tracks only exist once the container is parsed.
        embeddedTracks = holder.controller?.tracks() ?? []
        currentEmbeddedAudio = embeddedAudio.first(where: \.isSelected)?.id
        currentEmbeddedSub = embeddedSubs.first(where: \.isSelected)?.id
        // The audio track chosen for this item before, here or on another screen.
        if let index = rememberedAudioTrack, embeddedAudio.indices.contains(index) {
            currentEmbeddedAudio = embeddedAudio[index].id
            holder.controller?.selectAudioTrack(id: embeddedAudio[index].id)
            FTLog("tracks: remembered audio \(index): \(embeddedAudio[index].displayName)")
        }
        fileLoaded = true
        // The timing kept with the item (or set before a reload).
        if subtitleDelay != 0 { holder.controller?.subtitleDelay = subtitleDelay }
        // A subtitle chosen for this item before wins over picking one by language.
        if !applyRememberedSubtitleTrack(), !applyExternalSubtitle() { autoSelectSubtitleLanguage() }
        if !embeddedTracks.isEmpty {
            FTLog("mpv: \(embeddedAudio.count) audio, \(embeddedSubs.count) subtitle track(s) in file")
        }
        reapplySubtitleIfNeeded()
    }

    /// Turns on a subtitle track in a preferred language when the file carries one and nothing
    /// is already selected — otherwise a release with Turkish subs starts with them off.
    private func autoSelectSubtitleLanguage() {
        guard currentEmbeddedSub == nil, currentCaption == "off", !embeddedSubs.isEmpty else { return }
        for code in preferredSubtitleLanguages {
            if let match = embeddedSubs.first(where: { $0.language?.lowercased().hasPrefix(code) == true }) {
                currentEmbeddedSub = match.id
                holder.controller?.selectSubtitleTrack(id: match.id)
                FTLog("subs: auto-selected \(match.displayName)")
                return
            }
        }
    }

    /// Turns on the file's own subtitle track remembered for this item.
    private func applyRememberedSubtitleTrack() -> Bool {
        guard let index = rememberedSubtitleTrack, embeddedSubs.indices.contains(index),
              currentCaption == "off" else { return false }
        currentEmbeddedSub = embeddedSubs[index].id
        holder.controller?.selectSubtitleTrack(id: embeddedSubs[index].id)
        FTLog("tracks: remembered subtitle \(index): \(embeddedSubs[index].displayName)")
        return true
    }

    /// Loads the remembered subtitle, if there is one and nothing else was chosen.
    @discardableResult
    private func applyExternalSubtitle(_ file: URL? = nil) -> Bool {
        guard fileLoaded, let file = file ?? externalSubtitleFile, currentCaption == "off" else { return false }
        currentEmbeddedSub = nil
        currentCaption = "remembered"
        holder.controller?.addSubtitle(file)
        if let info = externalSubtitleInfo { noteExternal(info, file) }
        return true
    }

    /// `loadfile` drops external subtitles, so re-attach the chosen one after a reload.
    private func reapplySubtitleIfNeeded() {
        guard currentCaption != "off",
              let caption = captions.first(where: { $0.id == currentCaption }) else { return }
        holder.controller?.addSubtitle(caption.url)
    }

    private func selectCaption(_ c: Caption?) {
        currentExternal = nil
        if let c {
            currentCaption = c.id
            holder.controller?.addSubtitle(c.url)
        } else {
            currentCaption = "off"
            currentEmbeddedSub = nil
            holder.controller?.disableSubtitles()
        }
        withAnimation { popup = nil }
        focus = .subtitles
        poke()
    }

    // MARK: - Visibility

    private func showControls() {
        withAnimation { controlsVisible = true }
        if focus == .surface || focus == nil { focus = .play }
        scheduleHide()
    }

    private func hideControls() {
        guard !scrubMode else { commitScrub(); return }
        hideTask?.cancel()
        withAnimation { controlsVisible = false }
        focus = .surface
    }

    private func poke() {
        withAnimation { controlsVisible = true }
        scheduleHide()
    }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 5 * 1_000_000_000)
            if !Task.isCancelled && !isPaused && popup == nil && !scrubMode {
                withAnimation { controlsVisible = false }
                focus = .surface
            }
        }
    }

    private func timeString(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let t = Int(seconds)
        let h = t / 3600, m = (t % 3600) / 60, s = t % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

private struct MPVContainer: UIViewControllerRepresentable {
    let source: MPVSource
    let holder: MPVHolder
    let onBuffering: (Bool) -> Void
    let onFileLoaded: () -> Void
    let onEnd: () -> Void
    let onPan: (ScrubPhase, CGFloat, CGFloat) -> Void

    func makeUIViewController(context: Context) -> MPVMetalViewController {
        let vc = MPVMetalViewController()
        vc.playURL = source.videoURL
        vc.audioURL = source.audioURL
        vc.startAt = source.startAt
        vc.onBuffering = onBuffering
        vc.onFileLoaded = {
            onBuffering(false)
            onFileLoaded()
        }
        vc.onEndFile = onEnd
        vc.onPan = onPan
        holder.controller = vc
        FTLog("mpv loading \(source.label): \(source.videoURL.absoluteString.prefix(80))" + (source.audioURL != nil ? " (+audio)" : ""))
        return vc
    }

    func updateUIViewController(_ vc: MPVMetalViewController, context: Context) {}

    static func dismantleUIViewController(_ vc: MPVMetalViewController, coordinator: ()) {
        vc.stop()
    }
}
