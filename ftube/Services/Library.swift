import Foundation
import Combine

/// Per-profile watch history, saved and liked videos, follows, blocks, resume points and
/// searches.
///
/// Storage is `UserDefaults`, which is the durable local store on tvOS — files written to
/// Application Support / Documents are treated as purgeable there and can be dropped by the
/// system. Keys are namespaced by profile id so each viewer keeps their own lists. To stay well
/// under tvOS's UserDefaults size budget we keep related-video data only for the most recent
/// entries (Home only needs recommendations from recent watches).
///
/// Every change is also handed to `SyncEngine`, and changes made on other TVs come back in
/// through `applyRemote` — for any profile, not only the one in use.
final class Library: ObservableObject, SyncParticipant {
    @Published private(set) var history: [Video] = []
    @Published private(set) var saved: [Video] = []
    /// Videos this profile gave a thumbs-up.
    @Published private(set) var liked: [Video] = []
    /// Channels this profile follows. Followed channels drive the Channels tab and the
    /// "From <channel>" rows on Home.
    @Published private(set) var followed: [Channel] = []
    /// Channels this profile never wants to see again.
    @Published private(set) var blockedChannels: [Channel] = []
    /// Individual videos hidden from every list.
    @Published private(set) var blockedVideoIDs: Set<String> = []
    /// When each video was last watched, so History can be filtered by period.
    @Published private(set) var watchedDates: [String: Date] = [:]
    /// Past search terms, most recent first.
    ///
    /// Kept per profile and individually erasable: a search term says as much about what you
    /// watch as the watch itself does.
    @Published private(set) var searchHistory: [String] = []
    /// Playback position per video id, for "continue where you left off".
    @Published private(set) var resumePositions: [String: Double] = [:]

    /// The profile these lists belong to.
    private(set) var profileID: UUID?

    /// The profiles on this TV, whose lists are offered when joining a sync server.
    var profileIDs: () -> [UUID] = { [] }

    private let defaults = UserDefaults.standard
    private var sync: SyncEngine { SyncEngine.shared }
    private let maxHistory = 200
    /// Keep recommendations for this many recent history items; strip from older ones.
    private static let relatedKeep = 12

    init(profileID: UUID? = nil) {
        load(profile: profileID)
    }

    /// Points the library at a different profile, reloading its lists.
    func load(profile id: UUID?) {
        profileID = id
        let lists = id.map(Self.read) ?? Lists()
        show(lists)
        if let id {
            let storedSearches = lists.searchHistory
            searchHistory = Self.collapsingPrefixes(storedSearches)
            if searchHistory != storedSearches {
                defaults.set(searchHistory, forKey: Kind.searchHistory.key(id))
            }
        }
    }

    // MARK: - Resume ("continue where you left off")

    /// Ignore the very start and the tail end — those aren't worth resuming.
    private let resumeMinimum: Double = 20
    private let resumeTailMargin: Double = 45

    /// Where to pick a video up, if it's worth resuming.
    func resumePosition(for videoID: String) -> Double? {
        guard let seconds = resumePositions[videoID], seconds >= resumeMinimum else { return nil }
        return seconds
    }

    /// Records progress; clears the entry once the video is effectively finished.
    func saveResume(videoID: String, seconds: Double, duration: Double) {
        guard let profileID, duration > 0 else { return }
        let key = SyncSchema.item(profileID, videoID)
        if seconds < resumeMinimum || seconds > duration - resumeTailMargin {
            guard resumePositions[videoID] != nil else { return }
            resumePositions.removeValue(forKey: videoID)
            sync.delete(SyncSchema.resume, key, soon: false)
        } else {
            resumePositions[videoID] = seconds
            sync.put(SyncSchema.resume, key, SyncSchema.ResumeValue(seconds: seconds), soon: false)
        }
        defaults.set(resumePositions, forKey: Kind.resume.key(profileID))
    }

    func clearResume(videoID: String) {
        guard let profileID else { return }
        resumePositions.removeValue(forKey: videoID)
        defaults.set(resumePositions, forKey: Kind.resume.key(profileID))
        sync.delete(SyncSchema.resume, SyncSchema.item(profileID, videoID))
    }

    /// Fraction watched, for the progress bar on cards.
    func watchedFraction(for video: Video) -> Double? {
        guard let seconds = resumePositions[video.id], video.lengthSeconds > 0 else { return nil }
        return min(max(seconds / Double(video.lengthSeconds), 0), 1)
    }

    // MARK: - Following

    func isFollowing(channelID: String) -> Bool {
        followed.contains { $0.id == channelID }
    }

