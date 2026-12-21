package com.futube.app.data

import android.content.Context
import android.util.Log
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.edit
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.Channel as SignalChannel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.File
import java.io.IOException
import java.util.UUID
import java.util.concurrent.TimeUnit

/**
 * One synced value, as the ftube-sync server stores it (see `sync-server/README.md`). The server
 * keeps the newest version of each (ns, key) and feeds out changes in the order it took them.
 */
@Serializable
data class SyncRecord(
    val ns: String,
    val key: String,
    val value: JsonElement? = null,
    val deleted: Boolean = false,
    val updatedAt: Long,
    val device: String? = null,
    val seq: Long = 0,
) {
    val id get() = "$ns/$key"
}

/** Where stores report their own changes. Remote changes are applied without coming back here. */
interface SyncSink {
    fun now(): Long = System.currentTimeMillis()
    /**
     * [at] is when the change happened, for last-writer-wins; null means now. [soon] asks for a
     * quick push (a saved video or a resume point); frequent screen-time ticks leave it
     * off and ride the regular sync.
     */
    fun <T> put(ns: String, key: String, serializer: KSerializer<T>, value: T, at: Long? = null, soon: Boolean = true)
    fun delete(ns: String, key: String, at: Long? = null, soon: Boolean = true)
}

/** Everything that takes part in sync: applies what other TVs changed, and offers its own data
 *  when this TV first joins a server. */
interface SyncParticipant {
    /** Records from the server, already merged there, in the order the server took them. */
    fun applyRemote(records: List<SyncRecord>)

    /** Local data to upload on joining, given what the server already has. */
    fun seed(server: List<SyncRecord>): List<SyncRecord>
}

/** The record vocabulary, shared with the tvOS importer and any other client. */
object SyncSchema {
    const val PROFILE = "profile"            // key: profile id
    const val APPROVED = "approved"          // key: channel id (family-wide, for kids)
    const val FAMILY = "family"              // key: setting name
    const val HISTORY = "history"            // key: profile/video id
    const val RESUME = "resume"              // key: profile/video id
    const val SAVED = "saved"                // key: profile/video id
    const val LIKED = "liked"                // key: profile/video id
    const val FOLLOWED = "followed"          // key: profile/channel id
    const val BLOCKED_CHANNEL = "blockedChannel"
    const val BLOCKED_VIDEO = "blockedVideo"
    const val SEARCHES = "searches"          // key: profile id, whole list
    const val TORRENT_SEARCHES = "torrentSearches"
    const val SCREEN_LIMIT = "screenLimit"   // key: profile id
    const val SCREEN_USED = "screenUsed"     // key: profile/day/device — each TV's own minutes
    const val SCREEN_RESET = "screenReset"   // key: profile/day — minutes forgiven that day
    const val SETTING = "setting"            // key: setting name — servers, keys, family choices
    const val MOVIE = "movie"                // key: TMDb id — the household's watch list (web page)
    const val SHOW = "show"
    const val MEDIA_WATCHED = "mediaWatched" // key: profile/movie:<id> or profile/tv:<id>:s<n>e<m>

    const val CHILD_SEARCH = "childSearchEnabled"

    fun item(profile: String, item: String) = "$profile/$item"

    /** Splits a "profile/rest" key. Profile ids never contain a slash; the rest may. */
    fun split(key: String): Pair<String, String>? {
        val i = key.indexOf('/')
        return if (i <= 0 || i == key.length - 1) null else key.substring(0, i) to key.substring(i + 1)
    }

    /** Related videos are what feed Home's suggestions; a handful is plenty to carry over. */
    const val RELATED_CARRIED = 8

