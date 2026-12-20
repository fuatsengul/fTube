package com.futube.app.data

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.IOException
import java.util.concurrent.TimeUnit

@Serializable data class ExternalIds(@SerialName("imdb_id") val imdb: String? = null)
@Serializable data class IMDbScore(val rating: Double? = null)
@Serializable data class FilmRelease(val certification: String = "", val type: Int = 0)
@Serializable data class CountryRating(
    @SerialName("iso_3166_1") val country: String = "",
    val rating: String = "",
    @SerialName("release_dates") val releases: List<FilmRelease> = emptyList(),
)
@Serializable data class Classifications(val results: List<CountryRating> = emptyList()) {
    // Prefer a theatrical classification to promotional screenings or video reissues.
    fun label(): String? {
        for (region in listOf("SE", "US", "GB")) {
            val row = results.firstOrNull { it.country == region } ?: continue
            val code = (listOf(row.rating) + row.releases.sortedBy { when (it.type) {
                3 -> 0
                2 -> 1
                else -> 2
            } }.map { it.certification }).map { it.trim() }
                .firstOrNull { it.isNotEmpty() && it.uppercase() !in listOf("NR", "N/A", "NOT RATED", "UNRATED") }
            if (code != null) return "$region  $code"
        }
        return null
    }
}

private val youtubeId = Regex("[a-zA-Z0-9_-]{11}")

@Serializable data class Promo(
    val key: String = "", val name: String = "", val site: String = "", val type: String = "",
    val official: Boolean = false,
    @SerialName("published_at") val published: String = "",
)

@Serializable data class Promos(val results: List<Promo> = emptyList()) {
    fun trailers(): List<Promo> = results.filter {
        it.site == "YouTube" && it.type == "Trailer" && youtubeId.matches(it.key)
    }.sortedWith(compareByDescending<Promo> { it.official }
        .thenByDescending { it.name.equals("Official Trailer", ignoreCase = true) }
        .thenByDescending { it.published }).distinctBy { it.key }
}

internal fun trailerMatches(videos: List<Video>) = videos.filter {
    youtubeId.matches(it.id) && !it.isLive && it.lengthSeconds in 1..600 &&
        it.title.contains("trailer", ignoreCase = true)
}.distinctBy { it.id }.take(8)

@Serializable data class SourceRating(val source: String, val value: Double? = null)
@Serializable data class Ratings(val ratings: List<SourceRating> = emptyList()) {
    private fun score(source: String, max: Double) = ratings.firstOrNull { it.source == source }
        ?.value?.takeIf { it.isFinite() && it in 0.0..max }
    val critics get() = score("tomatoes", 100.0)?.toInt()
    val imdb get() = score("imdb", 10.0)?.takeIf { it > 0 }
}

/** Optional household account. Only a TMDb id and media type are sent to MDBList. */
class RatingService(http: OkHttpClient) {
    private val client = http.newBuilder().callTimeout(7, TimeUnit.SECONDS).followRedirects(false).build()
    private val cache = android.util.LruCache<String, Pair<Long, Ratings>>(128)

    private suspend fun get(path: String, key: String): String = withContext(Dispatchers.IO) {
        val url = "https://api.mdblist.com/$path".toHttpUrl().newBuilder()
            .addQueryParameter("apikey", key).build()
        client.newCall(Request.Builder().url(url).build()).execute().use {
            if (!it.isSuccessful) throw IOException("MDBList HTTP ${it.code}")
            it.body.string()
        }
    }

    suspend fun test(key: String) { get("user", key) }

    suspend fun lookup(item: WatchItem, key: String): Ratings {
        if (key.isBlank()) return Ratings()
        val path = "tmdb/${if (item.isShow) "show" else "movie"}/${item.tmdbId}"
        val saved = cache.get(path)
        if (saved != null && android.os.SystemClock.elapsedRealtime() - saved.first < 6 * 3600_000L)
            return saved.second
        val response = StoreJson.decodeFromString<Ratings>(get(path, key))
        cache.put(path, android.os.SystemClock.elapsedRealtime() to response)
        return response
    }
}
