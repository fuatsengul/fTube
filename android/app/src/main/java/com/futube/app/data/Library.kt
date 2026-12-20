package com.futube.app.data

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.edit
import kotlinx.serialization.KSerializer
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.builtins.MapSerializer
import kotlinx.serialization.builtins.serializer
import com.futube.app.data.SyncSchema.ChannelValue
import com.futube.app.data.SyncSchema.FlagValue
import com.futube.app.data.SyncSchema.HistoryValue
import com.futube.app.data.SyncSchema.ResumeValue
import com.futube.app.data.SyncSchema.SavedValue
import com.futube.app.data.SyncSchema.TermsValue
import java.io.File

/**
 * Per-profile watch history, saved videos, follows, blocks, resume points and search history
 * (tvOS `Library`). Keys are namespaced by profile id so each viewer keeps their own lists.
 */
class Library(private val context: Context) : SyncParticipant {
    private val prefs = context.getSharedPreferences("ftube.library", Context.MODE_PRIVATE)

    /** Set by the container when sync is wired up. */
    var sync: SyncSink? = null
    /** The profiles on this TV, whose lists are offered when joining a sync server. */
    var profileIds: () -> List<String> = { emptyList() }

    var history by mutableStateOf<List<Video>>(emptyList()); private set
    var saved by mutableStateOf<List<Video>>(emptyList()); private set
    /** Channels this profile follows. They drive the Channels tab and Home's channel rows. */
    var followed by mutableStateOf<List<Channel>>(emptyList()); private set
    /** Videos this profile gave a thumbs-up. */
    var liked by mutableStateOf<List<Video>>(emptyList()); private set
    /** Channels this profile never wants to see again. */
    var blockedChannels by mutableStateOf<List<Channel>>(emptyList()); private set
    /** Individual videos hidden from every list. */
    var blockedVideoIds by mutableStateOf<Set<String>>(emptySet()); private set
    /** When each video was last watched (epoch ms), so History can be filtered by period. */
    var watchedDates by mutableStateOf<Map<String, Long>>(emptyMap()); private set
    /** Past search terms, most recent first. */
    var searchHistory by mutableStateOf<List<String>>(emptyList()); private set
    /** Torrent searches are kept apart: film titles, not the things you look up on YouTube. */
    var torrentSearchHistory by mutableStateOf<List<String>>(emptyList()); private set
    /** Playback position (seconds) per video id, for "continue where you left off". */
    var resumePositions by mutableStateOf<Map<String, Double>>(emptyMap()); private set

    /** The profile these lists belong to. */
    var profileId by mutableStateOf<String?>(null)
        private set

    private val maxHistory = 200
    /** Keep recommendations for this many recent history items; strip from older ones. */
    private val relatedKeep = 12
    private val maxSearchHistory = 20

    private val videoList = ListSerializer(Video.serializer())
    private val channelList = ListSerializer(Channel.serializer())
    private val stringList = ListSerializer(String.serializer())
    private val resumeMap = MapSerializer(String.serializer(), Double.serializer())
    private val dateMap = MapSerializer(String.serializer(), Long.serializer())

    private fun key(kind: String, id: String) = "ftube.$kind.$id"

    /** Points the library at a different profile, reloading its lists. */
    fun load(profile: String?) {
        profileId = profile
        if (profile == null) {
            history = emptyList(); saved = emptyList(); liked = emptyList(); followed = emptyList()
            resumePositions = emptyMap(); blockedChannels = emptyList(); blockedVideoIds = emptySet()
            watchedDates = emptyMap(); searchHistory = emptyList(); torrentSearchHistory = emptyList()
            return
        }
        history = read(key("history", profile), videoList) ?: emptyList()
        saved = read(key("saved", profile), videoList) ?: emptyList()
        liked = read(key("liked", profile), videoList) ?: emptyList()
        followed = read(key("followed", profile), channelList) ?: emptyList()
        resumePositions = read(key("resume", profile), resumeMap) ?: emptyMap()
        blockedChannels = read(key("blockedChannels", profile), channelList) ?: emptyList()
        blockedVideoIds = (read(key("blockedVideos", profile), stringList) ?: emptyList()).toSet()
        watchedDates = read(key("watchedDates", profile), dateMap) ?: emptyMap()
        searchHistory = read(key("searchHistory", profile), stringList) ?: emptyList()
        torrentSearchHistory = read(key("torrentSearchHistory", profile), stringList) ?: emptyList()
    }

    // region Resume

    /** Where to pick a video up, if it's worth resuming. */
    fun resumePosition(videoId: String): Double? = resumePositions[videoId]?.takeIf { it >= resumeMinimum }