    func follow(_ channel: Channel) {
        guard let profileID, !isFollowing(channelID: channel.id) else { return }
        followed.insert(channel, at: 0)
        Self.writeJSON(followed, Kind.followed.key(profileID))
        sync.put(SyncSchema.followed, SyncSchema.item(profileID, channel.id),
                 SyncSchema.ChannelValue(channel: WireChannel(channel)))
    }

    func unfollow(channelID: String) {
        guard let profileID else { return }
        followed.removeAll { $0.id == channelID }
        Self.writeJSON(followed, Kind.followed.key(profileID))
        sync.delete(SyncSchema.followed, SyncSchema.item(profileID, channelID))
    }

    func toggleFollow(_ channel: Channel) {
        isFollowing(channelID: channel.id) ? unfollow(channelID: channel.id) : follow(channel)
    }

    // MARK: - Blocking

    func isBlocked(channelID: String) -> Bool {
        blockedChannels.contains { $0.id == channelID }
    }

    /// True when a video should be hidden — either it, or its channel, is blocked.
    func isBlocked(_ video: Video) -> Bool {
        blockedVideoIDs.contains(video.id) || isBlocked(channelID: video.authorID)
    }

    /// Removes anything blocked from a list, for use wherever videos are shown.
    func removingBlocked(_ videos: [Video]) -> [Video] {
        guard !blockedChannels.isEmpty || !blockedVideoIDs.isEmpty else { return videos }
        return videos.filter { !isBlocked($0) }
    }

    func blockChannel(_ channel: Channel) {
        guard let profileID, !isBlocked(channelID: channel.id) else { return }
        blockedChannels.append(channel)
        Self.writeJSON(blockedChannels, Kind.blockedChannels.key(profileID))
        sync.put(SyncSchema.blockedChannel, SyncSchema.item(profileID, channel.id),
                 SyncSchema.ChannelValue(channel: WireChannel(channel)))
        // A blocked channel shouldn't stay in the followed list.
        if isFollowing(channelID: channel.id) { unfollow(channelID: channel.id) }
    }

    func unblockChannel(id: String) {
        guard let profileID else { return }
        blockedChannels.removeAll { $0.id == id }
        Self.writeJSON(blockedChannels, Kind.blockedChannels.key(profileID))
        sync.delete(SyncSchema.blockedChannel, SyncSchema.item(profileID, id))
    }

    func blockVideo(id: String) {
        guard let profileID else { return }
        blockedVideoIDs.insert(id)
        defaults.set(Array(blockedVideoIDs), forKey: Kind.blockedVideos.key(profileID))
        sync.put(SyncSchema.blockedVideo, SyncSchema.item(profileID, id), SyncSchema.FlagValue())
    }

    func unblockVideo(id: String) {
        guard let profileID else { return }
        blockedVideoIDs.remove(id)
        defaults.set(Array(blockedVideoIDs), forKey: Kind.blockedVideos.key(profileID))
        sync.delete(SyncSchema.blockedVideo, SyncSchema.item(profileID, id))
    }

    // MARK: - History

    /// Record a watch. Moves an existing entry to the front (most recent first).
    ///
    /// A torrent started from search, the queue or another device arrives with a bare ref, so
    /// what was learned about it before (its subtitle and delay, artwork, length) carries over.
    func recordWatch(_ video: Video) {
        guard let profileID else { return }
        let video = withMemory(video)
        history.removeAll { $0.id == video.id }
        history.insert(video, at: 0)
        if history.count > maxHistory { history = Array(history.prefix(maxHistory)) }
        let now = Date()
        watchedDates[video.id] = now
        Self.writeDates(watchedDates, profileID)
        persistHistory()
        publishHistory(profileID, video, at: now)
    }

    private func publishHistory(_ profile: UUID, _ video: Video, at date: Date?, soon: Bool = true) {
        let watchedAt = date.map { Int64($0.timeIntervalSince1970 * 1000) } ?? 1
        sync.put(SyncSchema.history, SyncSchema.item(profile, video.id),
                 SyncSchema.HistoryValue(video: WireVideo(video), watchedAt: watchedAt), soon: soon)
    }

    /// Wipes history *and* every saved playback position — "clear" should leave nothing behind.
    func clearHistory() {
        let keptIDs = Set(saved.map(\.id) + liked.map(\.id))
        for video in history where !keptIDs.contains(video.id) {
            Self.removeSubtitleFiles(video.torrent)
            if let thumbnail = video.thumbnailURL { ThumbnailStore.shared.forget(thumbnail) }
        }
        if let profileID {
            for item in Set(history.map(\.id)).union(watchedDates.keys) {
                sync.delete(SyncSchema.history, SyncSchema.item(profileID, item))
            }
            for item in resumePositions.keys {
                sync.delete(SyncSchema.resume, SyncSchema.item(profileID, item))
            }
        }
        history = []
        if let profileID {
            resumePositions = [:]
            watchedDates = [:]
            defaults.set(resumePositions, forKey: Kind.resume.key(profileID))
            defaults.removeObject(forKey: Kind.watchedDates.key(profileID))
        }
        persistHistory()
    }

