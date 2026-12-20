package com.futube.app.data

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.edit
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.builtins.serializer

/** One household title. The stable id distinguishes movies and shows with the same TMDb id. */
@Serializable
data class WatchItem(
    val id: String,
    val isShow: Boolean,
    val tmdbId: Int,
    val title: String,
    val year: String? = null,
    val addedAt: Long = 0,
    val posterPath: String? = null,
    val backdropPath: String? = null,
    val overview: String? = null,
) {
    val label get() = if (year.isNullOrEmpty()) title else "$title ($year)"
    val query get() = if (isShow || year.isNullOrEmpty()) title else "$title $year"
    val poster get() = posterPath?.let { "https://image.tmdb.org/t/p/w342$it" }
    val backdrop get() = backdropPath?.let { "https://image.tmdb.org/t/p/w1280$it" }
    val ns get() = if (isShow) SyncSchema.SHOW else SyncSchema.MOVIE

    fun markKey(profile: String, episode: EpisodeNumber? = null): String {
        if (!isShow) return "$profile/movie:$tmdbId"
        requireNotNull(episode)
        return "$profile/tv:$tmdbId:s${episode.season}e${episode.number}"
    }

    fun wire() = MediaValue(tmdbId, title.takeUnless { isShow }, title.takeIf { isShow }, year,
        addedAt, posterPath, backdropPath, overview)
}

/** The web client stores a movie's title under title and a series title under name. */
@Serializable
data class MediaValue(
    val tmdbId: Int, val title: String? = null, val name: String? = null,
    val year: String? = null, val addedAt: Long? = null,
    val posterPath: String? = null, val backdropPath: String? = null, val overview: String? = null,
) {
    fun item(show: Boolean, timestamp: Long = 0): WatchItem? {
        val text = (title ?: name)?.takeIf { it.isNotBlank() } ?: return null
        if (tmdbId <= 0) return null
        return WatchItem("${if (show) "show" else "movie"}/$tmdbId", show, tmdbId, text, year,
            addedAt ?: timestamp, posterPath, backdropPath, overview)
    }
}

class WatchList(context: Context) : SyncParticipant {
    private val prefs = context.getSharedPreferences("ftube.watchlist", Context.MODE_PRIVATE)
    private val itemList = ListSerializer(WatchItem.serializer())
    private val stringList = ListSerializer(String.serializer())

    var items by mutableStateOf(read(ITEMS, itemList) ?: emptyList()); private set
    private var watched by mutableStateOf(read(WATCHED, stringList)?.toSet() ?: emptySet())
    var sync: SyncSink? = null

    fun contains(item: WatchItem) = items.any { it.id == item.id }

    fun add(item: WatchItem) {
        if (contains(item)) return
        val added = item.copy(addedAt = sync?.now() ?: System.currentTimeMillis())
        saveItems(listOf(added) + items)
        sync?.put(item.ns, item.tmdbId.toString(), MediaValue.serializer(), added.wire())
    }

    fun remove(item: WatchItem) {
        saveItems(items.filterNot { it.id == item.id })
        sync?.delete(item.ns, item.tmdbId.toString())
    }

    fun seen(profile: String, item: WatchItem, ep: EpisodeNumber? = null) = item.markKey(profile, ep) in watched

    fun episodeMarks(profile: String, item: WatchItem) = episodeNumbers(watched, profile, item.tmdbId)

    fun markWatched(profile: String, item: WatchItem, episode: EpisodeNumber? = null, on: Boolean = true) {
        val key = item.markKey(profile, episode)
        if ((key in watched) == on) return
        saveMarks(if (on) watched + key else watched - key)
        if (on) sync?.put(SyncSchema.MEDIA_WATCHED, key, SyncSchema.FlagValue.serializer(), SyncSchema.FlagValue(true))
        else sync?.delete(SyncSchema.MEDIA_WATCHED, key)
    }

    private fun saveItems(list: List<WatchItem>) {
        items = list
        prefs.edit { putString(ITEMS, StoreJson.encodeToString(itemList, list)) }
    }

    private fun saveMarks(marks: Set<String>) {
        watched = marks
        prefs.edit { putString(WATCHED, StoreJson.encodeToString(stringList, marks.toList())) }
    }

    fun unwatched(profile: String?) = items.filter { profile == null || it.isShow || !seen(profile, it) }

    override fun applyRemote(records: List<SyncRecord>) {
        val titles = items.associateByTo(linkedMapOf()) { it.id }
        val marks = watched.toMutableSet()
        for (r in records) when (r.ns) {
            SyncSchema.MOVIE, SyncSchema.SHOW -> {
                if (r.deleted) titles.remove(r.id)
                else SyncSchema.decode(r, MediaValue.serializer())?.item(r.ns == SyncSchema.SHOW, r.updatedAt)
                    ?.takeIf { it.id == r.id }?.let { titles[r.id] = it }
            }
            SyncSchema.MEDIA_WATCHED -> if (r.deleted) marks.remove(r.key) else marks.add(r.key)
        }
        val list = titles.values.sortedByDescending { it.addedAt }
        if (list != items) saveItems(list)
        if (marks != watched) saveMarks(marks)
    }

    // Older builds discarded artwork. Fill in only existing titles, without resetting
    // the sync cursor or importing profiles, settings or deleted records again.
    val needsArtwork get() = items.isNotEmpty() && !prefs.getBoolean("artworkV1", false)

    fun restoreArtwork(records: List<SyncRecord>) {
        val byId = records.associateBy { it.id }
        val list = items.map { item ->
            val r = byId[item.id] ?: return@map item
            val v = SyncSchema.decode(r, MediaValue.serializer()) ?: return@map item
            item.copy(posterPath = item.posterPath ?: v.posterPath, backdropPath = item.backdropPath ?: v.backdropPath,
                overview = item.overview ?: v.overview)
        }
        if (list != items) saveItems(list)
        prefs.edit { putBoolean("artworkV1", true) }
    }

    override fun seed(server: List<SyncRecord>): List<SyncRecord> {
        prefs.edit { putBoolean("artworkV1", true) }
        return emptyList()
    }

    private fun <T> read(key: String, serializer: kotlinx.serialization.KSerializer<T>): T? =
        prefs.getString(key, null)?.let { runCatching { StoreJson.decodeFromString(serializer, it) }.getOrNull() }

    private companion object {
        const val ITEMS = "items"
        const val WATCHED = "watched"
    }
}
