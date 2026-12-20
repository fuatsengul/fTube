package com.futube.app.torrent

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient
import okhttp3.Request
import java.util.Locale
import java.util.UUID
import java.util.concurrent.TimeUnit

/** A torrent being prepared behind the banner: peers found, then the opening buffered. */
data class QueuedTorrent(
    val id: String = UUID.randomUUID().toString(),
    val magnet: String,
    val title: String,
    val hash: String? = null,
    val file: TorrentFile? = null,
    val state: State,
    val stats: TorrServerApi.Stats? = null,
    val bufferedBytes: Long = 0,
    val totalBytes: Long = 0,
    val isComplete: Boolean = false,
    val incognito: Boolean = false,
    val bytesPerSecondOfVideo: Double? = null,
    /** Sent from the web UI's "Play on…": starts by itself once it's ready. */
    val autoPlay: Boolean = false,
    val fileIndex: Int? = null,
    val startAt: Double? = null,
) {
    sealed interface State {
        data object Resolving : State
        data object Buffering : State
        data object Ready : State
        data class Failed(val reason: String) : State
    }

    val isReady get() = state == State.Ready
    val progress: Double get() = if (totalBytes > 0) minOf(bufferedBytes.toDouble() / totalBytes, 1.0) else 0.0
    val bufferedSeconds: Double? get() = bytesPerSecondOfVideo?.takeIf { it > 0 }?.let { bufferedBytes / it }

    val statusText: String
        get() = when (val s = state) {
            State.Resolving -> "Looking for seeds…"
            State.Buffering -> {
                val secs = bufferedSeconds
                when {
                    secs != null && stats != null -> "Buffering ${runwayText(secs)} · ${stats.downloadText}"
                    stats != null -> "Buffering ${stats.cachedText} · ${stats.downloadText}"
                    else -> String.format(Locale.US, "Buffering %.0f MB…", bufferedBytes / 1e6)
                }
            }
            State.Ready -> when {
                isComplete -> "Ready · fully downloaded"
                stats != null && stats.downloadBytesPerSecond > 0 -> "Ready · ${(progress * 100).toInt()}% · ${stats.downloadText}"
                else -> "Ready · ${(progress * 100).toInt()}% downloaded"
            }
            is State.Failed -> s.reason
        }

    companion object {
        fun runwayText(seconds: Double) =
            if (seconds < 90) String.format(Locale.US, "%.0f sec", seconds) else String.format(Locale.US, "%.1f min", seconds / 60)
    }
}

/**
 * Prepares torrents in the background so they're watchable by the time you choose them (tvOS
 * `TorrentQueue`). It keeps reading to the end of the file: TorrServer only fetches while
 * something reads, and the point of the queue is that the film is banked by the time you sit down.
 */
class TorrentQueue(private val scope: CoroutineScope, http: OkHttpClient) {
    private val http = http.newBuilder().readTimeout(120, TimeUnit.SECONDS).build()
    var items by mutableStateOf<List<QueuedTorrent>>(emptyList()); private set

    private val targetRunwaySeconds = 45.0
    private val fallbackBufferBytes = 16L * 1024 * 1024
    private val jobs = mutableMapOf<String, Job>()
    private val pollers = mutableMapOf<String, Job>()

    fun enqueue(magnet: String, api: TorrServerApi, title: String = "Torrent", incognito: Boolean = false, autoPlay: Boolean = false, fileIndex: Int? = null, startAt: Double? = null) {
        // Pushing the same magnet twice just surfaces the existing entry — though asking for
        // privacy the second time still counts.
        items.firstOrNull { it.magnet == magnet }?.let { existing ->
            if (fileIndex == null || fileIndex == (existing.file?.id ?: existing.fileIndex)) {
                if (incognito || autoPlay) update(existing.id) { it.copy(incognito = it.incognito || incognito, autoPlay = it.autoPlay || autoPlay, startAt = startAt ?: it.startAt) }
                return
            }
            // Another episode in the same pack. Keep the server cache but stop the old reader.
            handOff(existing.id)
        }
        val item = QueuedTorrent(magnet = magnet, title = title, state = QueuedTorrent.State.Resolving, incognito = incognito, autoPlay = autoPlay, fileIndex = fileIndex, startAt = startAt)
        items = items + item
        jobs[item.id] = scope.launch { prepare(item.id, api) }
    }

