import Foundation
import Combine

/// Per-profile watch history and saved videos.
///
/// Storage is `UserDefaults`, which is the durable local store on tvOS — files written to
/// Application Support / Documents are treated as purgeable there and can be dropped by the
/// system. Keys are namespaced by profile id so each viewer keeps their own lists. To stay well
/// under tvOS's UserDefaults size budget we keep related-video data only for the most recent
/// entries (Home only needs recommendations from recent watches).
final class Library: ObservableObject {
    @Published private(set) var history: [Video] = []
    @Published private(set) var saved: [Video] = []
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

    private let defaults = UserDefaults.standard
    private let maxHistory = 200
    /// Keep recommendations for this many recent history items; strip from older ones.
    private let relatedKeep = 12

    private static func historyKey(_ id: UUID) -> String { "ftube.history.\(id.uuidString)" }
    private static func savedKey(_ id: UUID) -> String { "ftube.saved.\(id.uuidString)" }
    private static func followedKey(_ id: UUID) -> String { "ftube.followed.\(id.uuidString)" }
    private static func resumeKey(_ id: UUID) -> String { "ftube.resume.\(id.uuidString)" }
    private static func blockedChannelsKey(_ id: UUID) -> String { "ftube.blockedChannels.\(id.uuidString)" }
    private static func blockedVideosKey(_ id: UUID) -> String { "ftube.blockedVideos.\(id.uuidString)" }
    private static func watchedDatesKey(_ id: UUID) -> String { "ftube.watchedDates.\(id.uuidString)" }
    private static func searchHistoryKey(_ id: UUID) -> String { "ftube.searchHistory.\(id.uuidString)" }

    private var historyKey: String? { profileID.map(Self.historyKey) }
    private var savedKey: String? { profileID.map(Self.savedKey) }
    private var followedKey: String? { profileID.map(Self.followedKey) }

    init(profileID: UUID? = nil) {
        load(profile: profileID)
    }

