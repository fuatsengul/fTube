package com.futube.app.torrent

import android.content.Context
import com.futube.app.data.AppSettings
import com.futube.app.data.Library
import com.futube.app.data.ServerUrl
import com.futube.app.data.StoreJson
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.File
import java.io.IOException
import java.util.Locale
import java.util.concurrent.TimeUnit

private val JSON_TYPE = "application/json".toMediaType()

// region TorrServer

/** Client for TorrServer, which turns a magnet into an HTTP stream the player can read. */
class TorrServerApi(http: OkHttpClient, val baseUrl: String) {
    private val http = http.newBuilder().readTimeout(30, TimeUnit.SECONDS).build()

    data class Torrent(val hash: String, val name: String, val files: List<TorrentFile>) {
        fun videoFor(index: Int?): TorrentFile? =
            if (index == null) primaryVideo else files.firstOrNull { it.id == index && it.isVideo }

        val primaryVideo: TorrentFile? get() = files.filter { it.isVideo && !it.looksLikeSample }.maxByOrNull { it.lengthBytes }
    }

    data class Stats(
        val downloadBytesPerSecond: Double,
        val uploadBytesPerSecond: Double,
        val seeders: Int,
        val peers: Int,
        val cachedBytes: Long,
    ) {
        val downloadText get() = rateText(downloadBytesPerSecond)
        val uploadText get() = rateText(uploadBytesPerSecond)
        val cachedText get() = String.format(Locale.US, "%.0f MB", cachedBytes / 1e6)

        companion object {
            fun rateText(bps: Double): String {
                val mbit = bps * 8 / 1_000_000
                return if (mbit >= 10) String.format(Locale.US, "%.0f Mbps", mbit) else String.format(Locale.US, "%.1f Mbps", mbit)
            }
        }
    }

    @Serializable private data class FileDto(val id: Int, val path: String, val length: Long)
    @Serializable private data class TorrentDto(
        val hash: String? = null, val title: String? = null, val name: String? = null,
        val file_stats: List<FileDto>? = null,
        val download_speed: Double? = null, val upload_speed: Double? = null,
        val connected_seeders: Int? = null, val active_peers: Int? = null, val preloaded_bytes: Long? = null,
    )
    /** A torrent TorrServer is holding, whoever added it: this TV, another one, its web page. */
    data class ServerTorrent(val hash: String, val name: String, val sizeBytes: Long, val stats: Stats, val isActive: Boolean) {
        val magnet get() = "magnet:?xt=urn:btih:$hash"
    }

    @Serializable private data class ListDto(
        val hash: String? = null, val title: String? = null, val name: String? = null,
        val torrent_size: Long? = null, val stat: Int? = null,
        val download_speed: Double? = null, val upload_speed: Double? = null,
        val connected_seeders: Int? = null, val active_peers: Int? = null, val preloaded_bytes: Long? = null,
    )
    @Serializable private data class ProbeDto(val streams: List<Dur>? = null, val format: Dur? = null)
    @Serializable private data class Dur(val duration: String? = null)

    suspend fun version(): String = withContext(Dispatchers.IO) {
        http.newCall(Request.Builder().url("$baseUrl/echo").build()).execute().use {
            if (!it.isSuccessful) throw IOException("TorrServer returned HTTP ${it.code}.")
            it.body.string().trim()
        }
    }

    /** Adds a magnet and waits until TorrServer has its file list (which needs peers). */
    suspend fun openTorrent(magnet: String, timeoutMs: Long = 45_000): Torrent {
        val added = post(buildJsonObject { put("action", "add"); put("link", magnet); put("save_to_db", false) })
        val hash = added.hash?.takeIf { it.isNotEmpty() } ?: throw IOException(NO_METADATA)
        val deadline = System.currentTimeMillis() + timeoutMs
        while (System.currentTimeMillis() < deadline) {
            currentCoroutineContext().ensureActive()
            val t = post(buildJsonObject { put("action", "get"); put("hash", hash) })
            val files = t.file_stats
            if (!files.isNullOrEmpty()) {
                return Torrent(hash, t.title ?: t.name ?: "Torrent", files.map { TorrentFile(it.id, it.path, it.length) })
            }
            delay(1000)
        }
        throw IOException(NO_METADATA)
    }