    fun remove(id: String, api: TorrServerApi?) {
        jobs.remove(id)?.cancel()
        pollers.remove(id)?.cancel()
        val hash = items.firstOrNull { it.id == id }?.hash
        if (hash != null && api != null) scope.launch { api.remove(hash) }
        items = items.filter { it.id != id }
    }

    /** The player takes over the stream; stop reading and forget the entry. */
    fun handOff(id: String) {
        jobs.remove(id)?.cancel()
        pollers.remove(id)?.cancel()
        items = items.filter { it.id != id }
    }

    private suspend fun prepare(id: String, api: TorrServerApi) {
        try {
            val item = items.firstOrNull { it.id == id } ?: return
            val torrent = api.openTorrent(item.magnet)
            val file = torrent.videoFor(item.fileIndex) ?: run {
                update(id) { it.copy(state = QueuedTorrent.State.Failed("No video file in that torrent.")) }
                return
            }
            update(id) { it.copy(hash = torrent.hash, file = file, title = ReleaseName.display(torrent.name), state = QueuedTorrent.State.Buffering) }
            startPolling(id, api, torrent.hash)
            api.durationSeconds(torrent.hash, file.id)?.let { d -> update(id) { it.copy(bytesPerSecondOfVideo = file.lengthBytes / d) } }
            buffer(id, api, torrent.hash, file)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            update(id) { it.copy(state = QueuedTorrent.State.Failed(e.message ?: "Failed")) }
        }
    }

    private suspend fun buffer(id: String, api: TorrServerApi, hash: String, file: TorrentFile) {
        val url = api.streamUrl(hash, file)
        val rate = items.firstOrNull { it.id == id }?.bytesPerSecondOfVideo
        val playableAt = rate?.let { (it * targetRunwaySeconds).toLong() } ?: fallbackBufferBytes
        update(id) { it.copy(totalBytes = file.lengthBytes) }
        var fetched = 0L
        var markedReady = false
        val chunk = 8L * 1024 * 1024
        while (fetched < file.lengthBytes && currentCoroutineContext().isActive) {
            val got = withContext(Dispatchers.IO) {
                runCatching {
                    http.newCall(Request.Builder().url(url).header("Range", "bytes=$fetched-${fetched + chunk - 1}").build())
                        .execute().use { r ->
                            // Stream and count rather than holding 8 MB in memory.
                            val source = r.body.source()
                            var n = 0L
                            val buffer = okio.Buffer()
                            while (true) {
                                val read = source.read(buffer, 64 * 1024)
                                if (read < 0) break
                                n += read
                                buffer.clear()
                            }
                            n
                        }
                }.getOrDefault(0L)
            }
            if (got <= 0) {
                // A stalled swarm. Leave it playable and let the player deal with it.
                if (!markedReady) { update(id) { it.copy(state = QueuedTorrent.State.Ready) }; markedReady = true }
                delay(5000)
                continue
            }
            fetched += got
            update(id) { it.copy(bufferedBytes = fetched) }
            if (!markedReady && fetched >= playableAt) {
                update(id) { it.copy(state = QueuedTorrent.State.Ready) }
                markedReady = true
            }
        }
        update(id) { it.copy(state = QueuedTorrent.State.Ready, isComplete = it.bufferedBytes >= file.lengthBytes) }
    }

    private fun startPolling(id: String, api: TorrServerApi, hash: String) {
        pollers.remove(id)?.cancel()
        pollers[id] = scope.launch {
            while (isActive) {
                runCatching { api.stats(hash) }.getOrNull()?.let { s -> update(id) { it.copy(stats = s) } }
                delay(2000)
            }
        }
    }

    private fun update(id: String, change: (QueuedTorrent) -> QueuedTorrent) {
        items = items.map { if (it.id == id) change(it) else it }
    }
}