    /** Records progress; clears the entry once the video is effectively finished. */
    fun saveResume(videoId: String, seconds: Double, duration: Double) {
        val id = profileId ?: return
        if (!duration.isFinite() || duration <= 0 || !seconds.isFinite()) return
        // Torrents often have no duration until ExoPlayer opens the file. Publish it
        // once, keeping the original watch date and any remembered tracks.
        history.firstOrNull { it.id == videoId && it.lengthSeconds <= 0 && !it.isLive }?.let {
            val video = it.copy(lengthSeconds = duration.toInt().coerceAtLeast(1))
            history = history.map { entry -> if (entry.id == videoId) video else entry }
            persistHistory()
            publishHistory(id, video, watchedDates[videoId] ?: 1)
        }
        val finished = seconds < resumeMinimum || seconds > duration - resumeTailMargin
        if (finished) return clearResume(videoId)
        if (resumePositions[videoId] == seconds) return
        resumePositions = resumePositions + (videoId to seconds)
        write(key("resume", id), resumeMap, resumePositions)
        sync?.put(SyncSchema.RESUME, SyncSchema.item(id, videoId), ResumeValue.serializer(), ResumeValue(seconds))
    }

    /** Reset just the playback position, leaving history, likes and saves intact. */
    fun clearResume(videoId: String) {
        val id = profileId ?: return
        if (videoId !in resumePositions) return
        resumePositions = resumePositions - videoId
        write(key("resume", id), resumeMap, resumePositions)
        sync?.delete(SyncSchema.RESUME, SyncSchema.item(id, videoId))
    }

    /** Fraction watched, for the progress bar on cards. */
    fun watchedFraction(video: Video): Float? {
        val seconds = resumePositions[video.id] ?: return null
        if (video.lengthSeconds <= 0 || !video.canContinue(seconds)) return null
        return (seconds / video.lengthSeconds).toFloat().coerceIn(0f, 1f)
    }

    // endregion

    // region Following

    fun isFollowing(channelId: String) = followed.any { it.id == channelId }

    fun follow(channel: Channel) {
        val id = profileId ?: return
        if (isFollowing(channel.id)) return
        followed = listOf(channel) + followed
        write(key("followed", id), channelList, followed)
        sync?.put(SyncSchema.FOLLOWED, SyncSchema.item(id, channel.id), ChannelValue.serializer(), ChannelValue(channel))
    }

    fun unfollow(channelId: String) {
        val id = profileId ?: return
        if (!isFollowing(channelId)) return
        followed = followed.filter { it.id != channelId }
        write(key("followed", id), channelList, followed)
        sync?.delete(SyncSchema.FOLLOWED, SyncSchema.item(id, channelId))
    }

    fun toggleFollow(channel: Channel) = if (isFollowing(channel.id)) unfollow(channel.id) else follow(channel)

    // endregion

    // region Blocking

    fun isBlocked(channelId: String) = blockedChannels.any { it.id == channelId }

    /** True when a video should be hidden — either it, or its channel, is blocked. */
    fun isBlocked(video: Video) = video.id in blockedVideoIds || isBlocked(video.authorId)

    /** Removes anything blocked from a list, for use wherever videos are shown. */
    fun removingBlocked(videos: List<Video>): List<Video> =
        if (blockedChannels.isEmpty() && blockedVideoIds.isEmpty()) videos else videos.filter { !isBlocked(it) }

    fun blockChannel(channel: Channel) {
        val id = profileId ?: return
        if (isBlocked(channel.id)) return
        blockedChannels = blockedChannels + channel
        write(key("blockedChannels", id), channelList, blockedChannels)
        sync?.put(SyncSchema.BLOCKED_CHANNEL, SyncSchema.item(id, channel.id), ChannelValue.serializer(), ChannelValue(channel))
        // A blocked channel shouldn't stay in the followed list.
        if (isFollowing(channel.id)) unfollow(channel.id)
    }

    fun unblockChannel(channelId: String) {
        val id = profileId ?: return
        if (!isBlocked(channelId)) return
        blockedChannels = blockedChannels.filter { it.id != channelId }
        write(key("blockedChannels", id), channelList, blockedChannels)
        sync?.delete(SyncSchema.BLOCKED_CHANNEL, SyncSchema.item(id, channelId))
    }

    fun blockVideo(videoId: String) {
        val id = profileId ?: return
        blockedVideoIds = blockedVideoIds + videoId
        write(key("blockedVideos", id), stringList, blockedVideoIds.toList())
        sync?.put(SyncSchema.BLOCKED_VIDEO, SyncSchema.item(id, videoId), FlagValue.serializer(), FlagValue(true))
    }

