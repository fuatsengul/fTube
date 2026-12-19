package com.futube.app.data

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request
import java.security.MessageDigest

/** Segment categories SponsorBlock reports. */
enum class SponsorCategory(val raw: String, val title: String, val detail: String, val skippedByDefault: Boolean) {
    SPONSOR("sponsor", "Sponsor", "Paid promotion or a paid mention.", true),
    SELFPROMO("selfpromo", "Self-promotion", "The creator promoting themselves or their merch.", true),
    INTERACTION("interaction", "Subscribe reminders", "“Like and subscribe” reminders.", true),
    INTRO("intro", "Intros", "Title cards and intro animations.", false),
    OUTRO("outro", "Outros / endcards", "Credits and end screens.", false),
    PREVIEW("preview", "Recaps & previews", "Recaps of earlier content, or previews of what's coming.", false),
    MUSIC_OFFTOPIC("music_offtopic", "Non-music sections", "Non-music parts of music videos.", true),
    FILLER("filler", "Filler / tangents", "Tangents and jokes that aren't needed.", false);

    companion object {
        fun fromRaw(raw: String) = entries.firstOrNull { it.raw == raw }
    }
}

/** A stretch of video to skip. */
data class SponsorSegment(val id: String, val category: SponsorCategory, val start: Double, val end: Double) {
    fun contains(time: Double) = time >= start && time < end - 0.25
}

/**
 * Client for SponsorBlock. Uses the privacy-preserving hash-prefix endpoint: only the first four
 * hex characters of SHA-256(videoId) are sent, so the server learns a bucket of thousands of
 * videos rather than the one being watched.
 */
object SponsorBlockApi {
    @Serializable
    private data class Bucket(val videoID: String, val segments: List<Raw> = emptyList())

    @Serializable
    private data class Raw(val UUID: String, val category: String, val actionType: String = "skip", val segment: List<Double>)

    suspend fun segments(http: OkHttpClient, videoId: String, categories: Set<SponsorCategory>): List<SponsorSegment> {
        if (categories.isEmpty()) return emptyList()
        val digest = MessageDigest.getInstance("SHA-256").digest(videoId.toByteArray())
        val prefix = digest.joinToString("") { "%02x".format(it) }.take(4)
        val list = categories.map { it.raw }.sorted().joinToString(",", "[", "]") { "\"$it\"" }
        val url = "https://sponsor.ajay.app/api/skipSegments/$prefix".toHttpUrl().newBuilder()
            .addQueryParameter("categories", list)
            .addQueryParameter("actionTypes", "[\"skip\"]")
            .build()
        return withContext(Dispatchers.IO) {
            http.newCall(Request.Builder().url(url).header("Accept", "application/json").build()).execute().use { response ->
                // 404 simply means nobody has submitted segments for this bucket.
                if (response.code == 404) return@withContext emptyList()
                if (!response.isSuccessful) error("SponsorBlock returned ${response.code}")
                val buckets = StoreJson.decodeFromString(ListSerializer(Bucket.serializer()), response.body.string())
                buckets.firstOrNull { it.videoID == videoId }?.segments.orEmpty().mapNotNull { raw ->
                    val category = SponsorCategory.fromRaw(raw.category) ?: return@mapNotNull null
                    if (raw.actionType != "skip" || raw.segment.size != 2 || category !in categories) return@mapNotNull null
                    if (raw.segment[1] <= raw.segment[0]) return@mapNotNull null
                    SponsorSegment(raw.UUID, category, raw.segment[0], raw.segment[1])
                }.sortedBy { it.start }
            }
        }
    }
}
