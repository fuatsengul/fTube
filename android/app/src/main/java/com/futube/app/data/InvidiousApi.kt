package com.futube.app.data

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.IOException
import java.net.URLDecoder

/**
 * A small client for the Invidious REST API. A port of the tvOS `InvidiousAPI`.
 *
 * @param proxyStreams ask Invidious to proxy stream URLs through itself (`local=true`); the
 *   paths that come back are relative and are resolved against [baseUrl].
 */
class InvidiousApi(
    private val http: OkHttpClient,
    val baseUrl: HttpUrl,
    private val proxyStreams: Boolean,
) {
    class ApiException(message: String) : IOException(message)

    suspend fun trending(): List<Video> =
        get<List<IVVideo>>("api/v1/trending").mapNotNull { it.toVideo() }

    suspend fun popular(): List<Video> =
        get<List<IVVideo>>("api/v1/popular").mapNotNull { it.toVideo() }

    /** Search returns a mix of videos, channels and playlists; only videos are kept. */
    suspend fun search(query: String, page: Int = 1): List<Video> =
        get<List<IVVideo>>("api/v1/search", "q" to query, "page" to page.toString(), "type" to "video")
            .filter { it.type == null || it.type == "video" }
            .mapNotNull { it.toVideo() }

    /** Searches for channels (used by parental controls to build the kids allowlist). */
    suspend fun searchChannels(query: String): List<Channel> =
        get<List<IVChannelResult>>("api/v1/search", "q" to query, "type" to "channel").mapNotNull { c ->
            val id = c.authorId?.takeIf { it.isNotEmpty() } ?: return@mapNotNull null
            Channel(
                id = id,
                name = c.author ?: return@mapNotNull null,
                thumbnailUrl = bestThumbnail(c.authorThumbnails),
                subCountText = c.subCount?.let { Video.abbreviate(it) + " subscribers" },
            )
        }

    /** One page of a channel's uploads, plus the token for the next page. */
    suspend fun channelVideos(id: String, continuation: String? = null): ChannelVideosPage {
        val params = if (continuation.isNullOrEmpty()) emptyArray() else arrayOf("continuation" to continuation)
        val page = get<IVChannelVideos>("api/v1/channels/$id/videos", *params)
        return ChannelVideosPage(page.videos.mapNotNull { it.toVideo() }, page.continuation)
    }

    /** Searches inside a single channel. Used for kids profiles, where results must never leave
     *  the set of channels a parent approved. */
    suspend fun channelSearch(channelId: String, query: String): List<Video> =
        get<List<IVVideo>>("api/v1/channels/$channelId/search", "q" to query)
            .filter { it.type == null || it.type == "video" }
            .mapNotNull { it.toVideo() }

    /** Fans a query out across several channels and merges the results. */
    suspend fun search(query: String, withinChannels: List<String>): List<Video> = coroutineScope {
        withinChannels.map { id -> async { runCatching { channelSearch(id, query) }.getOrDefault(emptyList()) } }
            .awaitAll().flatten().deduplicatedById()
    }

    suspend fun suggestions(query: String): List<String> =
        if (query.isBlank()) emptyList()
        else get<IVSuggestions>("api/v1/search/suggestions", "q" to query).suggestions

    suspend fun videoDetails(id: String): VideoDetails {
        val params = if (proxyStreams) arrayOf("local" to "true") else emptyArray()
        val d = get<IVVideoDetails>("api/v1/videos/$id", *params)
        return VideoDetails(
            video = Video(
                id = d.videoId,
                title = d.title,
                author = d.author,
                authorId = d.authorId,
                lengthSeconds = d.lengthSeconds ?: 0,
                viewCount = d.viewCount,
                publishedText = d.publishedText,
                thumbnailUrl = bestThumbnail(d.videoThumbnails),
                isLive = d.liveNow == true,
                authorThumbnailUrl = d.authorThumbnails?.maxByOrNull { it.width ?: 0 }?.url?.let(::resolve),
                related = d.recommendedVideos.orEmpty().mapNotNull { it.toVideo() }.deduplicatedById(),
            ),
            formats = d.adaptiveFormats.orEmpty().mapNotNull { it.toStreamFormat() },
            progressive = d.formatStreams.orEmpty().mapNotNull { f ->
                val url = f.url?.let(::resolve) ?: return@mapNotNull null
                ProgressiveStream(url, f.resolution?.removeSuffix("p")?.toIntOrNull(), f.container ?: "mp4")
            },
            hlsUrl = d.hlsUrl?.let(::resolve),
            dashUrl = d.dashUrl?.let(::resolve),
            captions = d.captions.orEmpty().mapNotNull { c ->
                resolve(c.url)?.let { Caption(c.label, c.languageCode.orEmpty(), it) }
            },
        )
    }

    // region Transport

    private suspend inline fun <reified T> get(path: String, vararg query: Pair<String, String>): T =
        withContext(Dispatchers.IO) {
            val url = baseUrl.newBuilder().apply {
                addPathSegments(path)
                query.forEach { (k, v) -> addQueryParameter(k, v) }
            }.build()
            val request = Request.Builder().url(url).header("Accept", "application/json").build()
            http.newCall(request).execute().use { response ->
                if (!response.isSuccessful) throw ApiException("Server returned status ${response.code}.")
                val body = response.body.string()
                try {
                    json.decodeFromString<T>(body)
                } catch (e: Exception) {
                    throw ApiException("Could not read server response: ${e.message}")
                }
            }
        }

    /**
     * Resolves a URL from the server. With `local=true` Invidious returns proxied paths that are
     * relative (`/videoplayback?…`) and must be resolved against the instance.
     */
    fun resolve(url: String): String? = when {
        url.startsWith("//") -> "https:$url"
        url.startsWith("/") -> baseUrl.resolve(url)?.toString()
        else -> url.toHttpUrlOrNull()?.toString() ?: url.takeIf { it.isNotBlank() }
    }

    /** The smallest thumbnail that still covers a card; maxres wastes bandwidth and decode time. */
    private fun bestThumbnail(thumbs: List<IVThumbnail>?): String? {
        val byWidth = thumbs.orEmpty().sortedBy { it.width ?: 0 }
        val pick = byWidth.firstOrNull { (it.width ?: 0) >= 640 } ?: byWidth.lastOrNull()
        return pick?.url?.let(::resolve)
    }

    private fun IVVideo.toVideo(): Video? {
        val id = videoId?.takeIf { it.isNotEmpty() } ?: return null
        return Video(
            id = id,
            title = title.orEmpty(),
            author = author.orEmpty(),
            authorId = authorId.orEmpty(),
            lengthSeconds = lengthSeconds ?: 0,
            viewCount = viewCount,
            publishedText = publishedText,
            thumbnailUrl = bestThumbnail(videoThumbnails),
            isLive = liveNow == true,
        )
    }

    private fun IVAdaptiveFormat.toStreamFormat(): StreamFormat? {
        val rawType = type ?: return null
        val absolute = url?.let(::resolve) ?: return null
        val mime = rawType.substringBefore(";").trim()
        val codecs = CODECS.find(rawType)?.groupValues?.get(1)?.trim().orEmpty()
        val family = when {
            codecs.startsWith("av01") -> CodecFamily.AV1
            codecs.startsWith("vp9") || codecs.startsWith("vp09") -> CodecFamily.VP9
            codecs.startsWith("avc1") -> CodecFamily.H264
            codecs.startsWith("mp4a") -> CodecFamily.AAC
            codecs.startsWith("opus") -> CodecFamily.OPUS
            else -> CodecFamily.OTHER
        }
        val (w, h) = size?.split("x")?.mapNotNull { it.toIntOrNull() }?.takeIf { it.size == 2 }
            ?.let { it[0] to it[1] } ?: (null to null)
        val tags = xtags(absolute)
        val transfer = colorInfo?.transferCharacteristics.orEmpty()
        return StreamFormat(
            itag = itag.orEmpty(),
            url = absolute,
            mimeType = mime,
            codecs = codecs,
            family = family,
            bitrate = bitrate?.toLongOrNull() ?: 0,
            initRange = init,
            indexRange = index,
            width = w,
            height = h,
            qualityHeight = resolution?.removeSuffix("p")?.toIntOrNull(),
            fps = fps,
            isHdr = transfer.contains("SMPTEST2084") || transfer.contains("ARIB_STD_B67"),
            colorTransfer = when {
                transfer.contains("SMPTEST2084") -> 16
                transfer.contains("ARIB_STD_B67") -> 18
                else -> null
            },
            audioLanguage = tags["lang"].orEmpty(),
            audioIsOriginal = tags["acont"] == "original" || audioTrack?.audioIsDefault == true,
            audioIsDrc = tags["drc"] == "1",
            audioName = audioTrack?.displayName,
            audioContentType = tags["acont"],
            audioSampleRate = audioSampleRate,
            audioChannels = audioChannels,
        )
    }

    companion object {
        val json = Json {
            ignoreUnknownKeys = true
            isLenient = true
            coerceInputValues = true
            explicitNulls = false
        }

        private val CODECS = Regex("codecs=\"([^\"]+)\"")

        /** Parses `xtags=acont=original:drc=1:lang=en-US` out of a stream URL. */
        fun xtags(url: String): Map<String, String> {
            val raw = url.substringAfter("xtags=", "").substringBefore("&")
            if (raw.isEmpty()) return emptyMap()
            return URLDecoder.decode(raw, "UTF-8").split(":").mapNotNull { pair ->
                pair.split("=", limit = 2).takeIf { it.size == 2 }?.let { it[0] to it[1] }
            }.toMap()
        }
    }
    // endregion
}