    fun unblockAllVideos() {
        val id = profileId ?: return
        for (video in blockedVideoIds) sync?.delete(SyncSchema.BLOCKED_VIDEO, SyncSchema.item(id, video))
        blockedVideoIds = emptySet()
        write(key("blockedVideos", id), stringList, emptyList())
    }

    // endregion

    // region History

    /**
     * Record a watch. Moves an existing entry to the front (most recent first). A torrent
     * started from search, the queue or another device arrives with a bare ref, so what was
     * learned about it before (its subtitle and delay, artwork, length) carries over.
     */
    fun recordWatch(watched: Video) {
        val id = profileId ?: return
        val video = withMemory(watched)
        history = (listOf(video) + history.filter { it.id != video.id }).take(maxHistory)
        val now = sync?.now() ?: System.currentTimeMillis()
        watchedDates = watchedDates + (video.id to now)
        write(key("watchedDates", id), dateMap, watchedDates)
        persistHistory()
        publishHistory(id, video, now)
    }

    private fun publishHistory(profile: String, video: Video, watchedAt: Long, soon: Boolean = true) {
        sync?.put(SyncSchema.HISTORY, SyncSchema.item(profile, video.id), HistoryValue.serializer(),
            HistoryValue(video.carried, watchedAt), soon = soon)
    }

    /** Wipes history *and* every saved playback position — "clear" should leave nothing behind. */
    fun clearHistory() {
        val savedIds = saved.map { it.id }.toSet()
        for (video in history) if (video.id !in savedIds) removeSubtitleFiles(video.torrent)
        profileId?.let { id ->
            for (item in history.map { it.id }.toSet() + watchedDates.keys) sync?.delete(SyncSchema.HISTORY, SyncSchema.item(id, item))
            for (item in resumePositions.keys) sync?.delete(SyncSchema.RESUME, SyncSchema.item(id, item))
        }
        history = emptyList()
        profileId?.let { id ->
            resumePositions = emptyMap()
            watchedDates = emptyMap()
            write(key("resume", id), resumeMap, resumePositions)
            prefs.edit { remove(key("watchedDates", id)) }
        }
        persistHistory()
    }

    /** History from YouTube only. Everything that talks to Invidious must read this. */
    val youtubeHistory: List<Video> get() = history.filter { !it.isTorrent }
    val torrentHistory: List<Video> get() = history.filter { it.isTorrent }

    /**
     * Forgets an item completely: the history entry, where it was left, when it was watched, and
     * any subtitle bound to it. The caller drops the torrent from the server.
     */
    fun erase(video: Video) {
        val id = profileId ?: return
        val wasSaved = isSaved(video)
        val wasLiked = isLiked(video)
        val pruned = HashSet<String>()
        history = history.filter { it.id != video.id }
            // Other watches keep the suggestions they came with; the erased video would otherwise
            // keep showing up under "Because You Watched" and in recommendations.
            .map { v ->
                if (v.related.any { it.id == video.id }) v.copy(related = v.related.filter { it.id != video.id }).also { pruned += v.id } else v
            }
        var resume = resumePositions - video.id
        video.torrent?.infoHash?.let { hash -> resume = resume.filterKeys { !it.startsWith("torrent:$hash:") } }
        sync?.let { sync ->
            sync.delete(SyncSchema.HISTORY, SyncSchema.item(id, video.id))
            for (item in resumePositions.keys - resume.keys) sync.delete(SyncSchema.RESUME, SyncSchema.item(id, item))
            if (wasSaved) sync.delete(SyncSchema.SAVED, SyncSchema.item(id, video.id))
            if (wasLiked) sync.delete(SyncSchema.LIKED, SyncSchema.item(id, video.id))
            for (v in history) if (v.id in pruned) publishHistory(id, v, watchedDates[v.id] ?: 1, soon = false)
        }
        resumePositions = resume
        watchedDates = watchedDates - video.id
        saved = saved.filter { it.id != video.id }
        liked = liked.filter { it.id != video.id }
        write(key("liked", id), videoList, liked)
        write(key("resume", id), resumeMap, resumePositions)
        write(key("watchedDates", id), dateMap, watchedDates)
        write(key("saved", id), videoList, saved.map { it.strippingRelated })
        persistHistory()
        removeSubtitleFiles(video.torrent)
    }

    /** Deletes every subtitle file cached for a torrent. */
    private fun removeSubtitleFiles(ref: TorrentRef?) {
        ref?.subtitleFileId?.let(::removeSubtitleFile)
        ref?.subtitleUpload?.let { subtitleCache(context, "up-$it").delete() }
    }