    fun streamUrl(hash: String, file: TorrentFile): String =
        "$baseUrl/stream".toHttpUrl().newBuilder()
            .addPathSegment(file.name)
            .addQueryParameter("link", hash)
            .addQueryParameter("index", file.id.toString())
            .addQueryParameter("play", null)
            .build().toString()

    suspend fun stats(hash: String): Stats {
        val d = post(buildJsonObject { put("action", "get"); put("hash", hash) })
        return Stats(d.download_speed ?: 0.0, d.upload_speed ?: 0.0, d.connected_seeders ?: 0, d.active_peers ?: 0, d.preloaded_bytes ?: 0)
    }

    /** The file's duration from TorrServer's ffprobe endpoint, used to turn bytes into runway. */
    suspend fun durationSeconds(hash: String, index: Int): Double? = withContext(Dispatchers.IO) {
        runCatching {
            http.newCall(Request.Builder().url("$baseUrl/ffp/$hash/$index").build()).execute().use { r ->
                val probe = StoreJson.decodeFromString(ProbeDto.serializer(), r.body.string())
                probe.format?.duration?.toDoubleOrNull()?.takeIf { it > 0 }
                    ?: probe.streams.orEmpty().firstNotNullOfOrNull { s -> s.duration?.toDoubleOrNull()?.takeIf { it > 0 } }
            }
        }.getOrNull()
    }

    /** Everything on the server, busiest first. */
    suspend fun list(): List<ServerTorrent> =
        StoreJson.decodeFromString(ListSerializer(ListDto.serializer()), postRaw(buildJsonObject { put("action", "list") }))
            .mapNotNull { d ->
                val hash = d.hash?.takeIf { it.isNotEmpty() } ?: return@mapNotNull null
                ServerTorrent(
                    hash = hash,
                    name = d.title?.takeIf { it.isNotBlank() } ?: d.name ?: hash,
                    sizeBytes = d.torrent_size ?: 0,
                    stats = Stats(d.download_speed ?: 0.0, d.upload_speed ?: 0.0, d.connected_seeders ?: 0, d.active_peers ?: 0, d.preloaded_bytes ?: 0),
                    // TorrServer's states: 0 added, 1 getting info, 2 preloading, 3 working, 4 closed, 5 in db.
                    isActive = (d.stat ?: 0) in 1..3,
                )
            }
            .sortedByDescending { it.stats.downloadBytesPerSecond }

    suspend fun remove(hash: String) {
        runCatching { postRaw(buildJsonObject { put("action", "rem"); put("hash", hash) }) }
    }

    private suspend fun post(body: JsonElement): TorrentDto =
        StoreJson.decodeFromString(TorrentDto.serializer(), postRaw(body))

    private suspend fun postRaw(body: JsonElement): String = withContext(Dispatchers.IO) {
        val request = Request.Builder().url("$baseUrl/torrents").post(body.toString().toRequestBody(JSON_TYPE)).build()
        http.newCall(request).execute().use {
            if (!it.isSuccessful) throw IOException("TorrServer returned HTTP ${it.code}.")
            it.body.string()
        }
    }

    companion object {
        const val NO_METADATA = "Couldn't get the file list — the torrent may have no seeders."

        fun from(http: OkHttpClient, settings: AppSettings): TorrServerApi? =
            ServerUrl.parse(settings.torrServerUrl)?.let { TorrServerApi(http, it) }
    }
}

// endregion

// region Prowlarr

data class ReleaseResults(val releases: List<TorrentRelease>, val incomplete: Boolean)

class SearchFailure(message: String) : IOException(message)

