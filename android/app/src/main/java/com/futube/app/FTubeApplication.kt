package com.futube.app

import android.app.Application
import android.content.Intent
import android.util.Log
import coil3.ImageLoader
import coil3.PlatformContext
import coil3.SingletonImageLoader
import coil3.disk.DiskCache
import coil3.disk.directory
import coil3.memory.MemoryCache
import coil3.network.okhttp.OkHttpNetworkFetcherFactory
import com.futube.app.data.AppSettings
import com.futube.app.data.InvidiousApi
import com.futube.app.data.Library
import com.futube.app.data.ProfileStore
import com.futube.app.data.ScreenTime
import com.futube.app.data.RemoteCommand
import com.futube.app.data.SyncEngine
import com.futube.app.remote.RemotePlayRequest
import com.futube.app.remote.RemoteServer
import com.futube.app.torrent.TorrentQueue
import com.futube.app.ui.PlaybackCoordinator
import com.futube.app.player.DeviceCaps
import com.futube.app.player.DeviceCapsProbe
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import java.util.concurrent.TimeUnit

/** App-wide singletons. Small enough that a DI framework would be more code than it saves. */
class AppContainer(app: Application) {
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    val http: OkHttpClient = OkHttpClient.Builder()
        .connectTimeout(15, TimeUnit.SECONDS)
        .readTimeout(20, TimeUnit.SECONDS)
        .build()

    val settings = AppSettings(app)
    val profiles = ProfileStore(app)
    val library = Library(app)
    val screenTime = ScreenTime(app)
    val watchList = com.futube.app.data.WatchList(app)
    val torrentQueue = TorrentQueue(scope, http)
    val remote = RemoteServer(app, scope).also { it.onRequest = { bringToFront() } }
    val coordinator = PlaybackCoordinator(scope)
    val context: Application = app

    /** Shares profiles, libraries and kids' screen time with the other TVs (Options → Sync). */
    val sync = SyncEngine(app, http, settings, scope).also { sync ->
        profiles.sync = sync
        profiles.library = library
        profiles.inUse = { id -> library.hasData(id) || screenTime.limit(id) > 0 }
        profiles.adopt = { from, to -> library.moveData(from, to); screenTime.moveData(from, to) }
        watchList.sync = sync
        library.sync = sync
        library.profileIds = { profiles.profiles.map { it.id } }
        screenTime.sync = sync
        screenTime.deviceId = sync.deviceId
        settings.sync = sync
        sync.onCommand = ::handleCommand
        // Profiles first, so a new profile exists before its history arrives.
        sync.participants = listOf(settings, profiles, library, screenTime, watchList)
    }

    val catalog = com.futube.app.data.Catalog(sync)
    val ratings = com.futube.app.data.RatingService(http)

    /** The web page's remote: what's playing goes up, its buttons come back as commands. */
    val tvRemote = com.futube.app.player.TvRemote(sync) { profiles.current?.id }

    /** "Play on this TV" from the web UI: switch to the asking profile, then play as if sent from a phone. */
    private fun handleCommand(cmd: RemoteCommand) {
        if (cmd.kind == "control") { tvRemote.handle(cmd); return }
        val kind = when (cmd.kind) {
            "youtube" -> cmd.videoId?.let { RemotePlayRequest.Kind.YouTube(it, cmd.startSeconds?.toInt()) }
            "magnet" -> cmd.magnet?.let { RemotePlayRequest.Kind.Magnet(it, cmd.title, autoPlay = true, fileIndex = cmd.fileIndex, startAt = cmd.startSeconds) }
            else -> null
        } ?: return
        profiles.profiles.firstOrNull { it.id == cmd.profile }?.let { if (profiles.current?.id != it.id) profiles.select(it) }
        remote.request = RemotePlayRequest(kind)
        bringToFront()
    }

    /** Whether the app is on screen. Set by MainActivity. */
    var onScreen = false

    /** Something to listen for in the background: the web page's commands or phone links. */
    val wantsListener: Boolean get() = sync.isEnabled || settings.remoteEnabled

    /**
     * Keeps the command channel and the link receiver up while fTube is off screen
     * ([com.futube.app.remote.ListenerService]). Applies the same kids gate as the app shell.
     */
    fun setListening(on: Boolean) {
        if (on) {
            val child = profiles.current?.isChild == true
            remote.isAccepting = !child
            remote.acceptsMagnets = !child && settings.torrentStreamingConfigured
            remote.setEnabled(settings.remoteEnabled && !child)
        }
        remote.setDaemon(on)
        sync.setDaemon(on)
    }

    /** A play request arrived while another app is on screen. Needs Display over other apps. */
    private fun bringToFront() {
        if (onScreen) return
        runCatching {
            context.startActivity(Intent(context, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT))
        }.onFailure { Log.w("fTubeListener", "could not come to the front: ${it.javaClass.simpleName}") }
    }

    /** Probing MediaCodec takes ~100 ms, so it runs once, off the main thread, at launch. */
    private val capsJob = scope.async(Dispatchers.Default) {
        DeviceCapsProbe.probe(app).also { caps -> caps.summary.forEach { Log.i("fTubeCaps", it) } }
    }
    suspend fun deviceCaps(): DeviceCaps = capsJob.await()

    /** A client for the current server, or null if the URL is not valid. */
    fun api(): InvidiousApi? {
        val url = settings.serverUrl.trim().trimEnd('/').toHttpUrlOrNull() ?: return null
        return InvidiousApi(http, url, settings.proxyStreams)
    }

    /** Caps if the probe has finished; null before that (only used for filtering). */
    @OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)
    val capsNow: DeviceCaps? get() = if (capsJob.isCompleted) capsJob.getCompleted() else null
}

class FTubeApplication : Application(), SingletonImageLoader.Factory {
    lateinit var container: AppContainer
        private set

    override fun onCreate() {
        super.onCreate()
        container = AppContainer(this)
    }

    /** Thumbnails: modest memory cache (this TV has little RAM) and a disk cache for re-visits. */
    override fun newImageLoader(context: PlatformContext): ImageLoader =
        ImageLoader.Builder(context)
            .components { add(OkHttpNetworkFetcherFactory(callFactory = { container.http })) }
            .memoryCache { MemoryCache.Builder().maxSizePercent(context, 0.15).build() }
            .diskCache {
                DiskCache.Builder()
                    .directory(context.cacheDir.resolve("thumbnails"))
                    .maxSizeBytes(150L * 1024 * 1024)
                    .build()
            }
            .build()
}