    /** Deletes a downloaded subtitle from the cache directory. */
    fun removeSubtitleFile(fileId: Int) {
        subtitleFile(context, fileId).delete()
    }

    // endregion

    // region Saved

    fun isSaved(video: Video) = saved.any { it.id == video.id }

    fun toggleSaved(video: Video) {
        val id = profileId ?: return
        val wasSaved = isSaved(video)
        saved = if (wasSaved) saved.filter { it.id != video.id } else listOf(video.strippingRelated) + saved
        write(key("saved", id), videoList, saved)
        val syncKey = SyncSchema.item(id, video.id)
        if (wasSaved) sync?.delete(SyncSchema.SAVED, syncKey)
        else sync?.put(SyncSchema.SAVED, syncKey, SavedValue.serializer(), SavedValue(video.strippingRelated))
    }

    fun isLiked(video: Video) = liked.any { it.id == video.id }

    fun toggleLiked(video: Video) {
        val id = profileId ?: return
        val wasLiked = isLiked(video)
        liked = if (wasLiked) liked.filter { it.id != video.id } else listOf(video.strippingRelated) + liked
        write(key("liked", id), videoList, liked)
        val syncKey = SyncSchema.item(id, video.id)
        if (wasLiked) sync?.delete(SyncSchema.LIKED, syncKey)
        else sync?.put(SyncSchema.LIKED, syncKey, SavedValue.serializer(), SavedValue(video.strippingRelated))
    }

    // endregion

    // region Search history

    fun recordSearch(term: String, torrents: Boolean = false) {
        val trimmed = term.trim()
        val id = profileId ?: return
        if (trimmed.length < 2) return
        // Drop entries this one extends as well as exact repeats, so refining a query replaces
        // it rather than piling up beside it.
        val list = (listOf(trimmed) + searches(torrents).filter { !isPrefix(it, trimmed) }).take(maxSearchHistory)
        storeSearches(id, torrents, list)
    }

    fun removeSearch(term: String, torrents: Boolean = false) {
        val id = profileId ?: return
        storeSearches(id, torrents, searches(torrents).filter { it != term })
    }

    private fun searches(torrents: Boolean) = if (torrents) torrentSearchHistory else searchHistory

    private fun storeSearches(id: String, torrents: Boolean, list: List<String>) {
        if (torrents) torrentSearchHistory = list else searchHistory = list
        write(key(if (torrents) "torrentSearchHistory" else "searchHistory", id), stringList, list)
        sync?.put(if (torrents) SyncSchema.TORRENT_SEARCHES else SyncSchema.SEARCHES, id, TermsValue.serializer(), TermsValue(list))
    }

    private fun isPrefix(short: String, long: String): Boolean {
        val a = short.trim().lowercase()
        return a.isNotEmpty() && long.lowercase().startsWith(a)
    }

    // endregion

    /** Attaches artwork to a library item once it has been looked up. */
    fun setArtwork(url: String, itemId: String) {
        val id = profileId ?: return
        if (history.none { it.id == itemId } && saved.none { it.id == itemId } && liked.none { it.id == itemId }) return
        history = history.map { if (it.id == itemId) it.copy(thumbnailUrl = url) else it }
        saved = saved.map { if (it.id == itemId) it.copy(thumbnailUrl = url) else it }
        liked = liked.map { if (it.id == itemId) it.copy(thumbnailUrl = url) else it }
        persistHistory()
        write(key("saved", id), videoList, saved)
        write(key("liked", id), videoList, liked)
        republish(id, itemId)
    }

    /** The torrent details stored for an item: its remembered subtitle and delay. */
    fun remembered(itemId: String): TorrentRef? =
        (history.firstOrNull { it.id == itemId } ?: saved.firstOrNull { it.id == itemId } ?: liked.firstOrNull { it.id == itemId })?.torrent

    /** [video] with what the library already knows about the same torrent filled in. */
    private fun withMemory(video: Video): Video {
        val ref = video.torrent ?: return video
        val known = history.firstOrNull { it.id == video.id } ?: saved.firstOrNull { it.id == video.id }
            ?: liked.firstOrNull { it.id == video.id } ?: return video
        val old = known.torrent ?: return video
        // The stored choice is the latest one: the web page and the other TV write it there.
        val subtitle = if (old.hasRememberedSubtitle || old.subtitleDelay != null) ref.copy(
            subtitleFileId = old.subtitleFileId, subtitleUpload = old.subtitleUpload,
            subtitleLanguage = old.subtitleLanguage, subtitleDelay = old.subtitleDelay, subtitleTrack = old.subtitleTrack,
        ) else ref
        val merged = if (old.audioTrack != null) subtitle.copy(audioTrack = old.audioTrack) else subtitle
        return video.copy(
            torrent = merged,
            title = known.title.ifEmpty { video.title },
            thumbnailUrl = video.thumbnailUrl ?: known.thumbnailUrl,
            lengthSeconds = if (video.lengthSeconds > 0) video.lengthSeconds else known.lengthSeconds,
        )
    }