    @Serializable data class ProfileValue(
        val id: String, val name: String, val kind: Profile.Kind, val colorIndex: Int, val symbol: String,
        val pin: String? = null,
    )
    @Serializable data class HistoryValue(val video: Video, val watchedAt: Long)
    @Serializable data class ResumeValue(val seconds: Double)
    @Serializable data class SavedValue(val video: Video)
    @Serializable data class ChannelValue(val channel: Channel)
    @Serializable data class FlagValue(val on: Boolean)
    @Serializable data class TermsValue(val terms: List<String>)
    @Serializable data class MinutesValue(val minutes: Int)
    @Serializable data class SecondsValue(val seconds: Double)
    @Serializable data class BoolValue(val value: Boolean)

    fun <T> decode(record: SyncRecord, serializer: KSerializer<T>): T? =
        record.value?.let { runCatching { StoreJson.decodeFromJsonElement(serializer, it) }.getOrNull() }
}

/** Something the web UI asks this TV to do (see sync-server/README.md). */
@Serializable
data class RemoteCommand(
    val id: String,
    val kind: String,
    val videoId: String? = null,
    val magnet: String? = null,
    val fileIndex: Int? = null,
    val title: String? = null,
    val profile: String? = null,
    val startSeconds: Double? = null,
    /** For "control": play, pause, toggle, seek (to [seconds]), skip (by [seconds]) or stop; and
     *  the player's menus: audio, subtitle or quality ([track], an id from this TV's own report),
     *  delay ([seconds]), or subtitle with an OpenSubtitles file ([fileId]) or one added on the
     *  web page ([upload]), both fetched from the sync server. */
    val action: String? = null,
    val seconds: Double? = null,
    val track: String? = null,
    val fileId: Int? = null,
    val upload: String? = null,
    val language: String? = null,
    val label: String? = null,
    /** For "volume": the TV's volume (0–100) and/or muting. */
    val volume: Double? = null,
    val muted: Boolean? = null,
)

/** Shown on the Sync options page. */
data class SyncStatus(
    val lastSuccess: Long? = null,
    val error: String? = null,
    val syncing: Boolean = false,
    val pending: Int = 0,
    val serverRecords: Long? = null,
)

/**
 * Keeps this TV's profiles, libraries and screen time in step with the others through an
 * ftube-sync server. Local changes queue in an outbox (kept on disk, so they survive a restart
 * or the server being down) and go up with the next sync; each sync then pulls what changed
 * since the last one. While the app is in front it syncs every [INTERVAL_MS], and shortly
 * after a local change or a server notification. The command channel also stays open while the
 * background listener runs, so the web page can reach this TV when another app is on screen.
 */