    // MARK: - Saved and liked

    func isSaved(_ video: Video) -> Bool {
        saved.contains { $0.id == video.id }
    }

    func toggleSaved(_ video: Video) {
        guard let profileID else { return }
        let key = SyncSchema.item(profileID, video.id)
        if isSaved(video) {
            saved.removeAll { $0.id == video.id }
            sync.delete(SyncSchema.saved, key)
        } else {
            saved.insert(video.strippingRelated, at: 0)
            sync.put(SyncSchema.saved, key, SyncSchema.VideoValue(video: WireVideo(video, related: false)))
        }
        // Saved list never needs related videos.
        Self.writeJSON(saved, Kind.saved.key(profileID))
    }

    func isLiked(_ video: Video) -> Bool {
        liked.contains { $0.id == video.id }
    }

    func toggleLiked(_ video: Video) {
        guard let profileID else { return }
        let key = SyncSchema.item(profileID, video.id)
        if isLiked(video) {
            liked.removeAll { $0.id == video.id }
            sync.delete(SyncSchema.liked, key)
        } else {
            liked.insert(video.strippingRelated, at: 0)
            sync.put(SyncSchema.liked, key, SyncSchema.VideoValue(video: WireVideo(video, related: false)))
        }
        Self.writeJSON(liked, Kind.liked.key(profileID))
    }

    // MARK: - Separating the two sources

    /// History from YouTube only.
    ///
    /// Everything that talks to Invidious must read this rather than `history`: sending a
    /// torrent-derived id to the YouTube side would leak what's being watched here, and
    /// recommendations are built by asking Invidious about each history entry.
    var youtubeHistory: [Video] { history.filter { !$0.isTorrent } }

    /// Torrent items only, for views that keep the two apart.
    var torrentHistory: [Video] { history.filter(\.isTorrent) }

    /// Forgets an item completely: the history entry, where it was left, when it was watched,
    /// and any subtitle bound to it. The caller drops the torrent from the server, which is the
    /// last place a trace would remain.
    func erase(_ video: Video) {
        guard let profileID else { return }
        let wasSaved = isSaved(video)
        let wasLiked = isLiked(video)
        history.removeAll { $0.id == video.id }
        var removedResume: [String] = []
        if resumePositions.removeValue(forKey: video.id) != nil { removedResume.append(video.id) }
        watchedDates.removeValue(forKey: video.id)
        // Older builds keyed torrent resume points by filename rather than item id; sweep any
        // left under this torrent's hash so nothing survives an erase.
        if let hash = video.torrent?.infoHash {
            for key in resumePositions.keys where key.hasPrefix("torrent:\(hash):") {
                resumePositions.removeValue(forKey: key)
                removedResume.append(key)
            }
        }
        saved.removeAll { $0.id == video.id }
        liked.removeAll { $0.id == video.id }
        // Other watches keep the suggestions they came with, and the erased video is usually
        // among them — it was most likely picked from one. Left there it would keep showing up
        // under "Because You Watched" and in recommendations.
        var pruned: [Video] = []
        for index in history.indices where history[index].related.contains(where: { $0.id == video.id }) {
            history[index].related.removeAll { $0.id == video.id }
            pruned.append(history[index])
        }

        sync.delete(SyncSchema.history, SyncSchema.item(profileID, video.id))
        for key in removedResume { sync.delete(SyncSchema.resume, SyncSchema.item(profileID, key)) }
        if wasSaved { sync.delete(SyncSchema.saved, SyncSchema.item(profileID, video.id)) }
        if wasLiked { sync.delete(SyncSchema.liked, SyncSchema.item(profileID, video.id)) }
        for entry in pruned { publishHistory(profileID, entry, at: watchedDates[entry.id], soon: false) }

        defaults.set(resumePositions, forKey: Kind.resume.key(profileID))
        Self.writeDates(watchedDates, profileID)
        Self.writeJSON(saved, Kind.saved.key(profileID))
        Self.writeJSON(liked, Kind.liked.key(profileID))
        persistHistory()

        // The cached subtitle file and artwork are the other things on disk with a link to this.
        Self.removeSubtitleFiles(video.torrent)
        if let thumbnail = video.thumbnailURL { ThumbnailStore.shared.forget(thumbnail) }
    }