    /** Remembers the subtitle chosen for a torrent so replaying it doesn't spend another download. A new choice starts with no delay. */
    fun rememberSubtitle(fileId: Int, language: String, itemId: String) = updateTorrent(itemId) {
        it.copy(subtitleFileId = fileId, subtitleLanguage = language, subtitleUpload = null, subtitleTrack = null, subtitleDelay = null)
    }

    /** Remembers one of the file's own subtitle tracks (counted from 0) as the choice. */
    fun rememberSubtitleTrack(index: Int, language: String?, itemId: String) = updateTorrent(itemId) {
        it.copy(subtitleTrack = index, subtitleLanguage = language, subtitleFileId = null, subtitleUpload = null, subtitleDelay = null)
    }

    /** Remembers a subtitle file added on the web page (kept on the sync server) as the choice. */
    fun rememberSubtitleUpload(upload: String, language: String?, itemId: String) = updateTorrent(itemId) {
        it.copy(subtitleUpload = upload, subtitleLanguage = language, subtitleFileId = null, subtitleTrack = null, subtitleDelay = null)
    }

    /** Remembers which of the file's audio tracks (counted from 0) to play. */
    fun rememberAudioTrack(index: Int, itemId: String) = updateTorrent(itemId) { it.copy(audioTrack = index) }

    /** Remembers how far the subtitle is shifted for a torrent. */
    fun rememberSubtitleDelay(delay: Double, itemId: String) = updateTorrent(itemId) {
        it.copy(subtitleDelay = delay.takeIf { d -> kotlin.math.abs(d) >= 0.05 })
    }

    private fun updateTorrent(itemId: String, change: (TorrentRef) -> TorrentRef) {
        val id = profileId ?: return
        var changed = false
        fun Video.bind(): Video {
            if (this.id != itemId || torrent == null) return this
            val next = change(torrent)
            if (next == torrent) return this
            changed = true
            return copy(torrent = next)
        }
        history = history.map { it.bind() }
        saved = saved.map { it.bind() }
        liked = liked.map { it.bind() }
        if (!changed) return
        persistHistory()
        write(key("saved", id), videoList, saved)
        write(key("liked", id), videoList, liked)
        republish(id, itemId, soon = true)
    }

    /**
     * Sends an item's history and saved entries again after its details changed. Artwork can
     * wait for the next round; a subtitle change goes now, as the web page may be about to play it.
     */
    private fun republish(profile: String, itemId: String, soon: Boolean = false) {
        val sync = sync ?: return
        history.firstOrNull { it.id == itemId }?.let { publishHistory(profile, it, watchedDates[itemId] ?: 1, soon = soon) }
        saved.firstOrNull { it.id == itemId }?.let {
            sync.put(SyncSchema.SAVED, SyncSchema.item(profile, itemId), SavedValue.serializer(), SavedValue(it), soon = soon)
        }
        liked.firstOrNull { it.id == itemId }?.let {
            sync.put(SyncSchema.LIKED, SyncSchema.item(profile, itemId), SavedValue.serializer(), SavedValue(it), soon = soon)
        }
    }

    /** Channels the user has watched, most-recent first, de-duplicated. */
    val watchedChannels: List<Channel>
        get() {
            val seen = HashSet<String>()
            return youtubeHistory.filter { it.authorId.isNotEmpty() && seen.add(it.authorId) }
                .map { Channel(it.authorId, it.author, it.authorThumbnailUrl) }
        }

    /** Removes all stored data for a deleted profile. */
    fun eraseData(profile: String) {
        prefs.edit { for (kind in KINDS) remove(key(kind, profile)) }
        if (profile == profileId) load(profile)
    }