class ProwlarrApi(
    http: OkHttpClient, private val baseUrl: String, private val apiKey: String,
    private val budgetMs: Long = 15_000, private val settleMs: Long = 1_200,
) {
    private val http = http.newBuilder().callTimeout(budgetMs, TimeUnit.MILLISECONDS).build()

    @Serializable private data class Capabilities(val categories: List<CategoryDto> = emptyList())
    @Serializable private data class IndexerDto(
        val name: String, val enable: Boolean = true, val id: Int? = null,
        val protocol: String = "torrent", val capabilities: Capabilities? = null,
    ) {
        fun supports(categories: List<Int>): Boolean {
            val bands = capabilities?.categories.orEmpty().mapNotNull { it.id }
                .filter { it in 1000..99999 }.map { it / 1000 * 1000 }
            return bands.isEmpty() || bands.any { it in categories }
        }
    }
    @Serializable private data class CategoryDto(val id: Int? = null)
    @Serializable private data class ReleaseDto(
        val title: String? = null, val indexer: String? = null, val size: Long? = null,
        val seeders: Int? = null, val leechers: Int? = null, val guid: String? = null,
        val magnetUrl: String? = null, val infoHash: String? = null, val categories: List<CategoryDto>? = null,
    )

    private suspend fun enabled() =
        StoreJson.decodeFromString(ListSerializer(IndexerDto.serializer()), get("api/v1/indexer"))
            .filter { it.enable && it.protocol.equals("torrent", ignoreCase = true) }

    suspend fun indexers(): List<String> = withContext(Dispatchers.IO) { enabled().map { it.name } }

    // One slow indexer holds up Prowlarr's combined search. Ask separately and give
    // other sources a short window to join the first usable answer.
    suspend fun search(
        query: String, categories: List<Int> = listOf(MOVIES, TV), limit: Int = 100, waitForAll: Boolean = false,
    ): ReleaseResults =
        withContext(Dispatchers.IO) {
            val hits = mutableListOf<TorrentRelease>()
            var completed = 0
            var expected = 0
            var failure: Throwable? = null
            withTimeoutOrNull(budgetMs) {
                val list = try {
                    withTimeoutOrNull(2_500) { enabled() }
                } catch (e: CancellationException) { throw e }
                catch (e: SearchFailure) { throw e }
                catch (_: Exception) { null }
                // Some installations only expose the combined search endpoint.
                val ids = list?.filter { it.supports(categories) }?.map { it.id }?.distinct()
                if (ids?.isEmpty() == true) throw SearchFailure("No enabled indexer supports this category.")
                val sources = if (ids == null || null in ids) listOf(null) else ids
                expected = sources.size
                val answers = Channel<Result<List<TorrentRelease>>>(expected)
                val jobs = sources.map { id ->
                    launch {
                        val result = try { Result.success(queryOne(query, categories, limit, id)) }
                        catch (e: CancellationException) { throw e }
                        catch (e: Exception) { Result.failure(e) }
                        answers.send(result)
                    }
                }
                suspend fun collectOne() {
                    answers.receive().fold({ hits.addAll(it) }, { failure = it })
                    completed++
                }
                try {
                    while (completed < expected && (hits.isEmpty() || waitForAll)) collectOne()
                    if (completed < expected) withTimeoutOrNull(settleMs) {
                        while (completed < expected) collectOne()
                    }
                } finally {
                    jobs.forEach { it.cancel() }
                }
            }
            if (hits.isEmpty()) {
                if (completed < expected || expected == 0) throw SearchFailure("Search timed out. Check Prowlarr or try again.")
                failure?.let { error ->
                    if (error is SearchFailure) throw error
                    throw SearchFailure("An indexer failed. Check Prowlarr or try again.")
                }
            }
            ReleaseResults(hits.sortedByDescending { it.seeders }.distinctBy { it.id }.take(limit),
                completed < expected || failure != null)
        }

    private suspend fun queryOne(query: String, categories: List<Int>, limit: Int, id: Int?): List<TorrentRelease> {
        val params = mutableListOf("query" to query, "type" to "search", "limit" to limit.toString())
        if (id != null) params += "indexerIds" to id.toString()
        categories.forEach { params += "categories" to it.toString() }
        val results = StoreJson.decodeFromString(ListSerializer(ReleaseDto.serializer()), get("api/v1/search", params))
        return results.mapNotNull { it.toRelease() }.filter { r ->
            val bands = r.categoryIds.map { it / 1000 * 1000 }
            ADULT !in bands && (bands.isEmpty() || bands.any { it in categories })
        }
    }

    private fun ReleaseDto.toRelease(): TorrentRelease? {
        val title = title ?: return null
        val magnet = when {
            guid?.startsWith("magnet:") == true -> guid
            !infoHash.isNullOrEmpty() -> "magnet:?xt=urn:btih:$infoHash&dn=" + java.net.URLEncoder.encode(title, "UTF-8")
            magnetUrl?.startsWith("magnet:") == true -> magnetUrl
            else -> return null
        }
        return TorrentRelease(
            id = infoHash?.takeIf { it.isNotBlank() }?.lowercase() ?: guid?.takeIf { it.isNotBlank() } ?: magnet, title = title, indexer = indexer ?: "Unknown",
            sizeBytes = size ?: 0, seeders = seeders ?: 0, leechers = leechers ?: 0, magnet = magnet,
            categoryIds = categories.orEmpty().mapNotNull { it.id },
        )
    }

    private suspend fun get(path: String, query: List<Pair<String, String>> = emptyList()): String = withContext(Dispatchers.IO) {
        val url = (baseUrl.toHttpUrlOrNull() ?: throw IOException("Bad Prowlarr address")).newBuilder().apply {
            addPathSegments(path)
            query.forEach { (k, v) -> addQueryParameter(k, v) }
        }.build()
        val request = Request.Builder().url(url).header("X-Api-Key", apiKey).header("Accept", "application/json").build()
        suspendCancellableCoroutine { continuation ->
            val call = http.newCall(request)
            continuation.invokeOnCancellation { call.cancel() }
            call.enqueue(object : okhttp3.Callback {
                override fun onFailure(call: okhttp3.Call, e: IOException) {
                    continuation.resumeWith(Result.failure(e))
                }
                override fun onResponse(call: okhttp3.Call, response: okhttp3.Response) {
                    continuation.resumeWith(runCatching {
                        response.use {
                            if (it.code == 401 || it.code == 403) throw SearchFailure("Prowlarr rejected the API key.")
                            if (!it.isSuccessful) throw IOException("Prowlarr returned HTTP ${it.code}.")
                            it.body.string()
                        }
                    })
                }
            })
        }
    }

    companion object {
        const val MOVIES = 2000
        const val TV = 5000
        const val ADULT = 6000

        fun from(http: OkHttpClient, settings: AppSettings): ProwlarrApi? {
            if (settings.prowlarrApiKey.isEmpty()) return null
            val url = ServerUrl.parse(settings.prowlarrUrl) ?: return null
            return ProwlarrApi(http, url, settings.prowlarrApiKey)
        }
    }
}