    /// Deletes a downloaded subtitle from the temporary directory.
    static func removeSubtitleFile(_ fileID: Int) {
        try? FileManager.default.removeItem(at: subtitleCache("\(fileID)"))
    }

    /// Deletes every subtitle file cached for a torrent.
    static func removeSubtitleFiles(_ ref: TorrentRef?) {
        if let fileID = ref?.subtitleFileID { removeSubtitleFile(fileID) }
        if let upload = ref?.subtitleUpload { try? FileManager.default.removeItem(at: subtitleCache("up-\(upload)")) }
    }

    /// Where a subtitle is cached: an OpenSubtitles file id, or "up-<id>" for an added file.
    static func subtitleCache(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("ftube-sub-\(name).srt")
    }

    // MARK: - Search history

    private static let maxSearchHistory = 20

    func recordSearch(_ term: String) {
        let trimmed = term.trimmingCharacters(in: .whitespaces)
        guard profileID != nil, trimmed.count >= 2 else { return }
        // Drop entries this one extends ("mr", "mr nob" when "mr nobody" arrives) as well as
        // exact repeats, so refining a query replaces it rather than piling up beside it.
        searchHistory.removeAll { Self.isPrefix($0, of: trimmed) }
        searchHistory.insert(trimmed, at: 0)
        if searchHistory.count > Self.maxSearchHistory {
            searchHistory = Array(searchHistory.prefix(Self.maxSearchHistory))
        }
        persistSearches()
    }

    /// Case-insensitive, whitespace-trimmed prefix test (an exact match counts).
    private static func isPrefix(_ short: String, of long: String) -> Bool {
        let a = short.trimmingCharacters(in: .whitespaces).lowercased()
        let b = long.lowercased()
        return !a.isEmpty && b.hasPrefix(a)
    }

    /// Removes entries that are merely a prefix of another — cleans up history recorded by
    /// builds that saved every intermediate keystroke.
    private static func collapsingPrefixes(_ terms: [String]) -> [String] {
        terms.filter { term in
            !terms.contains { other in
                other.count > term.trimmingCharacters(in: .whitespaces).count
                    && isPrefix(term, of: other)
            }
        }
    }

    func removeSearch(_ term: String) {
        searchHistory.removeAll { $0 == term }
        persistSearches()
    }

    func clearSearchHistory() {
        searchHistory = []
        persistSearches()
    }

    private func persistSearches() {
        guard let profileID else { return }
        defaults.set(searchHistory, forKey: Kind.searchHistory.key(profileID))
        sync.put(SyncSchema.searches, ProfileWireID.wire(profileID),
                 SyncSchema.TermsValue(terms: searchHistory), soon: false)
    }

    /// Attaches artwork to a library item once it has been looked up.
    func setArtwork(_ url: URL, for itemID: String) {
        var changed = false
        for index in history.indices where history[index].id == itemID {
            history[index].thumbnailURL = url
            changed = true
        }
        for index in saved.indices where saved[index].id == itemID {
            saved[index].thumbnailURL = url
            changed = true
        }
        for index in liked.indices where liked[index].id == itemID {
            liked[index].thumbnailURL = url
            changed = true
        }
        guard changed, let profileID else { return }
        persistHistory()
        Self.writeJSON(saved, Kind.saved.key(profileID))
        Self.writeJSON(liked, Kind.liked.key(profileID))
        republish(itemID)
    }

    /// The torrent details stored for an item: its remembered subtitle and delay.
    func remembered(_ itemID: String) -> TorrentRef? {
        let entry = history.first { $0.id == itemID }
            ?? saved.first { $0.id == itemID }
            ?? liked.first { $0.id == itemID }
        return entry?.torrent
    }

    /// `video` with what the library already knows about the same torrent filled in.
    private func withMemory(_ video: Video) -> Video {
        guard var ref = video.torrent else { return video }
        let known = history.first { $0.id == video.id }
            ?? saved.first { $0.id == video.id }
            ?? liked.first { $0.id == video.id }
        guard let known, let old = known.torrent else { return video }
        var merged = video
        // The stored choice is the latest one: the web page and the other TV write it there.
        if old.hasRememberedSubtitle || old.subtitleDelay != nil {
            ref.subtitleFileID = old.subtitleFileID
            ref.subtitleUpload = old.subtitleUpload
            ref.subtitleLanguage = old.subtitleLanguage
            ref.subtitleDelay = old.subtitleDelay
            ref.subtitleTrack = old.subtitleTrack
        }
        if let audio = old.audioTrack { ref.audioTrack = audio }
        merged.torrent = ref
        if merged.thumbnailURL == nil { merged.thumbnailURL = known.thumbnailURL }
        if merged.lengthSeconds <= 0 { merged.lengthSeconds = known.lengthSeconds }
        if !known.title.isEmpty { merged.title = known.title }
        return merged
    }