// region Raw Invidious JSON

@Serializable
internal data class IVThumbnail(val url: String, val width: Int? = null, val height: Int? = null)

@Serializable
internal data class IVVideo(
    val type: String? = null,
    val videoId: String? = null,
    val title: String? = null,
    val author: String? = null,
    val authorId: String? = null,
    val lengthSeconds: Int? = null,
    val viewCount: Long? = null,
    val publishedText: String? = null,
    val videoThumbnails: List<IVThumbnail>? = null,
    val liveNow: Boolean? = null,
)

@Serializable
internal data class IVColorInfo(
    val primaries: String? = null,
    val transferCharacteristics: String? = null,
    val matrixCoefficients: String? = null,
)

@Serializable
internal data class IVAudioTrack(val id: String? = null, val displayName: String? = null, val audioIsDefault: Boolean? = null)

@Serializable
internal data class IVAdaptiveFormat(
    val url: String? = null,
    val itag: String? = null,
    val type: String? = null,
    val init: String? = null,
    val index: String? = null,
    val bitrate: String? = null,
    val clen: String? = null,
    val size: String? = null,
    val resolution: String? = null,
    val fps: Int? = null,
    val colorInfo: IVColorInfo? = null,
    val audioTrack: IVAudioTrack? = null,
    val audioSampleRate: Int? = null,
    val audioChannels: Int? = null,
)

