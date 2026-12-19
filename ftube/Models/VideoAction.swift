import SwiftUI
import UIKit

/// One long-press action offered for a video.
///
/// Defined once and rendered by both the SwiftUI cards (Home, History, Saved, Channels) and the
/// UIKit results grid in Search, so the two can't drift apart.
struct VideoAction: Identifiable {
    let id: String
    let title: String
    let systemImage: String
    var isDestructive: Bool = false
    let perform: () -> Void
}

/// Builds the action list for a video from the current profile's library.
@MainActor
struct VideoActionsProvider {
    let library: Library
    let profiles: ProfileStore
    let coordinator: PlaybackCoordinator

    /// Kids profiles get no actions: their library is curated by a parent.
    private var isChild: Bool { profiles.current?.isChild ?? false }

    func actions(for video: Video) -> [VideoAction] {
        guard !isChild else { return [] }

        var actions: [VideoAction] = []
        let channel = Channel(id: video.authorID, name: video.author,
                              thumbnailURL: video.authorThumbnailURL)

        // Save
        let saved = library.isSaved(video)
        actions.append(VideoAction(
            id: "save",
            title: saved ? "Remove from Saved" : "Save",
            systemImage: saved ? "bookmark.slash" : "bookmark"
        ) { library.toggleSaved(video) })

        let liked = library.isLiked(video)
        actions.append(VideoAction(
            id: "like",
            title: liked ? "Unlike" : "Like",
            systemImage: liked ? "hand.thumbsup.fill" : "hand.thumbsup"
        ) { library.toggleLiked(video) })

        // Channel actions are meaningless for a torrent, and following one would be nonsense —
        // but forgetting it matters every bit as much.
        guard !video.isTorrent, !video.authorID.isEmpty else {
            if let erase = eraseAction(for: video) { actions.append(erase) }
            return actions
        }

        // Channel
        actions.append(VideoAction(
            id: "channel",
            title: "Go to \(video.author)",
            systemImage: "person.2"
        ) { coordinator.openChannel(id: video.authorID, name: video.author) })

        let following = library.isFollowing(channelID: video.authorID)
        actions.append(VideoAction(
            id: "follow",
            title: following ? "Unfollow \(video.author)" : "Follow \(video.author)",
            systemImage: following ? "person.badge.minus" : "person.badge.plus"
        ) { library.toggleFollow(channel) })

        // Kids allowlist
        let approved = profiles.approvedChannels.contains { $0.id == video.authorID }
        actions.append(VideoAction(
            id: "kids",
            title: approved ? "Remove from Kids" : "Approve for Kids",
            systemImage: approved ? "figure.child.circle" : "figure.child"
        ) {
            if approved { profiles.removeApproved(channel) } else { profiles.approve(channel: channel) }
        })

        if let erase = eraseAction(for: video) { actions.append(erase) }

        // Hiding
        actions.append(VideoAction(
            id: "hideVideo",
            title: "Never show this video",
            systemImage: "eye.slash",
            isDestructive: true
        ) { library.blockVideo(id: video.id) })

        actions.append(VideoAction(
            id: "banChannel",
            title: "Never show \(video.author)",
            systemImage: "nosign",
            isDestructive: true
        ) { library.blockChannel(channel) })

        return actions
    }

    /// Forgetting: history entry, resume point, watch date, and any bound subtitle. For a
    /// torrent the server copy goes too, which is the last place a trace would remain.
    private func eraseAction(for video: Video) -> VideoAction? {
        guard library.history.contains(where: { $0.id == video.id }) || library.isSaved(video)
                || library.isLiked(video) else {
            return nil
        }
        return VideoAction(
            id: "erase",
            title: "Remove from History",
            systemImage: "trash",
            isDestructive: true
        ) {
            library.erase(video)
            // The server copy is the last trace; the cache goes with it (RemoveCacheOnDrop).
            if let hash = video.torrent?.infoHash, !library.history.contains(where: {
                $0.torrent?.infoHash == hash
            }) {
                coordinator.dropTorrentOnServer?(hash)
            }
        }
    }

    /// The same actions as a UIKit menu, for the collection-view cells in Search.
    func menu(for video: Video) -> UIMenu? {
        let items = actions(for: video)
        guard !items.isEmpty else { return nil }
        return UIMenu(children: items.map { action in
            UIAction(
                title: action.title,
                image: UIImage(systemName: action.systemImage),
                attributes: action.isDestructive ? .destructive : []
            ) { _ in action.perform() }
        })
    }
}