    /// Remembers the subtitle chosen for a torrent so replaying it doesn't spend another of the
    /// day's downloads. A new choice starts with no delay.
    func rememberSubtitle(fileID: Int, language: String, for video: Video) {
        updateTorrent(video) {
            $0.subtitleFileID = fileID
            $0.subtitleLanguage = language
            $0.subtitleUpload = nil
            $0.subtitleTrack = nil
            $0.subtitleDelay = nil
        }
    }

    /// Remembers one of the file's own subtitle tracks (counted from 0) as the choice.
    func rememberSubtitleTrack(_ index: Int, language: String?, for video: Video) {
        updateTorrent(video) {
            $0.subtitleTrack = index
            $0.subtitleLanguage = language
            $0.subtitleFileID = nil
            $0.subtitleUpload = nil
            $0.subtitleDelay = nil
        }
    }

    /// Remembers a subtitle file added on the web page (kept on the sync server) as the choice.
    func rememberSubtitleUpload(_ id: String, language: String?, for video: Video) {
        updateTorrent(video) {
            $0.subtitleUpload = id
            $0.subtitleLanguage = language
            $0.subtitleFileID = nil
            $0.subtitleTrack = nil
            $0.subtitleDelay = nil
        }
    }

    /// Remembers which of the file's audio tracks (counted from 0) to play.
    func rememberAudioTrack(_ index: Int, for video: Video) {
        updateTorrent(video) { $0.audioTrack = index }
    }

    /// Remembers how far the subtitle is shifted for a torrent.
    func rememberSubtitleDelay(_ delay: Double, for video: Video) {
        updateTorrent(video) { $0.subtitleDelay = abs(delay) < 0.05 ? nil : delay }
    }

    private func updateTorrent(_ video: Video, _ change: (inout TorrentRef) -> Void) {
        guard video.isTorrent, let profileID else { return }
        var changed = false
        for list in [\Library.history, \Library.saved, \Library.liked] {
            guard let index = self[keyPath: list].firstIndex(where: { $0.id == video.id }),
                  var ref = self[keyPath: list][index].torrent else { continue }
            let before = ref
            change(&ref)
            guard ref != before else { continue }
            self[keyPath: list][index].torrent = ref
            changed = true
        }
        guard changed else { return }
        persistHistory()
        Self.writeJSON(saved, Kind.saved.key(profileID))
        Self.writeJSON(liked, Kind.liked.key(profileID))
        republish(video.id, soon: true)
    }

    /// Sends an item's entries again after its details changed. Artwork can wait for the next
    /// round; a subtitle change goes now, as the web page may be about to play it.
    private func republish(_ itemID: String, soon: Bool = false) {
        guard let profileID else { return }
        let key = SyncSchema.item(profileID, itemID)
        if let entry = history.first(where: { $0.id == itemID }) {
            publishHistory(profileID, entry, at: watchedDates[itemID], soon: soon)
        }
        if let entry = saved.first(where: { $0.id == itemID }) {
            sync.put(SyncSchema.saved, key, SyncSchema.VideoValue(video: WireVideo(entry, related: false)), soon: soon)
        }
        if let entry = liked.first(where: { $0.id == itemID }) {
            sync.put(SyncSchema.liked, key, SyncSchema.VideoValue(video: WireVideo(entry, related: false)), soon: soon)
        }
    }

    /// Channels the user has watched, most-recent first, de-duplicated.
    var watchedChannels: [Channel] {
        var seen = Set<String>()
        var result: [Channel] = []
        for v in youtubeHistory where !v.authorID.isEmpty {
            if seen.insert(v.authorID).inserted {
                result.append(Channel(id: v.authorID, name: v.author, thumbnailURL: v.authorThumbnailURL))
            }
        }
        return result
    }

    // MARK: - Storage

    /// What's kept per profile, and the UserDefaults key each lives under.
    private enum Kind: String, CaseIterable {
        case history, saved, liked, followed, resume, blockedChannels, blockedVideos, watchedDates, searchHistory

        func key(_ id: UUID) -> String { "ftube.\(rawValue).\(id.uuidString)" }
    }

    /// One profile's lists, for working on profiles other than the one in use.
    private struct Lists {
        var history: [Video] = []
        var saved: [Video] = []
        var liked: [Video] = []
        var followed: [Channel] = []
        var blockedChannels: [Channel] = []
        var blockedVideoIDs: Set<String> = []
        var watchedDates: [String: Date] = [:]
        var searchHistory: [String] = []
        var resumePositions: [String: Double] = [:]
    }