    /** Moves a profile's lists to another id, merging into any it already has there. */
    fun moveData(from: String, to: String) {
        val source = lists(from)
        val target = lists(to)
        val merged = Lists(
            history = mergeHistory(target.history, target.watchedDates,
                source.history.map { HistoryValue(it, source.watchedDates[it.id] ?: 0) }, maxHistory).first,
            saved = (source.saved + target.saved).distinctBy { it.id },
            liked = (source.liked + target.liked).distinctBy { it.id },
            followed = (source.followed + target.followed).distinctBy { it.id },
            blockedChannels = (target.blockedChannels + source.blockedChannels).distinctBy { it.id },
            blockedVideoIds = target.blockedVideoIds + source.blockedVideoIds,
            watchedDates = source.watchedDates + target.watchedDates,
            searchHistory = (source.searchHistory + target.searchHistory).distinct().take(maxSearchHistory),
            torrentSearchHistory = (source.torrentSearchHistory + target.torrentSearchHistory).distinct().take(maxSearchHistory),
            resumePositions = source.resumePositions + target.resumePositions,
        )
        commit(to, merged, KINDS.toSet())
        eraseData(from)
    }

    /** Whether a profile has any lists at all — an untouched default profile has none. */
    fun hasData(profile: String): Boolean = KINDS.any { kind ->
        prefs.getString(key(kind, profile), null)?.let { it != "[]" && it != "{}" } == true
    }

    // region Sync

    /** A profile's lists, for applying changes to profiles other than the one in use. */
    private class Lists(
        var history: List<Video>, var saved: List<Video>, var liked: List<Video>, var followed: List<Channel>,
        var blockedChannels: List<Channel>, var blockedVideoIds: Set<String>, var watchedDates: Map<String, Long>,
        var searchHistory: List<String>, var torrentSearchHistory: List<String>, var resumePositions: Map<String, Double>,
    )

    private fun lists(profile: String): Lists = if (profile == profileId) {
        Lists(history, saved, liked, followed, blockedChannels, blockedVideoIds, watchedDates, searchHistory, torrentSearchHistory, resumePositions)
    } else Lists(
        read(key("history", profile), videoList) ?: emptyList(),
        read(key("saved", profile), videoList) ?: emptyList(),
        read(key("liked", profile), videoList) ?: emptyList(),
        read(key("followed", profile), channelList) ?: emptyList(),
        read(key("blockedChannels", profile), channelList) ?: emptyList(),
        (read(key("blockedVideos", profile), stringList) ?: emptyList()).toSet(),
        read(key("watchedDates", profile), dateMap) ?: emptyMap(),
        read(key("searchHistory", profile), stringList) ?: emptyList(),
        read(key("torrentSearchHistory", profile), stringList) ?: emptyList(),
        read(key("resume", profile), resumeMap) ?: emptyMap(),
    )

    override fun applyRemote(records: List<SyncRecord>) {
        val byProfile = LinkedHashMap<String, MutableList<Pair<String, SyncRecord>>>()
        for (r in records) {
            val (profile, item) = when (r.ns) {
                SyncSchema.SEARCHES, SyncSchema.TORRENT_SEARCHES -> r.key to ""
                in ITEM_NAMESPACES -> SyncSchema.split(r.key) ?: continue
                else -> continue
            }
            byProfile.getOrPut(profile) { mutableListOf() } += item to r
        }
        for ((profile, items) in byProfile) applyTo(profile, items)
    }