@Serializable
internal data class IVFormatStream(val url: String? = null, val container: String? = null, val resolution: String? = null)

@Serializable
internal data class IVCaption(val label: String, val languageCode: String? = null, val url: String)

@Serializable
internal data class IVVideoDetails(
    val videoId: String,
    val title: String = "",
    val author: String = "",
    val authorId: String = "",
    val lengthSeconds: Int? = null,
    val viewCount: Long? = null,
    val publishedText: String? = null,
    val videoThumbnails: List<IVThumbnail>? = null,
    val authorThumbnails: List<IVThumbnail>? = null,
    val liveNow: Boolean? = null,
    val hlsUrl: String? = null,
    val dashUrl: String? = null,
    val formatStreams: List<IVFormatStream>? = null,
    val adaptiveFormats: List<IVAdaptiveFormat>? = null,
    val captions: List<IVCaption>? = null,
    val recommendedVideos: List<IVVideo>? = null,
)

@Serializable
internal data class IVChannelResult(
    val author: String? = null,
    val authorId: String? = null,
    val authorThumbnails: List<IVThumbnail>? = null,
    val subCount: Long? = null,
)

@Serializable
internal data class IVChannelVideos(val videos: List<IVVideo> = emptyList(), val continuation: String? = null)

@Serializable
internal data class IVSuggestions(val suggestions: List<String> = emptyList())

// endregion