    private static func read(_ id: UUID) -> Lists {
        let d = UserDefaults.standard
        let stamps = d.dictionary(forKey: Kind.watchedDates.key(id)) as? [String: Double] ?? [:]
        return Lists(
            history: readJSON(Kind.history.key(id)) ?? [],
            saved: readJSON(Kind.saved.key(id)) ?? [],
            liked: readJSON(Kind.liked.key(id)) ?? [],
            followed: readJSON(Kind.followed.key(id)) ?? [],
            blockedChannels: readJSON(Kind.blockedChannels.key(id)) ?? [],
            blockedVideoIDs: Set(d.stringArray(forKey: Kind.blockedVideos.key(id)) ?? []),
            watchedDates: stamps.mapValues { Date(timeIntervalSince1970: $0) },
            searchHistory: d.stringArray(forKey: Kind.searchHistory.key(id)) ?? [],
            resumePositions: d.dictionary(forKey: Kind.resume.key(id)) as? [String: Double] ?? [:]
        )
    }

    private var current: Lists {
        Lists(history: history, saved: saved, liked: liked, followed: followed, blockedChannels: blockedChannels,
              blockedVideoIDs: blockedVideoIDs, watchedDates: watchedDates, searchHistory: searchHistory,
              resumePositions: resumePositions)
    }

    private func lists(_ id: UUID) -> Lists { id == profileID ? current : Self.read(id) }

    private func show(_ l: Lists) {
        history = l.history
        saved = l.saved
        liked = l.liked
        followed = l.followed
        blockedChannels = l.blockedChannels
        blockedVideoIDs = l.blockedVideoIDs
        watchedDates = l.watchedDates
        searchHistory = l.searchHistory
        resumePositions = l.resumePositions
    }

    private static func write(_ l: Lists, _ id: UUID, _ kinds: Set<Kind>) {
        let d = UserDefaults.standard
        for kind in kinds {
            let key = kind.key(id)
            switch kind {
            case .history: writeJSON(trimmed(l.history), key)
            case .saved: writeJSON(l.saved, key)
            case .liked: writeJSON(l.liked, key)
            case .followed: writeJSON(l.followed, key)
            case .blockedChannels: writeJSON(l.blockedChannels, key)
            case .blockedVideos: d.set(Array(l.blockedVideoIDs), forKey: key)
            case .watchedDates: writeDates(l.watchedDates, id)
            case .searchHistory: d.set(l.searchHistory, forKey: key)
            case .resume: d.set(l.resumePositions, forKey: key)
            }
        }
    }

    private func commit(_ l: Lists, _ id: UUID, _ kinds: Set<Kind>) {
        guard !kinds.isEmpty else { return }
        Self.write(l, id, kinds)
        if id == profileID { show(l) }
    }

    /// Removes all stored data for a deleted profile.
    static func eraseData(for profileID: UUID) {
        for kind in Kind.allCases { UserDefaults.standard.removeObject(forKey: kind.key(profileID)) }
    }

    /// Whether a profile has any lists at all — an untouched default profile has none.
    func hasData(_ id: UUID) -> Bool {
        let l = lists(id)
        return !l.history.isEmpty || !l.saved.isEmpty || !l.liked.isEmpty || !l.followed.isEmpty
            || !l.blockedChannels.isEmpty || !l.blockedVideoIDs.isEmpty || !l.searchHistory.isEmpty
            || !l.resumePositions.isEmpty
    }

    /// Moves a profile's lists to another id, merging into any it already has there.
    func moveData(from: UUID, to: UUID) {
        let source = lists(from)
        var target = lists(to)
        let (merged, dates) = Self.mergeHistory(
            target.history, target.watchedDates,
            source.history.map { ($0, source.watchedDates[$0.id].map(Self.millis) ?? 0) },
            max: maxHistory)
        target.history = merged
        target.watchedDates = dates
        target.saved = Self.distinct(source.saved + target.saved, \.id)
        target.liked = Self.distinct(source.liked + target.liked, \.id)
        target.followed = Self.distinct(source.followed + target.followed, \.id)
        target.blockedChannels = Self.distinct(target.blockedChannels + source.blockedChannels, \.id)
        target.blockedVideoIDs.formUnion(source.blockedVideoIDs)
        target.searchHistory = Array(Self.distinct(source.searchHistory + target.searchHistory, \.self)
            .prefix(Self.maxSearchHistory))
        target.resumePositions = source.resumePositions.merging(target.resumePositions) { _, kept in kept }
        commit(target, to, Set(Kind.allCases))
        Self.eraseData(for: from)
        if from == profileID { show(Lists()) }
    }