// endregion

// region OpenSubtitles

data class SubtitleResult(
    /** file_id, what you pass to /download. */
    val id: Int,
    val language: String,
    val release: String,
    val downloads: Int,
    val hearingImpaired: Boolean,
    val hashMatch: Boolean,
) {
    val languageName: String
        get() = Locale.forLanguageTag(language).getDisplayLanguage(Locale.ENGLISH).ifBlank { language.uppercase() }
            .replaceFirstChar { it.titlecase(Locale.ENGLISH) }

    val subtitle: String
        get() = buildList {
            if (hashMatch) add("exact match")
            add("$downloads downloads")
            if (hearingImpaired) add("SDH")
        }.joinToString(" · ")
}

/** OpenSubtitles needs a per-application key for every request; there's no anonymous access. */
class OpenSubtitlesApi(
    private val http: OkHttpClient,
    private val context: Context,
    private val apiKey: String,
    private val username: String,
    private val password: String,
) {
    @Serializable private data class SearchResponse(val data: List<Item> = emptyList())
    @Serializable private data class Item(val attributes: Attributes)
    @Serializable private data class Attributes(
        val language: String? = null, val release: String? = null, val download_count: Int? = null,
        val hearing_impaired: Boolean? = null, val moviehash_match: Boolean? = null, val files: List<FileRef>? = null,
    )
    @Serializable private data class FileRef(val file_id: Int? = null, val file_name: String? = null)
    @Serializable private data class LoginResponse(val token: String? = null, val message: String? = null)
    @Serializable private data class DownloadResponse(val link: String? = null, val message: String? = null)
    @Serializable private data class ErrorResponse(val message: String? = null)

    suspend fun search(hash: String?, query: String?, languages: List<String>): List<SubtitleResult> = withContext(Dispatchers.IO) {
        val url = "$BASE/subtitles".toHttpUrl().newBuilder().apply {
            if (!hash.isNullOrEmpty()) addQueryParameter("moviehash", hash)
            if (!query.isNullOrEmpty()) addQueryParameter("query", query)
            if (languages.isNotEmpty()) addQueryParameter("languages", languages.joinToString(","))
        }.build()
        if (hash.isNullOrEmpty() && query.isNullOrEmpty()) return@withContext emptyList()
        val body = execute(base(Request.Builder().url(url)).build())
        StoreJson.decodeFromString(SearchResponse.serializer(), body).data.mapNotNull { item ->
            val a = item.attributes
            val file = a.files?.firstOrNull() ?: return@mapNotNull null
            val fileId = file.file_id ?: return@mapNotNull null
            SubtitleResult(fileId, a.language ?: "??", a.release ?: file.file_name ?: "Subtitle",
                a.download_count ?: 0, a.hearing_impaired ?: false, a.moviehash_match ?: false)
        }.sortedWith(compareByDescending<SubtitleResult> { it.hashMatch }.thenByDescending { it.downloads })
    }

    /** Downloads a subtitle to the cache (keeping .srt so the player picks the right parser). */
    suspend fun downloadSubtitleFile(fileId: Int): File = withContext(Dispatchers.IO) {
        val token = loginToken()
        val request = base(Request.Builder().url("$BASE/download"))
            .header("Authorization", "Bearer $token")
            .post("{\"file_id\":$fileId}".toRequestBody(JSON_TYPE))
            .build()
        val decoded = StoreJson.decodeFromString(DownloadResponse.serializer(), execute(request))
        val link = decoded.link ?: throw IOException(decoded.message ?: "No download link returned.")
        val bytes = http.newCall(Request.Builder().url(link).header("User-Agent", USER_AGENT).build()).execute().use {
            if (!it.isSuccessful) throw IOException("Couldn't fetch the subtitle file (HTTP ${it.code}).")
            it.body.bytes()
        }
        if (bytes.isEmpty()) throw IOException("The subtitle file was empty.")
        Library.subtitleFile(context, fileId).apply { writeBytes(bytes) }
    }

    private fun loginToken(): String {
        val cached = token
        if (cached != null && System.currentTimeMillis() - tokenIssued < 20 * 3600_000L) return cached
        if (username.isEmpty() || password.isEmpty()) throw IOException("Add your OpenSubtitles username and password in Options.")
        val body = buildJsonObject { put("username", JsonPrimitive(username)); put("password", JsonPrimitive(password)) }
        val request = base(Request.Builder().url("$BASE/login")).post(body.toString().toRequestBody(JSON_TYPE)).build()
        val response = http.newCall(request).execute()
        val text = response.use {
            if (it.code == 401) throw IOException("OpenSubtitles rejected the username or password.")
            it.body.string().also { b -> check(it.code, b) }
        }
        val decoded = StoreJson.decodeFromString(LoginResponse.serializer(), text)
        val t = decoded.token ?: throw IOException(decoded.message ?: "Couldn't sign in to OpenSubtitles.")
        token = t
        tokenIssued = System.currentTimeMillis()
        return t
    }

    private fun base(builder: Request.Builder) = builder
        .header("Api-Key", apiKey)
        .header("User-Agent", USER_AGENT)
        .header("Accept", "application/json")

    private fun execute(request: Request): String = http.newCall(request).execute().use {
        val body = it.body.string()
        check(it.code, body)
        body
    }

    private fun check(code: Int, body: String) {
        if (code in 200..299) return
        val message = runCatching { StoreJson.decodeFromString(ErrorResponse.serializer(), body).message }.getOrNull()
        throw IOException(message ?: "OpenSubtitles returned HTTP $code.")
    }

    companion object {
        private const val BASE = "https://api.opensubtitles.com/api/v1"
        private const val USER_AGENT = "ftube v1.0"
        @Volatile private var token: String? = null
        @Volatile private var tokenIssued = 0L

        fun from(http: OkHttpClient, context: Context, settings: AppSettings): OpenSubtitlesApi? =
            if (settings.openSubtitlesApiKey.isEmpty()) null
            else OpenSubtitlesApi(http, context, settings.openSubtitlesApiKey, settings.openSubtitlesUsername, settings.openSubtitlesPassword)
    }
}