class SyncEngine(
    context: Context,
    http: OkHttpClient,
    private val settings: AppSettings,
    private val scope: CoroutineScope,
) : SyncSink {
    private val prefs = context.getSharedPreferences("ftube.sync", Context.MODE_PRIVATE)
    private val outboxFile = File(context.filesDir, "sync-outbox.json")
    private val http = http.newBuilder().readTimeout(60, TimeUnit.SECONDS).build()

    /** Set by the container: profiles first, so their records land before their libraries'. */
    var participants: List<SyncParticipant> = emptyList()

    /** This install's identity, which also names its share of each kid's screen time. */
    val deviceId: String = prefs.getString(DEVICE_KEY, null) ?: UUID.randomUUID().toString().also {
        prefs.edit { putString(DEVICE_KEY, it) }
    }

    var status by mutableStateOf(SyncStatus()); private set

    /** Handles what the web UI sends ("Play on Living Room"), on the main thread. */
    var onCommand: (RemoteCommand) -> Unit = {}
    private var commandLoop: Job? = null
    private var visible = false
    private var daemon = false

    private val outbox = LinkedHashMap<String, SyncRecord>()
    private val mutex = Mutex()
    private val saveMutex = Mutex()
    private val wake = SignalChannel<Unit>(SignalChannel.CONFLATED)
    private var loop: Job? = null
    private var saveJob: Job? = null
    /** Server clock minus ours, so timestamps from TVs with drifting clocks still compare. */
    private var clockOffset = prefs.getLong(OFFSET_KEY, 0)

    init {
        runCatching {
            if (outboxFile.exists()) {
                StoreJson.decodeFromString(ListSerializer(SyncRecord.serializer()), outboxFile.readText())
                    .forEach { outbox[it.id] = it }
            }
        }
        status = status.copy(pending = outbox.size)
    }

    private val serverUrl: String? get() = ServerUrl.parse(settings.syncUrl)
    val isEnabled: Boolean get() = serverUrl != null

    override fun now() = System.currentTimeMillis() + clockOffset

    // region Outbox

    override fun <T> put(ns: String, key: String, serializer: KSerializer<T>, value: T, at: Long?, soon: Boolean) {
        if (!isEnabled) return
        enqueue(SyncRecord(ns, key, StoreJson.encodeToJsonElement(serializer, value), updatedAt = at ?: now()), soon)
    }

    override fun delete(ns: String, key: String, at: Long?, soon: Boolean) {
        if (!isEnabled) return
        enqueue(SyncRecord(ns, key, deleted = true, updatedAt = at ?: now()), soon)
    }

    private fun enqueue(record: SyncRecord, soon: Boolean) {
        synchronized(outbox) {
            outbox.remove(record.id)
            outbox[record.id] = record
        }
        status = status.copy(pending = outbox.size)
        saveOutboxSoon()
        if (soon) requestSync()
    }

    private fun saveOutboxSoon() {
        if (saveJob?.isActive == true) return
        saveJob = scope.launch {
            delay(1000)
            saveJob = null
            saveOutbox()
        }
    }

    private suspend fun saveOutbox() = saveMutex.withLock {
        val snapshot = synchronized(outbox) { outbox.values.toList() }
        withContext(Dispatchers.IO) {
            runCatching {
                val tmp = File(outboxFile.path + ".tmp")
                tmp.writeText(StoreJson.encodeToString(ListSerializer(SyncRecord.serializer()), snapshot))
                tmp.renameTo(outboxFile)
            }
        }
    }

    // endregion

    // region Scheduling

    /** The app came to the front: sync now and then every [INTERVAL_MS]. */
    fun start() {
        visible = true
        updateListening()
        if (loop?.isActive == true) return
        loop = scope.launch {
            while (true) {
                syncNow()
                // Sleep until the interval passes or a change asks to go sooner.
                withTimeoutOrNull(INTERVAL_MS) {
                    wake.receive()
                    delay(DEBOUNCE_MS)
                }
            }
        }
    }

    /** The app went to the background: push what's queued and stop polling. */
    fun stop() {
        visible = false
        updateListening()
        loop?.cancel()
        loop = null
        scope.launch { syncNow() }
    }

    fun requestSync() {
        wake.trySend(Unit)
    }

    /** The background listener started or stopped. */
    fun setDaemon(on: Boolean) {
        daemon = on
        updateListening()
    }

    private fun updateListening() {
        if (visible || daemon) startListening()
        else {
            commandLoop?.cancel()
            commandLoop = null
        }
    }

    /** Forget the server we were joined to (the address changed): the next sync joins afresh. */
    fun serverChanged() {
        prefs.edit { remove(CURSOR_KEY); remove(JOINED_KEY) }
        status = SyncStatus(pending = outbox.size)
        nameChanged()
        requestSync()
    }

    // endregion

    /**
     * While the app is in front or the listener runs, keep a long poll open so the web UI can send
     * this TV things to play; the server lists the TV as online for as long as it's listening.
     */
    private fun startListening() {
        if (commandLoop?.isActive == true) return
        commandLoop = scope.launch {
            // Track hints separately from the durable cursor. If sync fails, the command
            // connection must still wait for the next change instead of spinning.
            var hint = prefs.getLong(CURSOR_KEY, 0)
            while (true) {
                val url = serverUrl
                if (url == null) {
                    delay(10_000)
                    continue
                }
                try {
                    val response = pollCommands(url, hint)
                    if (url != serverUrl) continue
                    val next = response.syncSeq
                    val changed = next != null && next != hint && next != prefs.getLong(CURSOR_KEY, 0)
                    if (next != null) hint = next
                    // A cast can arrive in the same poll as its resume point or even a
                    // new profile. Finish the pull before the player reads the library.
                    if (response.commands.any { it.kind == "youtube" || it.kind == "magnet" }) {
                        syncNow()
                        if (url != serverUrl) continue
                    } else if (changed) requestSync()
                    response.commands.forEach { cmd ->
                        Log.i(TAG, "command ${cmd.kind}")
                        runCatching { onCommand(cmd) }.onFailure { Log.w(TAG, "command failed", it) }
                    }
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    delay(5_000)
                }
            }
        }
    }

    // region Now playing

    private var pendingReport: JsonElement? = null
    private var reporting: Job? = null

    /**
     * Tells the server what the player shows (null: nothing), for the web page's remote. Reports
     * go one at a time; one made meanwhile replaces any still waiting.
     */
    /** Fetches a file the server keeps, such as a subtitle added on the web page. */
    suspend fun fetch(path: String): ByteArray? {
        val url = serverUrl ?: return null
        return runCatching {
            withContext(Dispatchers.IO) {
                val request = okhttp3.Request.Builder().url("$url/$path")
                    .apply { settings.syncToken.takeIf { it.isNotBlank() }?.let { header("Authorization", "Bearer ${it.trim()}") } }
                    .build()
                http.newCall(request).execute().use { if (it.isSuccessful) it.body.bytes() else null }
            }
        }.onFailure { if (it is CancellationException) throw it }.getOrNull()
    }

    fun reportNowPlaying(playing: JsonObject?) {
        if (serverUrl == null) return
        pendingReport = playing ?: JsonNull
        if (reporting?.isActive == true) return
        reporting = scope.launch {
            while (true) {
                val next = pendingReport ?: break
                pendingReport = null
                val url = serverUrl ?: break
                val body = JsonObject(mapOf("device" to JsonPrimitive(deviceId), "playing" to next)).toString()
                runCatching {
                    withContext(Dispatchers.IO) {
                        val request = okhttp3.Request.Builder().url("$url/v1/nowplaying")
                            .post(body.toRequestBody(JSON))
                            .apply { settings.syncToken.takeIf { it.isNotBlank() }?.let { header("Authorization", "Bearer ${it.trim()}") } }
                            .build()
                        http.newCall(request).execute().close()
                    }
                }.onFailure { if (it is CancellationException) throw it }
            }
        }
    }

    // endregion

    @Serializable private data class CommandsResponse(val commands: List<RemoteCommand> = emptyList(), val syncSeq: Long? = null)

    private suspend fun pollCommands(url: String, hint: Long): CommandsResponse = withContext(Dispatchers.IO) {
        val target = "$url/v1/commands".toHttpUrl().newBuilder()
            .addQueryParameter("device", deviceId)
            .addQueryParameter("syncSeq", hint.toString())
            .addQueryParameter("name", settings.tvName.trim().ifEmpty { android.os.Build.MODEL })
            .addQueryParameter("model", "${android.os.Build.MANUFACTURER} ${android.os.Build.MODEL}")
            .build()
        val request = okhttp3.Request.Builder().url(target)
            .apply { settings.syncToken.takeIf { it.isNotBlank() }?.let { header("Authorization", "Bearer ${it.trim()}") } }
            .build()
        http.newCall(request).execute().use { r ->
            if (!r.isSuccessful) throw IOException("HTTP ${r.code}")
            StoreJson.decodeFromString(CommandsResponse.serializer(), r.body.string())
        }
    }

    /** The TV's name changed: reconnect so the web UI shows the new one. */
    fun nameChanged() {
        commandLoop?.cancel()
        commandLoop = null
        updateListening()
    }

    /** One round: join if this TV hasn't yet, otherwise push the outbox and pull changes. */
    suspend fun syncNow(): Boolean = mutex.withLock {
        val url = serverUrl ?: return@withLock false
        status = status.copy(syncing = true)
        try {
            if (prefs.getString(JOINED_KEY, null) != url) join(url)
            exchange(url)
            status = status.copy(syncing = false, lastSuccess = System.currentTimeMillis(), error = null, pending = outbox.size)
            true
        } catch (e: CancellationException) {
            status = status.copy(syncing = false)
            throw e
        } catch (e: Exception) {
            Log.w(TAG, "sync failed", e)
            status = status.copy(syncing = false, error = e.message ?: e.javaClass.simpleName, pending = outbox.size)
            false
        }
    }

    /**
     * First contact with a server: take everything it has, let each store decide what of its own
     * to add (a fresh TV's unused default profiles shouldn't join the family's), then apply.
     */
    private suspend fun join(url: String) {
        val server = mutableListOf<SyncRecord>()
        var since = 0L
        do {
            val response = post(url, since, emptyList())
            server += response.changes
            since = response.seq
        } while (response.more)

        val onServer = server.mapTo(HashSet()) { it.id }
        // What the server already has (or has deleted) wins; the rest of this TV's data goes up.
        val seed = participants.flatMap { it.seed(server) }.filter { it.id !in onServer }
        apply(server)
        synchronized(outbox) {
            // Anything changed locally since configuring sync is already in the outbox and newer.
            for (record in seed) if (record.id !in outbox) outbox[record.id] = record
        }
        saveOutbox()
        prefs.edit { putLong(CURSOR_KEY, since); putString(JOINED_KEY, url) }
        Log.i(TAG, "joined $url: ${server.size} records from the server, ${seed.size} from this TV")
    }

    private suspend fun exchange(url: String) {
        val batch = synchronized(outbox) { outbox.values.toList() }
        var since = prefs.getLong(CURSOR_KEY, 0)
        var first = true
        do {
            val response = post(url, since, if (first) batch else emptyList())
            if (first) {
                // Drop what went up, unless it changed again while we were away.
                synchronized(outbox) { for (r in batch) if (outbox[r.id] == r) outbox.remove(r.id) }
                if (batch.isNotEmpty()) saveOutbox()
                apply(response.conflicts)
                first = false
            }
            // This TV's own changes come back in the feed too; they're already applied here.
            apply(response.changes.filter { it.device != deviceId })
            since = response.seq
            prefs.edit { putLong(CURSOR_KEY, since) }
            status = status.copy(serverRecords = response.seq)
        } while (response.more)
    }

    /** Hands remote records to the stores, except ones this TV has newer, unsent versions of. */
    private fun apply(records: List<SyncRecord>) {
        if (records.isEmpty()) return
        val pending = synchronized(outbox) { outbox.keys.toSet() }
        val fresh = records.filter { it.id !in pending }
        if (fresh.isEmpty()) return
        for (participant in participants) {
            runCatching { participant.applyRemote(fresh) }.onFailure { Log.w(TAG, "apply failed", it) }
        }
    }

    @Serializable private data class SyncRequest(val device: String, val since: Long, val changes: List<SyncRecord>)
    @Serializable private data class SyncResponse(
        val seq: Long, val now: Long, val accepted: Int = 0, val changes: List<SyncRecord> = emptyList(), val more: Boolean = false,
        val conflicts: List<SyncRecord> = emptyList(),
    )

    private suspend fun post(url: String, since: Long, changes: List<SyncRecord>): SyncResponse = withContext(Dispatchers.IO) {
        val body = StoreJson.encodeToString(SyncRequest.serializer(), SyncRequest(deviceId, since, changes))
        val request = okhttp3.Request.Builder()
            .url("$url/v1/sync")
            .post(body.toRequestBody(JSON))
            .apply { settings.syncToken.takeIf { it.isNotBlank() }?.let { header("Authorization", "Bearer ${it.trim()}") } }
            .build()
        val sent = System.currentTimeMillis()
        http.newCall(request).execute().use { r ->
            if (r.code == 401) throw IOException("The sync server rejected the token.")
            if (!r.isSuccessful) throw IOException("Sync server: HTTP ${r.code} ${r.body.string().take(120)}")
            val response = StoreJson.decodeFromString(SyncResponse.serializer(), r.body.string())
            val received = System.currentTimeMillis()
            clockOffset = response.now - (sent + received) / 2
            prefs.edit { putLong(OFFSET_KEY, clockOffset) }
            response
        }
    }

    /** Read the original poster metadata once when upgrading a TV with a title-only cache. */
    suspend fun restoreArtwork(list: WatchList) = mutex.withLock {
        val url = serverUrl ?: return@withLock
        if (!list.needsArtwork || prefs.getString(JOINED_KEY, null) != url) return@withLock
        val titles = mutableListOf<SyncRecord>()
        var since = 0L
        do {
            val page = post(url, since, emptyList())
            if (serverUrl != url) return@withLock
            titles += page.changes.filter { it.ns == SyncSchema.MOVIE || it.ns == SyncSchema.SHOW }
            since = page.seq
        } while (page.more)
        list.restoreArtwork(titles)
    }

    /** Relative household API paths, using this TV's existing sign-in. */
    internal suspend fun household(path: String, payload: JsonObject? = null): String {
        val url = serverUrl ?: throw IOException("Connect this TV in Options → Sync Across TVs.")
        val token = settings.syncToken.trim()
        return withContext(Dispatchers.IO) {
            val request = okhttp3.Request.Builder().url("$url/api/$path").apply {
                if (token.isNotEmpty()) header("Authorization", "Bearer $token")
                if (payload != null) post(payload.toString().toRequestBody(JSON))
            }.build()
            http.newCall(request).execute().use { r ->
                if (!r.isSuccessful) throw IOException(when (r.code) {
                    401, 403 -> "Check the token in Options → Sync Across TVs."
                    409 -> if (path.startsWith("tmdb/")) "Add a TMDb key in Options to browse titles." else "That TV is offline. Open fTube there first."
                    else -> "Server returned HTTP ${r.code}. Try again."
                })
                r.body.string()
            }
        }
    }

    /** Checks the address and token without changing anything. */
    suspend fun test(rawUrl: String, token: String): Result<Long> = withContext(Dispatchers.IO) {
        runCatching {
            val url = ServerUrl.parse(rawUrl) ?: throw IOException("Invalid address")
            val body = StoreJson.encodeToString(SyncRequest.serializer(), SyncRequest(deviceId, Long.MAX_VALUE, emptyList()))
            val request = okhttp3.Request.Builder().url("$url/v1/sync").post(body.toRequestBody(JSON))
                .apply { token.takeIf { it.isNotBlank() }?.let { header("Authorization", "Bearer ${it.trim()}") } }
                .build()
            http.newCall(request).execute().use { r ->
                if (r.code == 401) throw IOException("Wrong token")
                if (!r.isSuccessful) throw IOException("HTTP ${r.code}")
                StoreJson.decodeFromString(SyncResponse.serializer(), r.body.string()).seq
            }
        }
    }

    private companion object {
        const val TAG = "fTubeSync"
        const val DEVICE_KEY = "deviceId"
        const val CURSOR_KEY = "cursor"
        const val JOINED_KEY = "joinedServer"
        const val OFFSET_KEY = "clockOffset"
        const val INTERVAL_MS = 20_000L
        const val DEBOUNCE_MS = 350L
        val JSON = "application/json".toMediaType()
    }
}