    private func persistHistory() {
        guard let profileID else { return }
        Self.writeJSON(Self.trimmed(history), Kind.history.key(profileID))
    }

    private static func trimmed(_ history: [Video]) -> [Video] {
        history.enumerated().map { index, video in index < relatedKeep ? video : video.strippingRelated }
    }

    private static func writeDates(_ dates: [String: Date], _ id: UUID) {
        UserDefaults.standard.set(dates.mapValues(\.timeIntervalSince1970), forKey: Kind.watchedDates.key(id))
    }

    private static func readJSON<T: Decodable>(_ key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private static func writeJSON<T: Encodable>(_ value: T, _ key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    private static func millis(_ date: Date) -> Int64 { Int64(date.timeIntervalSince1970 * 1000) }

    private static func distinct<T, K: Hashable>(_ list: [T], _ id: KeyPath<T, K>) -> [T] {
        var seen = Set<K>()
        return list.filter { seen.insert($0[keyPath: id]).inserted }
    }

    // MARK: - Sync

    private static let itemNamespaces: Set<String> = [
        SyncSchema.history, SyncSchema.resume, SyncSchema.saved, SyncSchema.liked, SyncSchema.followed,
        SyncSchema.blockedChannel, SyncSchema.blockedVideo,
    ]

    func applyRemote(_ records: [SyncRecord]) {
        var byProfile: [UUID: [(String, SyncRecord)]] = [:]
        var order: [UUID] = []
        for r in records {
            let target: (UUID, String)
            if r.ns == SyncSchema.searches {
                guard let id = ProfileWireID.remember(r.key) else { continue }
                target = (id, "")
            } else if Self.itemNamespaces.contains(r.ns) {
                guard let (id, item) = SyncSchema.split(r.key) else { continue }
                target = (id, item)
            } else {
                continue
            }
            if byProfile[target.0] == nil { order.append(target.0) }
            byProfile[target.0, default: []].append((target.1, r))
        }
        for id in order { applyTo(id, byProfile[id] ?? []) }
    }

    private func applyTo(_ id: UUID, _ items: [(String, SyncRecord)]) {
        var l = lists(id)
        var changed = Set<Kind>()
        var watched: [String: (Video, Int64)] = [:]
        var watchedOrder: [String] = []
        for (item, r) in items {
            switch r.ns {
            case SyncSchema.history:
                if r.deleted {
                    watched.removeValue(forKey: item)
                    if l.history.contains(where: { $0.id == item }) || l.watchedDates[item] != nil {
                        l.history.removeAll { $0.id == item }
                        l.watchedDates.removeValue(forKey: item)
                        changed.formUnion([.history, .watchedDates])
                    }
                } else if let h = r.decode(SyncSchema.HistoryValue.self) {
                    if watched[item] == nil { watchedOrder.append(item) }
                    watched[item] = (h.video.video, h.watchedAt)
                }
            case SyncSchema.resume:
                if let seconds = r.decode(SyncSchema.ResumeValue.self)?.seconds {
                    l.resumePositions[item] = seconds
                } else {
                    l.resumePositions.removeValue(forKey: item)
                }
                changed.insert(.resume)
            case SyncSchema.saved:
                l.saved = Self.upsert(l.saved, item, r.decode(SyncSchema.VideoValue.self)?.video.video, atFront: true)
                changed.insert(.saved)
            case SyncSchema.liked:
                l.liked = Self.upsert(l.liked, item, r.decode(SyncSchema.VideoValue.self)?.video.video, atFront: true)
                changed.insert(.liked)
            case SyncSchema.followed:
                l.followed = Self.upsert(l.followed, item, r.decode(SyncSchema.ChannelValue.self)?.channel.channel, atFront: true)
                changed.insert(.followed)
            case SyncSchema.blockedChannel:
                l.blockedChannels = Self.upsert(l.blockedChannels, item,
                                                r.decode(SyncSchema.ChannelValue.self)?.channel.channel, atFront: false)
                changed.insert(.blockedChannels)
            case SyncSchema.blockedVideo:
                if r.deleted { l.blockedVideoIDs.remove(item) } else { l.blockedVideoIDs.insert(item) }
                changed.insert(.blockedVideos)
            case SyncSchema.searches:
                if r.deleted {
                    l.searchHistory = []
                } else if let terms = r.decode(SyncSchema.TermsValue.self)?.terms {
                    l.searchHistory = terms
                } else {
                    continue
                }
                changed.insert(.searchHistory)
            default:
                break
            }
        }
        if !watched.isEmpty {
            let incoming = watchedOrder.compactMap { watched[$0] }
            let (merged, dates) = Self.mergeHistory(l.history, l.watchedDates, incoming, max: maxHistory)
            l.history = merged
            l.watchedDates = dates
            changed.formUnion([.history, .watchedDates])
        }
        commit(l, id, changed)
    }

    /// Everything on this TV, dated so the server's copies win. Saved, liked and followed go
    /// oldest first: the server hands them on in that order and each lands at the front.
    func seed(server: [SyncRecord]) -> [SyncRecord] {
        // The family's profiles too: a local profile matched to one of them moved its lists there.
        let family = server.filter { $0.ns == SyncSchema.profile && !$0.deleted }
            .compactMap { ProfileWireID.remember($0.key) }
        var seen = Set<UUID>()
        let ids = (profileIDs() + family).filter { seen.insert($0).inserted }
        let at = SyncSchema.seedTime
        let nowMillis = SyncSchema.nowMillis
        var out: [SyncRecord] = []
        for id in ids {
            let l = lists(id)
            var last = Int64.max
            for v in l.history {
                let when = l.watchedDates[v.id].map(Self.millis) ?? last
                last = when
                out.append(SyncRecord(SyncSchema.history, SyncSchema.item(id, v.id),
                                      SyncSchema.HistoryValue(video: WireVideo(v), watchedAt: min(when, nowMillis)), at: at))
            }
            for (item, seconds) in l.resumePositions {
                out.append(SyncRecord(SyncSchema.resume, SyncSchema.item(id, item), SyncSchema.ResumeValue(seconds: seconds), at: at))
            }
            for v in l.saved.reversed() {
                out.append(SyncRecord(SyncSchema.saved, SyncSchema.item(id, v.id),
                                      SyncSchema.VideoValue(video: WireVideo(v, related: false)), at: at))
            }
            for v in l.liked.reversed() {
                out.append(SyncRecord(SyncSchema.liked, SyncSchema.item(id, v.id),
                                      SyncSchema.VideoValue(video: WireVideo(v, related: false)), at: at))
            }
            for c in l.followed.reversed() {
                out.append(SyncRecord(SyncSchema.followed, SyncSchema.item(id, c.id), SyncSchema.ChannelValue(channel: WireChannel(c)), at: at))
            }
            for c in l.blockedChannels {
                out.append(SyncRecord(SyncSchema.blockedChannel, SyncSchema.item(id, c.id), SyncSchema.ChannelValue(channel: WireChannel(c)), at: at))
            }
            for v in l.blockedVideoIDs {
                out.append(SyncRecord(SyncSchema.blockedVideo, SyncSchema.item(id, v), SyncSchema.FlagValue(), at: at))
            }
            if !l.searchHistory.isEmpty {
                out.append(SyncRecord(SyncSchema.searches, ProfileWireID.wire(id), SyncSchema.TermsValue(terms: l.searchHistory), at: at))
            }
        }
        return out
    }

    /// Folds watches from other TVs into a history list, newest first. Entries without a date
    /// (from before dates were kept) keep their place behind the entry above them.
    static func mergeHistory(_ history: [Video], _ dates: [String: Date], _ incoming: [(Video, Int64)],
                             max: Int) -> ([Video], [String: Date]) {
        var byID: [String: (Video, Int64)] = [:]
        for entry in incoming { byID[entry.0.id] = entry }
        var dated: [(Video, Int64)] = []
        var last = Int64.max
        for v in history {
            let at = dates[v.id].map(millis) ?? last
            last = at
            if byID[v.id] == nil { dated.append((v, at)) }
        }
        var added = Set<String>()
        for (video, at) in incoming where added.insert(video.id).inserted {
            let (latest, when) = byID[video.id] ?? (video, at)
            var entry = latest
            // Keep the suggestions this TV fetched if the other TV's copy came without them.
            if let local = history.first(where: { $0.id == entry.id }), local.related.count > entry.related.count {
                entry.related = local.related
            }
            dated.append((entry, when))
        }
        let merged = dated.enumerated()
            .sorted { $0.element.1 != $1.element.1 ? $0.element.1 > $1.element.1 : $0.offset < $1.offset }
            .prefix(max).map(\.element.0)
        var newDates = dates
        for (id, entry) in byID { newDates[id] = Date(timeIntervalSince1970: Double(entry.1) / 1000) }
        return (Array(merged), newDates)
    }

    /// Replaces, adds or (for a nil `value`) removes the entry with `id`.
    private static func upsert<T: Identifiable>(_ list: [T], _ id: String, _ value: T?, atFront: Bool) -> [T] where T.ID == String {
        guard let value else { return list.filter { $0.id != id } }
        if list.contains(where: { $0.id == id }) { return list.map { $0.id == id ? value : $0 } }
        return atFront ? [value] + list : list + [value]
    }
}