    private fun applyTo(profile: String, items: List<Pair<String, SyncRecord>>) {
        val l = lists(profile)
        val changed = HashSet<String>()
        val watched = LinkedHashMap<String, HistoryValue>()
        for ((item, r) in items) when (r.ns) {
            SyncSchema.HISTORY -> if (r.deleted) {
                watched -= item
                if (l.history.any { it.id == item } || item in l.watchedDates) {
                    l.history = l.history.filter { it.id != item }
                    l.watchedDates = l.watchedDates - item
                    changed += "history"; changed += "watchedDates"
                }
            } else SyncSchema.decode(r, HistoryValue.serializer())?.let { watched[item] = it }
            SyncSchema.RESUME -> {
                val seconds = if (r.deleted) null else SyncSchema.decode(r, ResumeValue.serializer())?.seconds
                l.resumePositions = if (seconds == null) l.resumePositions - item else l.resumePositions + (item to seconds)
                changed += "resume"
            }
            SyncSchema.SAVED -> {
                val video = if (r.deleted) null else SyncSchema.decode(r, SavedValue.serializer())?.video
                l.saved = upsert(l.saved, item, video, { it.id }, atFront = true)
                changed += "saved"
            }
            SyncSchema.LIKED -> {
                val video = if (r.deleted) null else SyncSchema.decode(r, SavedValue.serializer())?.video
                l.liked = upsert(l.liked, item, video, { it.id }, atFront = true)
                changed += "liked"
            }
            SyncSchema.FOLLOWED -> {
                val channel = if (r.deleted) null else SyncSchema.decode(r, ChannelValue.serializer())?.channel
                l.followed = upsert(l.followed, item, channel, { it.id }, atFront = true)
                changed += "followed"
            }
            SyncSchema.BLOCKED_CHANNEL -> {
                val channel = if (r.deleted) null else SyncSchema.decode(r, ChannelValue.serializer())?.channel
                l.blockedChannels = upsert(l.blockedChannels, item, channel, { it.id }, atFront = false)
                changed += "blockedChannels"
            }
            SyncSchema.BLOCKED_VIDEO -> {
                l.blockedVideoIds = if (r.deleted) l.blockedVideoIds - item else l.blockedVideoIds + item
                changed += "blockedVideos"
            }
            SyncSchema.SEARCHES -> {
                l.searchHistory = if (r.deleted) emptyList() else SyncSchema.decode(r, TermsValue.serializer())?.terms ?: continue
                changed += "searchHistory"
            }
            SyncSchema.TORRENT_SEARCHES -> {
                l.torrentSearchHistory = if (r.deleted) emptyList() else SyncSchema.decode(r, TermsValue.serializer())?.terms ?: continue
                changed += "torrentSearchHistory"
            }
        }
        if (watched.isNotEmpty()) {
            val (merged, dates) = mergeHistory(l.history, l.watchedDates, watched.values, maxHistory)
            l.history = merged
            l.watchedDates = dates
            changed += "history"; changed += "watchedDates"
        }
        if (changed.isEmpty()) return
        commit(profile, l, changed)
    }

    private fun commit(profile: String, l: Lists, changed: Set<String>) {
        if ("history" in changed) {
            write(key("history", profile), videoList, l.history.mapIndexed { i, v -> if (i < relatedKeep) v else v.strippingRelated })
        }
        if ("watchedDates" in changed) write(key("watchedDates", profile), dateMap, l.watchedDates)
        if ("resume" in changed) write(key("resume", profile), resumeMap, l.resumePositions)
        if ("saved" in changed) write(key("saved", profile), videoList, l.saved)
        if ("liked" in changed) write(key("liked", profile), videoList, l.liked)
        if ("followed" in changed) write(key("followed", profile), channelList, l.followed)
        if ("blockedChannels" in changed) write(key("blockedChannels", profile), channelList, l.blockedChannels)
        if ("blockedVideos" in changed) write(key("blockedVideos", profile), stringList, l.blockedVideoIds.toList())
        if ("searchHistory" in changed) write(key("searchHistory", profile), stringList, l.searchHistory)
        if ("torrentSearchHistory" in changed) write(key("torrentSearchHistory", profile), stringList, l.torrentSearchHistory)
        if (profile != profileId) return
        history = l.history; saved = l.saved; liked = l.liked; followed = l.followed; blockedChannels = l.blockedChannels
        blockedVideoIds = l.blockedVideoIds; watchedDates = l.watchedDates; searchHistory = l.searchHistory
        torrentSearchHistory = l.torrentSearchHistory; resumePositions = l.resumePositions
    }

    /**
     * Everything on this TV, dated so the server's copies win. Saved and followed go oldest
     * first: the server hands them on in that order and each lands at the front of the list.
     */
    override fun seed(server: List<SyncRecord>): List<SyncRecord> = buildList {
        // The family's profiles too: a local profile matched to one of them moved its lists there.
        val family = server.filter { it.ns == SyncSchema.PROFILE && !it.deleted }.map { it.key }
        for (profile in (profileIds() + family).distinct()) {
            val l = lists(profile)
            var last = Long.MAX_VALUE
            for (v in l.history) {
                val at = l.watchedDates[v.id] ?: last
                last = at
                add(record(SyncSchema.HISTORY, SyncSchema.item(profile, v.id), HistoryValue.serializer(), HistoryValue(v.carried, at.coerceAtMost(System.currentTimeMillis()))))
            }
            for ((item, seconds) in l.resumePositions) {
                add(record(SyncSchema.RESUME, SyncSchema.item(profile, item), ResumeValue.serializer(), ResumeValue(seconds)))
            }
            for (v in l.saved.asReversed()) add(record(SyncSchema.SAVED, SyncSchema.item(profile, v.id), SavedValue.serializer(), SavedValue(v)))
            for (v in l.liked.asReversed()) add(record(SyncSchema.LIKED, SyncSchema.item(profile, v.id), SavedValue.serializer(), SavedValue(v)))
            for (ch in l.followed.asReversed()) add(record(SyncSchema.FOLLOWED, SyncSchema.item(profile, ch.id), ChannelValue.serializer(), ChannelValue(ch)))
            for (ch in l.blockedChannels) add(record(SyncSchema.BLOCKED_CHANNEL, SyncSchema.item(profile, ch.id), ChannelValue.serializer(), ChannelValue(ch)))
            for (v in l.blockedVideoIds) add(record(SyncSchema.BLOCKED_VIDEO, SyncSchema.item(profile, v), FlagValue.serializer(), FlagValue(true)))
            if (l.searchHistory.isNotEmpty()) add(record(SyncSchema.SEARCHES, profile, TermsValue.serializer(), TermsValue(l.searchHistory)))
            if (l.torrentSearchHistory.isNotEmpty()) {
                add(record(SyncSchema.TORRENT_SEARCHES, profile, TermsValue.serializer(), TermsValue(l.torrentSearchHistory)))
            }
        }
    }