/** The OpenSubtitles hash: file size plus the 64-bit sums of the first and last 64 KB. */
object MovieHash {
    private const val CHUNK = 65536

    suspend fun compute(http: OkHttpClient, url: String, fileSize: Long): String? {
        if (fileSize < CHUNK) return null
        return coroutineScope {
            val head = async { readRange(http, url, 0, CHUNK - 1L) }
            val tail = async { readRange(http, url, fileSize - CHUNK, fileSize - 1) }
            val h = head.await() ?: return@coroutineScope null
            val t = tail.await() ?: return@coroutineScope null
            if (h.size < CHUNK || t.size < CHUNK) return@coroutineScope null
            var value = fileSize
            for (block in listOf(h, t)) {
                val buf = java.nio.ByteBuffer.wrap(block, 0, CHUNK).order(java.nio.ByteOrder.LITTLE_ENDIAN)
                repeat(CHUNK / 8) { value += buf.long }
            }
            String.format(Locale.US, "%016x", value)
        }
    }

    private suspend fun readRange(http: OkHttpClient, url: String, from: Long, to: Long): ByteArray? = withContext(Dispatchers.IO) {
        runCatching {
            http.newCall(Request.Builder().url(url).header("Range", "bytes=$from-$to").build()).execute().use { it.body.bytes() }
        }.getOrNull()
    }
}

