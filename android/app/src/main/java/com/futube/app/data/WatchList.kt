package com.futube.app.data

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.edit
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.builtins.serializer

/** A movie or show on the household's watch list. */
@Serializable
data class WatchItem(
    /** "movie/<tmdb id>" or "show/<tmdb id>". */
    val id: String,
    val isShow: Boolean,
    val tmdbId: Int,
    val title: String,
    val year: String? = null,
    val addedAt: Long = 0,
) {
    val label: String get() = if (year.isNullOrEmpty()) title else "$title ($year)"

    /** What to search the indexers for. A show's year is when it started, which release names
     *  don't carry — so shows go by name alone. */
    val query: String get() = if (isShow || year.isNullOrEmpty()) title else "$title $year"
}

/**
 * The household's movies and shows, added on the web page (`movie` and `show` records), and
 * which of them each profile marked watched (`mediaWatched`). The TV only reads them: each entry
 * is offered on the Torrents tab as a ready-made search.
 */
class WatchList(context: Context) : SyncParticipant {
    private val prefs = context.getSharedPreferences("ftube.watchlist", Context.MODE_PRIVATE)
    private val itemList = ListSerializer(WatchItem.serializer())
    private val stringList = ListSerializer(String.serializer())

    var items by mutableStateOf(read(ITEMS, itemList) ?: emptyList()); private set
    private var watched by mutableStateOf(read(WATCHED, stringList)?.toSet() ?: emptySet())

    /** Everything, less the movies this profile has already seen. */
    fun unwatched(profile: String?): List<WatchItem> {
        if (profile == null) return items
        return items.filter { it.isShow || "$profile/movie:${it.tmdbId}" !in watched }
    }

    @Serializable
    private data class MediaValue(
        val tmdbId: Int, val title: String? = null, val name: String? = null,
        val year: String? = null, val addedAt: Long? = null,
    )

    override fun applyRemote(records: List<SyncRecord>) {
        var list = items
        var marks = watched
        for (r in records) when (r.ns) {
            SyncSchema.MOVIE, SyncSchema.SHOW -> {
                val id = "${r.ns}/${r.key}"
                list = list.filter { it.id != id }
                val v = SyncSchema.decode(r, MediaValue.serializer()) ?: continue
                val title = v.title ?: v.name ?: continue
                list = list + WatchItem(id, r.ns == SyncSchema.SHOW, v.tmdbId, title, v.year, v.addedAt ?: r.updatedAt)
            }
            SyncSchema.MEDIA_WATCHED -> marks = if (r.deleted) marks - r.key else marks + r.key
        }
        list = list.sortedByDescending { it.addedAt }
        if (list != items) {
            items = list
            prefs.edit { putString(ITEMS, StoreJson.encodeToString(itemList, list)) }
        }
        if (marks != watched) {
            watched = marks
            prefs.edit { putString(WATCHED, StoreJson.encodeToString(stringList, marks.toList())) }
        }
    }

    /** Nothing to offer: the list lives on the server. */
    override fun seed(server: List<SyncRecord>): List<SyncRecord> = emptyList()

    private fun <T> read(key: String, serializer: kotlinx.serialization.KSerializer<T>): T? =
        prefs.getString(key, null)?.let { runCatching { StoreJson.decodeFromString(serializer, it) }.getOrNull() }

    private companion object {
        const val ITEMS = "items"
        const val WATCHED = "watched"
    }
}
