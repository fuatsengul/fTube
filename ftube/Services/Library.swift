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

    /// The profile these lists belong to.
    private(set) var profileID: UUID?

    private let defaults = UserDefaults.standard
    private let maxHistory = 200
    /// Keep recommendations for this many recent history items; strip from older ones.
    private let relatedKeep = 12

    private static func historyKey(_ id: UUID) -> String { "ftube.history.\(id.uuidString)" }
    private static func savedKey(_ id: UUID) -> String { "ftube.saved.\(id.uuidString)" }
    private static func followedKey(_ id: UUID) -> String { "ftube.followed.\(id.uuidString)" }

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
            return
        }
        history = load(Self.historyKey(id))
        saved = load(Self.savedKey(id))
        followed = loadChannels(Self.followedKey(id))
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

    // MARK: - History

    /// Record a watch. Moves an existing entry to the front (most recent first).
    func recordWatch(_ video: Video) {
        guard profileID != nil else { return }
        history.removeAll { $0.id == video.id }
        history.insert(video, at: 0)
        if history.count > maxHistory { history = Array(history.prefix(maxHistory)) }
        persistHistory()
    }

    func clearHistory() {
        history = []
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

    /// Channels the user has watched, most-recent first, de-duplicated.
    var watchedChannels: [Channel] {
        var seen = Set<String>()
        var result: [Channel] = []
        for v in history where !v.authorID.isEmpty {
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