// endregion

// region TMDb

/** TMDb, used only to find artwork for torrent items — they arrive with a release name and nothing else. */
class TmdbApi(private val http: OkHttpClient, private val apiKey: String) {
    @Serializable private data class SearchResponse(val results: List<Result> = emptyList())
    @Serializable private data class Result(val backdrop_path: String? = null, val poster_path: String? = null)

    suspend fun artwork(releaseName: String): String? {
        val (title, year) = ReleaseName.titleAndYear(releaseName)
        val key = "${title.lowercase()}|${year ?: ""}"
        cache[key]?.let { return it.ifEmpty { null } }
        val found = lookup(title, year, "movie") ?: lookup(title, year, "tv")
        cache[key] = found ?: ""
        return found
    }

    private suspend fun lookup(title: String, year: Int?, kind: String): String? = withContext(Dispatchers.IO) {
        runCatching {
            val url = "https://api.themoviedb.org/3/search/$kind".toHttpUrl().newBuilder()
                .addQueryParameter("api_key", apiKey)
                .addQueryParameter("query", title)
                .addQueryParameter("include_adult", "false")
                .apply { year?.let { addQueryParameter(if (kind == "movie") "year" else "first_air_date_year", it.toString()) } }
                .build()
            http.newCall(Request.Builder().url(url).build()).execute().use { r ->
                val best = StoreJson.decodeFromString(SearchResponse.serializer(), r.body.string()).results.firstOrNull()
                best?.backdrop_path?.let { "https://image.tmdb.org/t/p/w780$it" } ?: best?.poster_path?.let { "https://image.tmdb.org/t/p/w500$it" }
            }
        }.getOrNull()
    }

    companion object {
        private val cache = java.util.concurrent.ConcurrentHashMap<String, String>()
        fun from(http: OkHttpClient, settings: AppSettings) = settings.tmdbApiKey.takeIf { it.isNotEmpty() }?.let { TmdbApi(http, it) }
    }
}

// endregion