    /// Points the library at a different profile, reloading its lists.
    func load(profile id: UUID?) {
        profileID = id
        guard let id else {
            history = []
            saved = []
            followed = []
            resumePositions = [:]
            blockedChannels = []
            blockedVideoIDs = []
            watchedDates = [:]
            searchHistory = []
            return
        }
        history = load(Self.historyKey(id))
        saved = load(Self.savedKey(id))
        followed = loadChannels(Self.followedKey(id))
        resumePositions = defaults.dictionary(forKey: Self.resumeKey(id)) as? [String: Double] ?? [:]
        blockedChannels = loadChannels(Self.blockedChannelsKey(id))
        blockedVideoIDs = Set(defaults.stringArray(forKey: Self.blockedVideosKey(id)) ?? [])
        let stamps = defaults.dictionary(forKey: Self.watchedDatesKey(id)) as? [String: Double] ?? [:]
        watchedDates = stamps.mapValues { Date(timeIntervalSince1970: $0) }
        let storedSearches = defaults.stringArray(forKey: Self.searchHistoryKey(id)) ?? []
        searchHistory = Self.collapsingPrefixes(storedSearches)
        if searchHistory != storedSearches {
            defaults.set(searchHistory, forKey: Self.searchHistoryKey(id))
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
        if seconds < resumeMinimum || seconds > duration - resumeTailMargin {
            guard resumePositions[videoID] != nil else { return }
            resumePositions.removeValue(forKey: videoID)
        } else {
            resumePositions[videoID] = seconds
        }
        defaults.set(resumePositions, forKey: Self.resumeKey(profileID))
    }

    func clearResume(videoID: String) {
        guard let profileID else { return }
        resumePositions.removeValue(forKey: videoID)
        defaults.set(resumePositions, forKey: Self.resumeKey(profileID))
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
        guard let followedKey, !isFollowing(channelID: channel.id) else { return }
        followed.insert(channel, at: 0)
        persistChannels(followed, key: followedKey)
    }

    func unfollow(channelID: String) {
        guard let followedKey else { return }
        followed.removeAll { $0.id == channelID }
        persistChannels(followed, key: followedKey)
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
        persistChannels(blockedChannels, key: Self.blockedChannelsKey(profileID))
        // A blocked channel shouldn't stay in the followed list.
        if isFollowing(channelID: channel.id) { unfollow(channelID: channel.id) }
    }

    func unblockChannel(id: String) {
        guard let profileID else { return }
        blockedChannels.removeAll { $0.id == id }
        persistChannels(blockedChannels, key: Self.blockedChannelsKey(profileID))
    }

    func blockVideo(id: String) {
        guard let profileID else { return }
        blockedVideoIDs.insert(id)
        defaults.set(Array(blockedVideoIDs), forKey: Self.blockedVideosKey(profileID))
    }

    func unblockVideo(id: String) {
        guard let profileID else { return }
        blockedVideoIDs.remove(id)
        defaults.set(Array(blockedVideoIDs), forKey: Self.blockedVideosKey(profileID))
    }

    // MARK: - History

    /// Record a watch. Moves an existing entry to the front (most recent first).
    func recordWatch(_ video: Video) {
        guard profileID != nil else { return }
        history.removeAll { $0.id == video.id }
        history.insert(video, at: 0)
        if history.count > maxHistory { history = Array(history.prefix(maxHistory)) }
        if let profileID {
            watchedDates[video.id] = Date()
            defaults.set(watchedDates.mapValues(\.timeIntervalSince1970),
                         forKey: Self.watchedDatesKey(profileID))
        }
        persistHistory()
    }

    /// Wipes history *and* every saved playback position — "clear" should leave nothing behind.
    func clearHistory() {
        let savedIDs = Set(saved.map(\.id))
        for video in history where !savedIDs.contains(video.id) {
            if let fileID = video.torrent?.subtitleFileID { Self.removeSubtitleFile(fileID) }
            if let thumbnail = video.thumbnailURL { ThumbnailStore.shared.forget(thumbnail) }
        }
        history = []
        if let profileID {
            resumePositions = [:]
            watchedDates = [:]
            defaults.set(resumePositions, forKey: Self.resumeKey(profileID))
            defaults.removeObject(forKey: Self.watchedDatesKey(profileID))
        }
        persistHistory()
    }

    // MARK: - Saved

    func isSaved(_ video: Video) -> Bool {
        saved.contains { $0.id == video.id }
    }

    func toggleSaved(_ video: Video) {
        guard let savedKey else { return }
        if isSaved(video) {
            saved.removeAll { $0.id == video.id }
        } else {
            saved.insert(video, at: 0)
        }
        // Saved list never needs related videos.
        persist(saved.map { $0.strippingRelated }, key: savedKey)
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
        history.removeAll { $0.id == video.id }
        resumePositions.removeValue(forKey: video.id)
        watchedDates.removeValue(forKey: video.id)
        // Older builds keyed torrent resume points by filename rather than item id; sweep any
        // left under this torrent's hash so nothing survives an erase.
        if let hash = video.torrent?.infoHash {
            for key in resumePositions.keys where key.hasPrefix("torrent:\(hash):") {
                resumePositions.removeValue(forKey: key)
            }
        }
        saved.removeAll { $0.id == video.id }
        // Other watches keep the suggestions they came with, and the erased video is usually
        // among them — it was most likely picked from one. Left there it would keep showing up
        // under "Because You Watched" and in recommendations.
        for index in history.indices where history[index].related.contains(where: { $0.id == video.id }) {
            history[index].related.removeAll { $0.id == video.id }
        }

        defaults.set(resumePositions, forKey: Self.resumeKey(profileID))
        defaults.set(watchedDates.mapValues(\.timeIntervalSince1970),
                     forKey: Self.watchedDatesKey(profileID))
        if let savedKey { persist(saved.map { $0.strippingRelated }, key: savedKey) }
        persistHistory()

        // The cached subtitle file and artwork are the other things on disk with a link to this.
        if let fileID = video.torrent?.subtitleFileID { Self.removeSubtitleFile(fileID) }
        if let thumbnail = video.thumbnailURL { ThumbnailStore.shared.forget(thumbnail) }
    }

    /// Deletes a downloaded subtitle from the temporary directory.
    static func removeSubtitleFile(_ fileID: Int) {
        let path = FileManager.default.temporaryDirectory
            .appendingPathComponent("ftube-sub-\(fileID).srt")
        try? FileManager.default.removeItem(at: path)
    }

    // MARK: - Search history

    private let maxSearchHistory = 20

    func recordSearch(_ term: String) {
        let trimmed = term.trimmingCharacters(in: .whitespaces)
        guard let profileID, trimmed.count >= 2 else { return }
        // Drop entries this one extends ("mr", "mr nob" when "mr nobody" arrives) as well as
        // exact repeats, so refining a query replaces it rather than piling up beside it.
        searchHistory.removeAll { Self.isPrefix($0, of: trimmed) }
        searchHistory.insert(trimmed, at: 0)
        if searchHistory.count > maxSearchHistory {
            searchHistory = Array(searchHistory.prefix(maxSearchHistory))
        }
        defaults.set(searchHistory, forKey: Self.searchHistoryKey(profileID))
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
        guard let profileID else { return }
        searchHistory.removeAll { $0 == term }
        defaults.set(searchHistory, forKey: Self.searchHistoryKey(profileID))
    }

    func clearSearchHistory() {
        guard let profileID else { return }
        searchHistory = []
        defaults.set(searchHistory, forKey: Self.searchHistoryKey(profileID))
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
        guard changed else { return }
        persistHistory()
        if let savedKey { persist(saved.map { $0.strippingRelated }, key: savedKey) }
    }

    /// Remembers the subtitle chosen for a torrent so replaying it doesn't spend another of the
    /// day's downloads.
    func rememberSubtitle(fileID: Int, language: String, for video: Video) {
        guard video.isTorrent else { return }
        for list in [\Library.history, \Library.saved] {
            guard let index = self[keyPath: list].firstIndex(where: { $0.id == video.id }) else { continue }
            self[keyPath: list][index].torrent?.subtitleFileID = fileID
            self[keyPath: list][index].torrent?.subtitleLanguage = language
        }
        persistHistory()
        if let savedKey { persist(saved.map { $0.strippingRelated }, key: savedKey) }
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

    // MARK: - Persistence

    /// Removes all stored data for a deleted profile.
    static func eraseData(for profileID: UUID) {
        UserDefaults.standard.removeObject(forKey: historyKey(profileID))
        UserDefaults.standard.removeObject(forKey: savedKey(profileID))
        UserDefaults.standard.removeObject(forKey: followedKey(profileID))
        UserDefaults.standard.removeObject(forKey: resumeKey(profileID))
        UserDefaults.standard.removeObject(forKey: blockedChannelsKey(profileID))
        UserDefaults.standard.removeObject(forKey: blockedVideosKey(profileID))
        UserDefaults.standard.removeObject(forKey: watchedDatesKey(profileID))
        UserDefaults.standard.removeObject(forKey: searchHistoryKey(profileID))
    }

    private func loadChannels(_ key: String) -> [Channel] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([Channel].self, from: data)) ?? []
    }

    private func persistChannels(_ channels: [Channel], key: String) {
        guard let data = try? JSONEncoder().encode(channels) else { return }
        defaults.set(data, forKey: key)
    }

    private func persistHistory() {
        guard let historyKey else { return }
        let trimmed = history.enumerated().map { index, video in
            index < relatedKeep ? video : video.strippingRelated
        }
        persist(trimmed, key: historyKey)
    }

    private func load(_ key: String) -> [Video] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([Video].self, from: data)) ?? []
    }

    private func persist(_ videos: [Video], key: String) {
        guard let data = try? JSONEncoder().encode(videos) else { return }
        defaults.set(data, forKey: key)
    }
}