    // endregion

    private fun persistHistory() {
        val id = profileId ?: return
        write(key("history", id), videoList, history.mapIndexed { i, v -> if (i < relatedKeep) v else v.strippingRelated })
    }

    private fun <T> read(key: String, serializer: KSerializer<T>): T? =
        prefs.getString(key, null)?.let { runCatching { StoreJson.decodeFromString(serializer, it) }.getOrNull() }

    private fun <T> write(key: String, serializer: KSerializer<T>, value: T) {
        prefs.edit { putString(key, StoreJson.encodeToString(serializer, value)) }
    }

    companion object {
        fun subtitleFile(context: Context, fileId: Int) = subtitleCache(context, "$fileId")

        /** Where a subtitle is cached: an OpenSubtitles file id, or "up-<id>" for an added file. */
        fun subtitleCache(context: Context, name: String) = File(context.cacheDir, "ftube-sub-$name.srt")

        private val KINDS = listOf("history", "saved", "liked", "followed", "resume", "blockedChannels",
            "blockedVideos", "watchedDates", "searchHistory", "torrentSearchHistory")
        private val ITEM_NAMESPACES = setOf(SyncSchema.HISTORY, SyncSchema.RESUME, SyncSchema.SAVED, SyncSchema.LIKED,
            SyncSchema.FOLLOWED, SyncSchema.BLOCKED_CHANNEL, SyncSchema.BLOCKED_VIDEO)

        /**
         * Folds watches from other TVs into a history list, newest first. Entries without a date
         * (from before dates were kept) keep their place behind the entry above them.
         */
        internal fun mergeHistory(
            history: List<Video>, dates: Map<String, Long>, incoming: Collection<HistoryValue>, max: Int,
        ): Pair<List<Video>, Map<String, Long>> {
            val byId = incoming.associateBy { it.video.id }
            val dated = ArrayList<Pair<Video, Long>>(history.size + byId.size)
            var last = Long.MAX_VALUE
            for (v in history) {
                val at = dates[v.id] ?: last
                last = at
                if (v.id !in byId) dated += v to at
            }
            for ((id, h) in byId) {
                // Keep the suggestions this TV fetched if the other TV's copy came without them.
                val local = history.firstOrNull { it.id == id }
                val video = if (local != null && local.related.size > h.video.related.size) h.video.copy(related = local.related) else h.video
                dated += video to h.watchedAt
            }
            val merged = dated.sortedByDescending { it.second }.take(max).map { it.first }
            return merged to (dates + byId.mapValues { it.value.watchedAt })
        }

        /** Replaces, adds or (for a null [value]) removes the entry with [id]. */
        internal fun <T> upsert(list: List<T>, id: String, value: T?, idOf: (T) -> String, atFront: Boolean): List<T> = when {
            value == null -> list.filter { idOf(it) != id }
            list.any { idOf(it) == id } -> list.map { if (idOf(it) == id) value else it }
            atFront -> listOf(value) + list
            else -> list + value
        }
    }
}

private const val resumeMinimum = 20.0
private const val resumeTailMargin = 45.0

/** Older torrent records can have a valid resume point before the duration is known. */
internal fun Video.canContinue(seconds: Double?): Boolean =
    !isLive && seconds != null && seconds.isFinite() && seconds >= resumeMinimum &&
        (lengthSeconds <= 0 || seconds <= lengthSeconds - resumeTailMargin)

/** What a history entry carries to other TVs: the video and a few of its suggestions. */
internal val Video.carried: Video
    get() = if (related.size <= SyncSchema.RELATED_CARRIED && related.all { it.related.isEmpty() }) this
    else copy(related = related.take(SyncSchema.RELATED_CARRIED).map { it.strippingRelated })
