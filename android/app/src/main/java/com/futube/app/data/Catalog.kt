package com.futube.app.data

import com.futube.app.torrent.TorrentFile
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import java.net.URLEncoder
import java.time.LocalDate

data class EpisodeNumber(val season: Int, val number: Int) : Comparable<EpisodeNumber> {
    override fun compareTo(other: EpisodeNumber) = compareValuesBy(this, other, { it.season }, { it.number })
    val label get() = "S${season.toString().padStart(2, '0')}E${number.toString().padStart(2, '0')}"

    /** A season pack must not silently play its largest file. */
    fun pick(files: List<TorrentFile>): TorrentFile? {
        val videos = files.filter { it.isVideo && !it.looksLikeSample }
        val tagged = videos.mapNotNull { f ->
            val m = episodeTag.find(f.name) ?: return@mapNotNull null
            EpisodeNumber(m.groupValues[1].toInt(), m.groupValues[2].toInt()) to f
        }
        return if (tagged.isEmpty()) videos.singleOrNull() else tagged.firstOrNull { it.first == this }?.second
    }
}

private val episodeTag = Regex("""(?:s|\b)(\d{1,3})[ ._-]*[ex](\d{1,4})(?!\d)""", RegexOption.IGNORE_CASE)
private val markPattern = Regex("""s(\d{1,3})e(\d{1,4})""")

internal fun episodeNumbers(keys: Set<String>, profile: String, id: Int): Set<EpisodeNumber> {
    val prefix = "$profile/tv:$id:"
    return keys.mapNotNullTo(mutableSetOf()) { key ->
        if (!key.startsWith(prefix)) return@mapNotNullTo null
        val match = markPattern.matchEntire(key.removePrefix(prefix)) ?: return@mapNotNullTo null
        EpisodeNumber(match.groupValues[1].toInt(), match.groupValues[2].toInt())
    }
}

@Serializable
data class Season(
    @SerialName("season_number") val number: Int,
    @SerialName("episode_count") val count: Int = 0,
    @SerialName("air_date") val date: String? = null,
)

@Serializable
data class Episode(
    @SerialName("season_number") val season: Int,
    @SerialName("episode_number") val number: Int,
    @SerialName("air_date") val date: String? = null,
    @SerialName("still_path") val still: String? = null,
    val name: String = "",
    val overview: String = "",
) {
    val id get() = EpisodeNumber(season, number)
    val aired get() = date.isNullOrBlank() || date <= LocalDate.now().toString()
}

@Serializable
data class CatalogTitle(
    val id: Int, val title: String? = null, val name: String? = null,
    @SerialName("poster_path") val poster: String? = null,
    @SerialName("backdrop_path") val backdrop: String? = null,
    @SerialName("release_date") val release: String? = null,
    @SerialName("first_air_date") val firstAir: String? = null,
    val overview: String? = null, val adult: Boolean = false,
    val seasons: List<Season> = emptyList(),
    @SerialName("last_episode_to_air") val last: Episode? = null,
    @SerialName("imdb_id") val imdb: String? = null,
    @SerialName("external_ids") val external: ExternalIds? = null,
    @SerialName("release_dates") val releases: Classifications? = null,
    @SerialName("content_ratings") val classifications: Classifications? = null,
    val videos: Promos? = null,
) {
    val imdbId get() = (imdb ?: external?.imdb)?.takeIf { it.matches(Regex("tt[0-9]+")) }
    val age get() = (classifications ?: releases)?.label()

    fun item(show: Boolean) = if (adult) null else MediaValue(id, title, name, (release ?: firstAir)?.take(4),
        posterPath = poster, backdropPath = backdrop, overview = overview).item(show)

    val regular get() = seasons.filter { it.number > 0 && it.count > 0 }.sortedBy { it.number }

    /** Same progression as the web show page, including season boundaries. */
    fun next(marks: Set<EpisodeNumber>): EpisodeNumber? {
        val previous = marks.maxOrNull()
        for (s in regular) {
            if (previous != null && previous.season > s.number) continue
            val n = if (previous?.season == s.number) previous.number + 1 else 1
            if (n > s.count) continue
            val candidate = EpisodeNumber(s.number, n)
            if (last != null && candidate > last.id) return null
            if (!s.date.isNullOrBlank() && s.date > LocalDate.now().toString()) return null
            return candidate
        }
        return null
    }
}

@Serializable private data class Titles(val results: List<CatalogTitle>)
@Serializable private data class Episodes(val episodes: List<Episode>)
@Serializable data class Room(val id: String, val name: String, val online: Boolean, val playing: Playing? = null)
@Serializable data class Playing(
    val profile: String? = null, val video: PlayingVideo? = null, val at: Long = 0,
    val paused: Boolean = false, val buffering: Boolean = false, val position: Double = 0.0,
)
@Serializable data class PlayingVideo(val id: String? = null)

internal fun Room.started(previous: Room, profile: String, video: Video, position: Double): Boolean {
    val now = playing ?: return false
    return online && id == previous.id && now.at > (previous.playing?.at ?: 0) && now.profile == profile &&
        now.video?.id == video.id && !now.buffering && !now.paused &&
        (video.isLive || now.position in (position - 5.0)..(position + 25.0))
}
@Serializable private data class Rooms(val devices: List<Room> = emptyList())

internal fun transferPayload(video: Video, profile: String, position: Double) = buildJsonObject {
    put("profile", profile)
    if (!video.isLive && position.isFinite() && position > 0) put("startSeconds", position)
    val torrent = video.torrent
    if (torrent == null) {
        put("kind", "youtube")
        put("videoId", video.id)
    } else {
        put("kind", "magnet")
        put("title", video.title)
        put("magnet", torrent.magnet)
        put("fileIndex", torrent.fileIndex)
    }
}

private fun encode(s: String) = URLEncoder.encode(s, "UTF-8").replace("+", "%20")

class Catalog(private val sync: SyncEngine) {
    private suspend inline fun <reified T> read(path: String): T = withContext(Dispatchers.IO) {
        StoreJson.decodeFromString<T>(sync.household(path))
    }

    suspend fun browse(show: Boolean, section: String, query: String, page: Int): List<WatchItem> {
        val type = if (show) "tv" else "movie"
        val path = when (section) {
            "search" -> "search/$type?query=${encode(query)}&"
            "trending" -> "trending/$type/week?"
            else -> "$type/top_rated?"
        }
        return read<Titles>("tmdb/${path}page=$page").results.mapNotNull { it.item(show) }
    }

    suspend fun details(item: WatchItem): CatalogTitle {
        val path = if (item.isShow) "tv/${item.tmdbId}?append_to_response=external_ids,content_ratings"
            else "movie/${item.tmdbId}?append_to_response=videos,release_dates"
        return read<CatalogTitle>("tmdb/$path")
    }

    suspend fun imdb(id: String) = read<Map<String, IMDbScore>>("imdb?ids=${encode(id)}")[id]?.rating
        ?.takeIf { it > 0.0 && it <= 10.0 }
    suspend fun episodes(id: Int, season: Int) = read<Episodes>("tmdb/tv/$id/season/$season").episodes
    suspend fun rooms() = read<Rooms>("devices").devices.filter { it.id != sync.deviceId && it.online }

    suspend fun send(room: Room, profile: String, video: Video, position: Double) {
        sync.household("devices/${encode(room.id)}/play", transferPayload(video, profile, position))
    }
}
