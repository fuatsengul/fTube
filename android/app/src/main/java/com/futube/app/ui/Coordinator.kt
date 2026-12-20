package com.futube.app.ui

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.futube.app.AppContainer
import com.futube.app.data.Channel
import com.futube.app.data.TorrentRef
import com.futube.app.data.Video
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.util.UUID

data class PlaybackSession(
    val video: Video,
    /** Only set for links pushed with a timestamp; otherwise the saved resume position wins. */
    val startAt: Double? = null,
    /** Private playback, including trailers, leaves history and resume points untouched. */
    val incognito: Boolean = false,
    val id: String = UUID.randomUUID().toString(),
)

data class TorrentPlayback(
    val hash: String,
    val url: String,
    val title: String,
    val fileName: String,
    val serverUrl: String,
    val fileSizeBytes: Long = 0,
    val magnet: String = "",
    val fileIndex: Int = 0,
    val subtitleFileId: Int? = null,
    val startAt: Double? = null,
    val incognito: Boolean = false,
    val id: String = UUID.randomUUID().toString(),
) {
    val libraryRef: TorrentRef
        get() = TorrentRef(magnet, hash, fileIndex, fileName, fileSizeBytes, subtitleFileId)
}

data class RemoteStatus(val message: String, val isError: Boolean = false, val id: String = UUID.randomUUID().toString())

/** One long-press action offered for a video (tvOS `VideoAction`). */
data class MenuAction(
    val id: String,
    val title: String,
    val symbol: String,
    val destructive: Boolean = false,
    val perform: () -> Unit,
)

/**
 * Presents playback full-screen from anywhere (tvOS `PlaybackCoordinator`). A card click sets
 * [session] — there's no intermediate detail page.
 */
class PlaybackCoordinator(private val scope: CoroutineScope) {
    var session by mutableStateOf<PlaybackSession?>(null)
    /** Set to push a channel's video list over the current tab. */
    var channel by mutableStateOf<Channel?>(null)
    /** Set to play a torrent stream over the current tab. */
    var torrent by mutableStateOf<TorrentPlayback?>(null)
    /** Progress or failure of a link pushed from a phone, or any other toast. */
    var remoteStatus by mutableStateOf<RemoteStatus?>(null)
    /** A library item awaiting its torrent being re-added before it can play. */
    var torrentToResolve by mutableStateOf<Video?>(null)
    /** An open long-press menu. */
    var menu by mutableStateOf<List<MenuAction>?>(null)

    /** Removes a torrent and its cache from the server; set by the shell, which has the settings. */
    var dropTorrentOnServer: ((String) -> Unit)? = null

    private var toastJob: Job? = null

    /** Shows a toast. Pass [sticky] for progress the caller will clear itself. */
    fun showRemoteStatus(message: String, isError: Boolean = false, sticky: Boolean = false) {
        val status = RemoteStatus(message, isError)
        remoteStatus = status
        toastJob?.cancel()
        if (sticky) return
        toastJob = scope.launch {
            // Errors linger long enough to read from the sofa.
            delay(if (isError) 6000 else 3000)
            if (remoteStatus?.id == status.id) remoteStatus = null
        }
    }

    fun play(video: Video, startAt: Double? = null, incognito: Boolean = false) {
        // A torrent item can't open synchronously: TorrServer may have dropped it.
        if (video.isTorrent) torrentToResolve = video
        else session = PlaybackSession(video, startAt, incognito)
    }

    fun openChannel(id: String, name: String) {
        channel = Channel(id, name)
    }

    fun playTorrent(playback: TorrentPlayback) {
        torrent = playback
    }
}

/** Builds the long-press actions for a video from the current profile's library. */
fun videoActions(video: Video, c: AppContainer): List<MenuAction> {
    // Kids profiles get no actions: their library is curated by a parent.
    if (c.profiles.current?.isChild != false) return emptyList()
    val library = c.library
    val actions = mutableListOf<MenuAction>()
    val channel = Channel(video.authorId, video.author, video.authorThumbnailUrl)

    val saved = library.isSaved(video)
    actions += MenuAction("save", if (saved) "Remove from Saved" else "Save", if (saved) "bookmark.slash" else "bookmark") {
        library.toggleSaved(video)
    }

    val liked = library.isLiked(video)
    actions += MenuAction("like", if (liked) "Unlike" else "Like", if (liked) "hand.thumbsup.fill" else "hand.thumbsup") {
        library.toggleLiked(video)
    }

    if (library.resumePosition(video.id) != null) {
        actions += MenuAction("reset", "Reset Playback Position", "clock.arrow.circlepath") {
            library.clearResume(video.id)
        }
    }

    val erase = if (library.history.any { it.id == video.id } || saved || liked) MenuAction("erase", "Erase from History, Saved & Liked", "trash", true) {
        library.erase(video)
        // The server copy is the last trace; the cache goes with it.
        val hash = video.torrent?.infoHash
        if (hash != null && library.history.none { it.torrent?.infoHash == hash }) c.coordinator.dropTorrentOnServer?.invoke(hash)
    } else null

    // Channel actions are meaningless for a torrent — but forgetting it matters every bit as much.
    if (video.isTorrent || video.authorId.isEmpty()) {
        erase?.let { actions += it }
        return actions
    }

    actions += MenuAction("channel", "Go to ${video.author}", "person.2") { c.coordinator.openChannel(video.authorId, video.author) }
    val following = library.isFollowing(video.authorId)
    actions += MenuAction(
        "follow",
        if (following) "Unfollow ${video.author}" else "Follow ${video.author}",
        if (following) "person.badge.minus" else "person.badge.plus",
    ) { library.toggleFollow(channel) }

    val approved = c.profiles.isApproved(video.authorId)
    actions += MenuAction("kids", if (approved) "Remove from Kids" else "Approve for Kids", if (approved) "figure.child.circle" else "figure.child") {
        if (approved) c.profiles.removeApproved(video.authorId) else c.profiles.approve(channel)
    }

    erase?.let { actions += it }

    actions += MenuAction("hideVideo", "Never show this video", "eye.slash", true) { library.blockVideo(video.id) }
    actions += MenuAction("banChannel", "Never show ${video.author}", "nosign", true) { library.blockChannel(channel) }
    return actions
}
