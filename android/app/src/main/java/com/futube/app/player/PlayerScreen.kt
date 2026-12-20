package com.futube.app.player

import android.net.Uri
import android.util.Base64
import android.view.KeyEvent as AndroidKeyEvent
import androidx.activity.compose.BackHandler
import androidx.annotation.OptIn
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.focusable
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.MediaSession
import androidx.media3.ui.CaptionStyleCompat
import androidx.media3.ui.PlayerView
import androidx.tv.material3.Text
import com.futube.app.AppContainer
import com.futube.app.data.Caption
import com.futube.app.data.Library
import com.futube.app.data.SponsorBlockApi
import com.futube.app.data.SponsorSegment
import com.futube.app.data.Video
import com.futube.app.data.VideoDetails
import com.futube.app.torrent.MovieHash
import com.futube.app.torrent.OpenSubtitlesApi
import com.futube.app.torrent.SubtitleResult
import com.futube.app.torrent.TmdbApi
import com.futube.app.torrent.TorrServerApi
import com.futube.app.ui.CardButton
import com.futube.app.ui.FColors
import com.futube.app.ui.FocusBox
import com.futube.app.ui.PlaybackSession
import com.futube.app.ui.SleepingAnimalView
import com.futube.app.ui.Spinner
import com.futube.app.ui.StatusView
import com.futube.app.ui.Symbol
import com.futube.app.ui.TorrentPlayback
import com.futube.app.ui.TvFont
import com.futube.app.ui.TvTextField
import com.futube.app.ui.pt
import com.futube.app.ui.ptSp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.withContext
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.android.awaitFrame
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.io.File
import com.futube.app.data.RemoteCommand
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.add
import kotlinx.serialization.json.put
import java.util.Locale
import java.util.UUID

// region YouTube

private sealed interface Phase {
    data object Loading : Phase
    data class Failed(val message: String) : Phase
    data class Ready(val details: VideoDetails, val plan: PlaybackPlan, val qualities: List<QualityOption>) : Phase
}

/** Plays a YouTube video (tvOS `DirectPlayerView`): resolve, then the shared player chrome. */
@OptIn(UnstableApi::class)
@Composable
fun PlayerScreen(c: AppContainer, session: PlaybackSession, onExit: () -> Unit) {
    val video = session.video
    val context = LocalContext.current
    val settings = c.settings
    val controller = remember { PlayerController(context, c.http) }
    var phase by remember { mutableStateOf<Phase>(Phase.Loading) }
    var outOfTime by remember { mutableStateOf(c.screenTime.isExhausted) }
    var segments by remember { mutableStateOf<List<SponsorSegment>>(emptyList()) }
    var qualityIndex by remember { mutableIntStateOf(0) }
    DisposableEffect(controller) { onDispose { controller.release() } }

    LaunchedEffect(video.id) {
        if (outOfTime) return@LaunchedEffect
        val api = c.api() ?: run { phase = Phase.Failed("Set an Invidious server in Options."); return@LaunchedEffect }
        if (video.isTorrent) { phase = Phase.Failed("This item plays through the torrent player."); return@LaunchedEffect }
        try {
            val details = api.videoDetails(video.id)
            if (session.incognito && c.library.isBlocked(details.video)) {
                phase = Phase.Failed("This video or channel is hidden on this profile.")
                return@LaunchedEffect
            }
            val caps = c.deviceCaps()
            val plan = StreamPlanner.plan(details, caps, settings.codec, settings.hdr, settings.preferredHeight)
            if (plan is PlaybackPlan.Unplayable) {
                phase = Phase.Failed("No playable streams were found for this video.")
                return@LaunchedEffect
            }
            val qualities = StreamPlanner.qualityOptions(details, caps, settings.hdr)
            val isLive = details.video.isLive
            val resumeAt = if (isLive) 0.0 else session.startAt ?: c.library.resumePosition(video.id) ?: 0.0
            // Captions in the video's own language first.
            val original = details.audioTracks.firstOrNull { it.isOriginal }?.languageCode.orEmpty()
            val subs = orderCaptions(details.captions, original).take(12).mapIndexed { i, caption ->
                ExternalSub("${ExternalSub.PREFIX}yt$i", caption.label, caption.languageCode, caption.url, MimeTypes.TEXT_VTT)
            }
            controller.stats.plan = plan.description
            controller.load(mediaItem(plan, details.video, session.incognito), subs, (resumeAt * 1000).toLong())
            if (!session.incognito) c.library.recordWatch(details.video)
            phase = Phase.Ready(details, plan, qualities)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            phase = Phase.Failed(e.message ?: "Couldn't load this video.")
        }
    }
    LaunchedEffect(video.id) {
        if (!settings.sponsorBlockEnabled || settings.sponsorCategories.isEmpty() || video.isTorrent) return@LaunchedEffect
        segments = runCatching { SponsorBlockApi.segments(c.http, video.id, settings.sponsorCategories) }
            .getOrElse { if (it is CancellationException) throw it; emptyList() }
    }

    Box(Modifier.fillMaxSize().background(Color.Black)) {
        if (outOfTime) SleepingAnimalView(onClose = onExit)
        else when (val p = phase) {
            Phase.Loading -> StatusView("play.rectangle", "Loading ${video.title}…", isLoading = true)
            is Phase.Failed -> StatusView("exclamationmark.triangle", "Can’t play video", p.message)
            is Phase.Ready -> {
                val details = p.details
                val format = controller.stats.format
                PlayerChrome(
                    c = c,
                    controller = controller,
                    title = details.video.title,
                    isLive = details.video.isLive,
                    liveLabel = p.plan.description,
                    statusLine = null,
                    qualities = if (p.qualities.isEmpty()) emptyList() else listOf("Auto") + p.qualities.map { it.label },
                    currentQuality = qualityIndex,
                    qualityLabel = if (qualityIndex == 0) "Auto" + (format?.height?.takeIf { it > 0 }?.let { " · ${it}p" } ?: "")
                    else p.qualities[qualityIndex - 1].label,
                    onSelectQuality = { i ->
                        qualityIndex = i
                        val caps = c.capsNow ?: return@PlayerChrome
                        val plan = StreamPlanner.plan(
                            details, caps, settings.codec, settings.hdr, settings.preferredHeight,
                            fixed = if (i == 0) null else p.qualities[i - 1],
                        )
                        controller.stats.plan = plan.description
                        controller.replaceBase(mediaItem(plan, details.video, session.incognito))
                    },
                    audioName = { choice ->
                        details.audioTracks.firstOrNull { it.languageCode == choice.language }?.displayName ?: choice.label
                    },
                    sponsorSegments = segments,
                    onTick = { s ->
                        c.screenTime.addPlaybackTime(s)
                        if (c.screenTime.isExhausted) { outOfTime = true; true } else false
                    },
                    onProgress = { s, total -> if (!session.incognito) c.library.saveResume(video.id, s, total) },
                    onExit = onExit,
                    remote = TvRemote.Item(
                        details.video.title, details.video.author, details.video.thumbnailUrl,
                        if (session.incognito) null else details.video, details.video.isLive,
                    ),
                )
            }
        }
    }
}

/** Captions in [language] first, then by name. */
private fun orderCaptions(captions: List<Caption>, language: String): List<Caption> {
    if (language.isEmpty()) return captions
    val base = language.substringBefore("-")
    return captions.sortedWith(compareBy<Caption> { !it.languageCode.startsWith(base) }.thenBy { it.label })
}

private fun mediaItem(plan: PlaybackPlan, video: Video, anonymous: Boolean): MediaItem {
    val builder = MediaItem.Builder().setMediaId(video.id).setMediaMetadata(metadata(video.title, video.author, video.thumbnailUrl, anonymous))
    return when (plan) {
        is PlaybackPlan.Dash -> {
            // A data: URI, so the default media source factory handles DASH and side-loaded
            // subtitles together.
            val b64 = Base64.encodeToString(plan.manifestXml.toByteArray(), Base64.NO_WRAP)
            builder.setUri("data:application/dash+xml;base64,$b64").setMimeType(MimeTypes.APPLICATION_MPD)
        }
        is PlaybackPlan.ServerDash -> builder.setUri(plan.url).setMimeType(MimeTypes.APPLICATION_MPD)
        is PlaybackPlan.Hls -> builder.setUri(plan.url).setMimeType(MimeTypes.APPLICATION_M3U8)
        is PlaybackPlan.Progressive -> builder.setUri(plan.url)
        is PlaybackPlan.Unplayable -> builder
    }.build()
}

/** What the system's media controls show — nothing identifying for incognito or torrents. */
private fun metadata(title: String, artist: String, artwork: String?, anonymous: Boolean): MediaMetadata =
    if (anonymous) MediaMetadata.Builder().setTitle("fTube Player").build()
    else MediaMetadata.Builder().setTitle(title).setArtist(artist).apply { artwork?.let { setArtworkUri(Uri.parse(it)) } }.build()

// endregion

// region Torrents

/** Plays a torrent stream from TorrServer (tvOS `TorrentPlayerView`). */
@OptIn(UnstableApi::class)
@Composable
fun TorrentPlayerScreen(c: AppContainer, playback: TorrentPlayback, onExit: () -> Unit) {
    val context = LocalContext.current
    val settings = c.settings
    val library = c.library
    val controller = remember { PlayerController(context, c.http) }
    var statusLine by remember { mutableStateOf<String?>(null) }
    var outOfTime by remember { mutableStateOf(c.screenTime.isExhausted) }
    val privateSubtitles = remember { mutableListOf<Int>() }
    val ref = playback.libraryRef
    val openSubtitles = remember { OpenSubtitlesApi.from(c.http, context, settings) }
    val item = remember { Video.forTorrent(ref, playback.title) }
    // The subtitle kept with this item, chosen here, on the other TV or on the web page.
    val known = remember { library.remembered(ref.itemId) }
    val upload = known?.subtitleUpload?.takeIf { u -> u.isNotEmpty() && u.all { it.isLetterOrDigit() } }
    // One of the file's own tracks, when that's the choice; the player turns it on.
    val fileId = if (known?.subtitleTrack != null) null else known?.subtitleFileId ?: playback.subtitleFileId
    val language = known?.subtitleLanguage ?: ref.subtitleLanguage
    var rememberedKey by remember {
        mutableStateOf(upload?.let { "${ExternalSub.PREFIX}up$it" } ?: fileId?.let { "${ExternalSub.PREFIX}os$it" })
    }
    val initialDelay = remember { rememberedKey?.let { key -> known?.subtitleDelay?.takeIf { it != 0.0 }?.let { key to it } } }
    var delaySave by remember { mutableStateOf<Job?>(null) }

    /** A remembered subtitle from the sync server, cached for next time. */
    suspend fun fromSyncServer(path: String, cache: File): File? {
        val data = c.sync.fetch("api/subtitles/$path.srt") ?: return null
        return runCatching { withContext(Dispatchers.IO) { cache.writeBytes(data) }; cache }.getOrNull()
    }

    DisposableEffect(controller) {
        onDispose {
            controller.release()
            if (playback.incognito) {
                // Leave nothing behind: the subtitles fetched and, unless the library still
                // holds it, the torrent and its cache on the server.
                privateSubtitles.forEach(library::removeSubtitleFile)
                val kept = (library.history + library.saved).any { it.torrent?.infoHash == playback.hash }
                if (!kept) TorrServerApi.from(c.http, settings)?.let { api -> c.scope.launch { api.remove(playback.hash) } }
            }
        }
    }

    LaunchedEffect(playback.id) {
        if (outOfTime) return@LaunchedEffect
        val remembered = when {
            upload != null -> Library.subtitleCache(context, "up-$upload").takeIf { it.exists() }?.let { rememberedSub("up$upload", it, language) }
            fileId != null -> Library.subtitleFile(context, fileId).takeIf { it.exists() }?.let { rememberedSub("os$fileId", it, language) }
            else -> null
        }
        val media = MediaItem.Builder().setUri(playback.url).setMediaId(ref.itemId)
            .setMediaMetadata(metadata(playback.title, "", null, anonymous = true)).build()
        val start = playback.startAt?.takeIf { it.isFinite() && it > 0 } ?: library.resumePosition(ref.itemId) ?: 0.0
        controller.load(media, listOfNotNull(remembered), (start * 1000).toLong())
        remembered?.let { controller.selectText(it.id) }
        if (!playback.incognito) {
            library.recordWatch(item)
            launch {
                val art = TmdbApi.from(c.http, settings)?.let { runCatching { it.artwork(playback.fileName) }.getOrNull() }
                if (art != null) library.setArtwork(art, item.id)
            }
        }
        // A remembered subtitle that isn't cached comes from the sync server: an added file is
        // only there, and its copy of an OpenSubtitles one saves spending a download.
        if (remembered == null) {
            val fetched = when {
                upload != null -> fromSyncServer("up/$upload", Library.subtitleCache(context, "up-$upload"))
                    ?.let { rememberedSub("up$upload", it, language) }
                fileId != null -> (fromSyncServer("os/$fileId", Library.subtitleFile(context, fileId))
                    ?: runCatching { openSubtitles?.downloadSubtitleFile(fileId) }.getOrNull())
                    ?.let { rememberedSub("os$fileId", it, language) }
                else -> null
            } ?: return@LaunchedEffect
            controller.putExternal(fetched)
        }
    }
    LaunchedEffect(playback.id) {
        val api = TorrServerApi.from(c.http, settings) ?: return@LaunchedEffect
        while (true) {
            runCatching { api.stats(playback.hash) }.getOrNull()?.let { s ->
                statusLine = buildList {
                    add("↓ ${s.downloadText}"); add("↑ ${s.uploadText}")
                    add("${s.seeders} seed${if (s.seeders == 1) "" else "s"}")
                    if (s.peers > s.seeders) add("${s.peers} peers")
                }.joinToString("   ")
            }
            delay(2000)
        }
    }

    Box(Modifier.fillMaxSize().background(Color.Black)) {
        if (outOfTime) {
            SleepingAnimalView(onClose = onExit)
        } else {
            PlayerChrome(
                c = c,
                controller = controller,
                title = playback.title,
                isLive = false,
                liveLabel = "",
                statusLine = statusLine,
                qualities = emptyList(),
                currentQuality = 0,
                qualityLabel = playback.fileName,
                onSelectQuality = {},
                audioName = { it.label },
                sponsorSegments = emptyList(),
                subtitleSearch = SubtitleSearchContext(playback.url, playback.fileSizeBytes, playback.title),
                openSubtitles = openSubtitles,
                preferredSubtitleLanguages = settings.subtitleLanguages,
                onSubtitleChosen = { chosen, chosenLanguage ->
                    rememberedKey = "${ExternalSub.PREFIX}os$chosen"
                    if (playback.incognito) privateSubtitles += chosen
                    else library.rememberSubtitle(chosen, chosenLanguage, ref.itemId)
                },
                initialSubtitleDelay = initialDelay,
                initialAudioTrack = known?.audioTrack,
                initialSubtitleTrack = known?.subtitleTrack,
                onAudioTrackChosen = { n -> if (!playback.incognito) library.rememberAudioTrack(n, ref.itemId) },
                onSubtitleTrackChosen = { n, lang ->
                    rememberedKey = null
                    if (!playback.incognito) library.rememberSubtitleTrack(n, lang, ref.itemId)
                },
                loadSubtitle = { id ->
                    when {
                        id.startsWith("up") -> id.removePrefix("up").takeIf { u -> u.isNotEmpty() && u.all { it.isLetterOrDigit() } }?.let { u ->
                            Library.subtitleCache(context, "up-$u").takeIf { it.exists() } ?: fromSyncServer("up/$u", Library.subtitleCache(context, "up-$u"))
                        }
                        id.startsWith("os") -> id.removePrefix("os").toIntOrNull()?.let { n ->
                            Library.subtitleFile(context, n).takeIf { it.exists() } ?: fromSyncServer("os/$n", Library.subtitleFile(context, n))
                                ?: runCatching { openSubtitles?.downloadSubtitleFile(n) }.getOrNull()
                        }
                        else -> null
                    }
                },
                onSubtitleUploadChosen = { upload, lang ->
                    rememberedKey = "${ExternalSub.PREFIX}up$upload"
                    if (!playback.incognito) library.rememberSubtitleUpload(upload, lang, ref.itemId)
                },
                onSubtitleDelayChanged = { key, value ->
                    if (!playback.incognito && key == rememberedKey) {
                        // Saved once the adjusting stops, even if the player closes first.
                        delaySave?.cancel()
                        delaySave = c.scope.launch { delay(1200); library.rememberSubtitleDelay(value, ref.itemId) }
                    }
                },
                onTick = { s ->
                    c.screenTime.addPlaybackTime(s)
                    if (c.screenTime.isExhausted) { outOfTime = true; true } else false
                },
                onProgress = { s, total -> if (!playback.incognito) library.saveResume(ref.itemId, s, total) },
                onExit = onExit,
                remote = TvRemote.Item(
                    playback.title, "Torrent", library.history.firstOrNull { it.id == ref.itemId }?.thumbnailUrl,
                    if (playback.incognito) null else item,
                ),
            )
        }
    }
}

/** The remembered subtitle as a track; [key] is "os<file id>" or "up<added file id>". */
private fun rememberedSub(key: String, file: File, language: String?): ExternalSub {
    val name = language?.let { Locale.forLanguageTag(it).getDisplayLanguage(Locale.ENGLISH).ifEmpty { it } } ?: "Subtitle"
    return ExternalSub("${ExternalSub.PREFIX}$key", name, language.orEmpty(), Uri.fromFile(file).toString(), MimeTypes.APPLICATION_SUBRIP)
}

// endregion

// region Shared chrome

class SubtitleSearchContext(val streamUrl: String?, val fileSize: Long, val query: String)

private enum class Popup(val title: String) {
    QUALITY("Quality"), AUDIO("Audio Language"), SUBTITLES("Subtitles"), SUBTITLE_SEARCH("Search Subtitles")
}

private enum class Target { SURFACE, SCRUBBER, PLAY, QUALITY, AUDIO, SUBTITLES, POPUP }

private val skipSteps = listOf(10.0, 30.0, 60.0, 120.0)

/**
 * The fTube player controls over ExoPlayer (tvOS `MPVPlayerScreen`): title, scrub bar,
 * play/pause and the Quality / Audio / Subtitles menus. While the controls are hidden, Left and
 * Right skip — 10 s, then 30, 60 and 120 for presses in quick succession.
 */
@OptIn(UnstableApi::class)
@Composable
private fun PlayerChrome(
    c: AppContainer,
    controller: PlayerController,
    title: String,
    isLive: Boolean,
    liveLabel: String,
    statusLine: String?,
    qualities: List<String>,
    currentQuality: Int,
    qualityLabel: String,
    onSelectQuality: (Int) -> Unit,
    audioName: (TrackChoice) -> String,
    sponsorSegments: List<SponsorSegment>,
    onTick: (Double) -> Boolean,
    onProgress: (Double, Double) -> Unit,
    onExit: () -> Unit,
    subtitleSearch: SubtitleSearchContext? = null,
    openSubtitles: OpenSubtitlesApi? = null,
    preferredSubtitleLanguages: List<String> = emptyList(),
    onSubtitleChosen: ((Int, String) -> Unit)? = null,
    /** The remembered subtitle's track id and the timing kept with it, applied once it's on. */
    initialSubtitleDelay: Pair<String, Double>? = null,
    /** Reports a timing change: the subtitle's track id and the new delay. */
    onSubtitleDelayChanged: ((String, Double) -> Unit)? = null,
    /** The file's own audio and subtitle tracks chosen before (counted from 0 in file order),
     *  turned on once the file's tracks are known, and reports of new choices. */
    initialAudioTrack: Int? = null,
    initialSubtitleTrack: Int? = null,
    onAudioTrackChosen: ((Int) -> Unit)? = null,
    onSubtitleTrackChosen: ((Int, String?) -> Unit)? = null,
    /** Fetches a subtitle chosen on the web page's remote ("os<file id>" or "up<id>") as a
     *  local file; null when this player can't take one. */
    loadSubtitle: (suspend (String) -> File?)? = null,
    /** Reports a subtitle file added on the web page and chosen on its remote. */
    onSubtitleUploadChosen: ((String, String?) -> Unit)? = null,
    /** What the web page's remote shows for this video; null keeps it off the remote. */
    remote: TvRemote.Item? = null,
) {
    val context = LocalContext.current
    val player = controller.player
    val scope = rememberCoroutineScope()
    val exit by rememberUpdatedState(onExit)
    val tickHandler by rememberUpdatedState(onTick)
    val progressHandler by rememberUpdatedState(onProgress)

    var moving by remember { mutableStateOf(false) }
    var controlsVisible by remember { mutableStateOf(true) }
    var popup by remember { mutableStateOf<Popup?>(null) }
    var scrubMode by remember { mutableStateOf(false) }
    var currentTime by remember { mutableDoubleStateOf(0.0) }
    var duration by remember { mutableDoubleStateOf(0.0) }
    var isPaused by remember { mutableStateOf(false) }
    var buffering by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }
    var scrubTime by remember { mutableDoubleStateOf(0.0) }
    var scrubberFocused by remember { mutableStateOf(false) }
    var hideTick by remember { mutableIntStateOf(0) }
    var sponsorToast by remember { mutableStateOf<String?>(null) }
    var skipHint by remember { mutableStateOf<Pair<Int, Int>?>(null) }
    var autoSubtitleDone by remember { mutableStateOf(false) }
    val delays = remember { mutableStateMapOf<String, Double>() }
    val originals = remember { mutableMapOf<String, ExternalSub>() }

    // Mutable bookkeeping that shouldn't recompose anything.
    val book = remember { Bookkeeping() }
    // The web page's remote, wired up further down once the menus' functions exist.
    val remoteHooks = remember { RemoteHooks() }

    val requesters = remember { Target.entries.associateWith { FocusRequester() } }
    var focusTarget by remember { mutableStateOf(Target.PLAY) }
    var focusTick by remember { mutableIntStateOf(0) }
    fun focus(t: Target) { focusTarget = t; focusTick++ }
    LaunchedEffect(focusTick) {
        awaitFrame()
        runCatching { requesters.getValue(focusTarget).requestFocus() }
    }

    fun clamp(t: Double) = if (duration > 0) t.coerceIn(0.0, duration) else maxOf(t, 0.0)
    fun seekTo(t: Double) { player.seekTo((clamp(t) * 1000).toLong()) }

    fun poke() { controlsVisible = true; hideTick++ }
    fun showControls() { controlsVisible = true; focus(Target.PLAY); hideTick++ }
    fun commitScrub() {
        seekTo(scrubTime)
        currentTime = scrubTime
        scrubMode = false
        focus(Target.SCRUBBER)
        poke()
    }
    fun hideControls() {
        if (scrubMode) { commitScrub(); return }
        controlsVisible = false
        focus(Target.SURFACE)
    }
    fun togglePause() {
        if (player.playWhenReady) player.pause() else player.play()
        isPaused = !player.playWhenReady
        poke()
    }
    fun openPopup(p: Popup) { popup = p; focus(Target.POPUP) }
    fun closePopup() {
        val p = popup
        popup = null
        focus(when (p) { Popup.QUALITY -> Target.QUALITY; Popup.AUDIO -> Target.AUDIO; else -> Target.SUBTITLES })
        poke()
    }
    fun enterScrub() {
        if (isLive || duration <= 0) return
        scrubMode = true
        scrubTime = currentTime
        controlsVisible = true
    }
    fun scrubBy(sign: Int) {
        val now = System.currentTimeMillis()
        book.seekStep = if (now - book.lastSeekAt < 600) minOf(book.seekStep * 1.6, 120.0) else 10.0
        book.lastSeekAt = now
        scrubTime = clamp(scrubTime + sign * book.seekStep)
        if (now - book.lastLiveSeek > 100) { seekTo(scrubTime); book.lastLiveSeek = now }
    }
    fun seekBy(sign: Int) {
        val now = System.currentTimeMillis()
        book.seekStep = if (now - book.lastSeekAt < 600) minOf(book.seekStep * 1.6, 120.0) else 10.0
        book.lastSeekAt = now
        currentTime = clamp(currentTime + sign * book.seekStep)
        seekTo(currentTime)
    }
    fun sideTap(side: Int) {
        if (controlsVisible || popup != null || scrubMode || duration <= 0) return
        val now = System.currentTimeMillis()
        val continues = side == book.tapSide && now - book.lastTapAt <= 1200
        book.tapSide = side
        book.lastTapAt = now
        book.tapCount = if (continues) book.tapCount + 1 else 1
        val step = skipSteps[minOf(book.tapCount - 1, skipSteps.size - 1)]
        currentTime = clamp(currentTime + side * step)
        seekTo(currentTime)
        skipHint = side to step.toInt()
        book.hintTick++
    }

    // Player events.
    DisposableEffect(player) {
        val listener = object : Player.Listener {
            override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) {
                if (!playWhenReady && !isLive && duration > 0) {
                    currentTime = player.currentPosition / 1000.0
                    progressHandler(currentTime, duration)
                }
            }
            override fun onPlaybackStateChanged(state: Int) {
                buffering = state == Player.STATE_BUFFERING || state == Player.STATE_IDLE
                if (state == Player.STATE_ENDED) exit()
            }
            override fun onPlayerError(e: PlaybackException) {
                error = e.cause?.message ?: e.message ?: e.errorCodeName
            }
        }
        player.addListener(listener)
        onDispose { player.removeListener(listener) }
    }
    // The web page's remote: the same moves, and Stop leaves the player. Each shows the
    // controls for a moment, so whoever is watching sees what just happened.
    DisposableEffect(player) {
        val token = remote?.let { item ->
            c.tvRemote.begin(item, TvRemote.Controls(
                play = { player.play(); isPaused = false; poke() },
                pause = { player.pause(); isPaused = true; poke() },
                toggle = { togglePause() },
                seek = { t -> if (!isLive) { seekTo(t); currentTime = clamp(t); poke() } },
                skip = { d ->
                    if (!isLive) {
                        val t = clamp(player.currentPosition / 1000.0 + d)
                        seekTo(t); currentTime = t; poke()
                    }
                },
                stop = { exit() },
                choose = { cmd -> remoteHooks.choose(cmd) },
            ))
        }
        onDispose { c.tvRemote.end(token) }
    }
    // The system's media controls (and the remote's media keys) drive the same player.
    DisposableEffect(player) {
        val session = MediaSession.Builder(context, player).setId("ftube-" + UUID.randomUUID()).build()
        onDispose { session.release() }
    }
    // Leaving the app pauses and saves the place.
    LifecycleEventEffect(Lifecycle.Event.ON_STOP) {
        player.pause()
        isPaused = true
        if (!isLive) progressHandler(player.currentPosition / 1000.0, duration)
    }
    DisposableEffect(Unit) {
        onDispose { if (!isLive) progressHandler(currentTime, duration) }
    }

    // The twice-a-second tick: time, sponsor skipping, screen time, saving progress.
    LaunchedEffect(Unit) {
        while (true) {
            if (!scrubMode) currentTime = player.currentPosition / 1000.0
            duration = player.duration.takeIf { it != C.TIME_UNSET && it > 0 }?.div(1000.0) ?: 0.0
            isPaused = !player.playWhenReady
            c.tvRemote.update(player.currentPosition / 1000.0, duration, isPaused, buffering)
            remoteHooks.tracks()?.let(c.tvRemote::setTracks)
            if (remote != null) {
                val (volume, muted) = controller.volume()
                c.tvRemote.setPlayer(buildJsonObject {
                    put("volume", volume)
                    put("muted", muted)
                    put("stream", controller.streamInfo())
                })
            }
            // Skip a sponsor segment the moment playback enters it.
            if (sponsorSegments.isNotEmpty() && !scrubMode && !isLive && duration > 0) {
                val segment = sponsorSegments.firstOrNull { it.contains(currentTime) }
                if (segment != null && segment.id != book.lastSkippedSegment) {
                    book.lastSkippedSegment = segment.id
                    seekTo(segment.end)
                    currentTime = segment.end
                    sponsorToast = segment.category.title
                    book.toastTick++
                }
            }
            if (!isPaused && !buffering && !scrubMode && popup == null) {
                if (tickHandler(0.5)) { player.pause(); isPaused = true }
                val now = System.currentTimeMillis()
                if (now - book.lastProgressSave > 5000) {
                    book.lastProgressSave = now
                    if (!isLive) progressHandler(currentTime, duration)
                }
            }
            delay(500)
        }
    }
    // Controls hide after 5 s unless paused, scrubbing or in a menu.
    LaunchedEffect(hideTick) {
        if (hideTick == 0) return@LaunchedEffect
        delay(5000)
        if (!moving && !isPaused && popup == null && !scrubMode && controlsVisible) hideControls()
    }
    LaunchedEffect(Unit) { hideTick++; focus(Target.PLAY) }
    LaunchedEffect(book.toastTick) { if (sponsorToast != null) { delay(2000); sponsorToast = null } }
    LaunchedEffect(book.hintTick) { if (skipHint != null) { delay(900); skipHint = null } }

    // The tracks chosen for this item before, once the file's tracks are known.
    var initialTracksDone by remember { mutableStateOf(false) }
    LaunchedEffect(controller.tracks) {
        if (initialTracksDone || controller.tracks.groups.isEmpty()) return@LaunchedEffect
        initialTracksDone = true
        initialAudioTrack?.let(controller::audioKeyAt)?.let(controller::selectAudio)
        initialSubtitleTrack?.let(controller::textKeyAt)?.let { controller.selectText(it); autoSubtitleDone = true }
    }

    // Auto-select a subtitle in a preferred language, once, when the file has some.
    val textChoices = controller.textChoices
    LaunchedEffect(textChoices.size) {
        if (initialSubtitleTrack != null && !initialTracksDone) return@LaunchedEffect
        if (autoSubtitleDone || textChoices.isEmpty() || preferredSubtitleLanguages.isEmpty()) return@LaunchedEffect
        autoSubtitleDone = true
        if (controller.currentTextKey() != null || controller.externalSubs.isNotEmpty()) return@LaunchedEffect
        for (code in preferredSubtitleLanguages) {
            val match = textChoices.firstOrNull { matchesLanguage(it.language, code) } ?: continue
            controller.selectText(match.key)
            break
        }
    }

    // Subtitle timing: a shifted copy of the current external file.
    fun setDelay(value: Double, report: Boolean = true) {
        val key = controller.currentTextKey() ?: return
        val baseId = key.substringBefore("@")
        val original = originals[baseId] ?: controller.externalSubs.firstOrNull { it.id == key }?.also { originals[baseId] = it } ?: return
        val rounded = Math.round(value * 10) / 10.0
        delays[baseId] = rounded
        if (report) onSubtitleDelayChanged?.invoke(baseId, rounded)
        poke()
        if (rounded == 0.0) { controller.putExternal(original, replacing = key); return }
        scope.launch {
            val tag = baseId.filter { it.isLetterOrDigit() } + "_" + rounded.toString().replace('.', '_').replace('-', 'm')
            val file = runCatching { SubtitleShift.write(c.http, original.uri, rounded, context.cacheDir, tag) }.getOrNull() ?: return@launch
            controller.putExternal(
                original.copy(id = "$baseId@$rounded", uri = Uri.fromFile(file).toString(), mimeType = ExternalSub.mimeFor(file.name)),
                replacing = key,
            )
        }
    }

    // The timing kept with the remembered subtitle, once that subtitle is on.
    var initialDelayDone by remember { mutableStateOf(false) }
    val currentTextKey = controller.currentTextKey()
    LaunchedEffect(currentTextKey) {
        val (subId, value) = initialSubtitleDelay ?: return@LaunchedEffect
        if (initialDelayDone || currentTextKey != subId) return@LaunchedEffect
        initialDelayDone = true
        setDelay(value, report = false)
    }

    // Online subtitle search.
    var subtitleQuery by remember { mutableStateOf(subtitleSearch?.query.orEmpty()) }
    var subtitleResults by remember { mutableStateOf<List<SubtitleResult>>(emptyList()) }
    var searchingSubtitles by remember { mutableStateOf(false) }
    var subtitleError by remember { mutableStateOf<String?>(null) }
    var searchedOnce by remember { mutableStateOf(false) }
    var downloadingId by remember { mutableStateOf<Int?>(null) }
    val canSearchSubtitles = openSubtitles != null && subtitleSearch != null

    fun searchSubtitles(useHash: Boolean) {
        val api = openSubtitles ?: return
        val ctx = subtitleSearch ?: return
        searchingSubtitles = true
        searchedOnce = true
        subtitleError = null
        subtitleResults = emptyList()
        scope.launch {
            try {
                // The file's hash finds exactly-matching timings; a name search is the fallback.
                val hash = if (useHash && ctx.streamUrl != null && ctx.fileSize > 0) MovieHash.compute(c.http, ctx.streamUrl, ctx.fileSize) else null
                val typed = subtitleQuery.trim()
                var found = api.search(hash, if (hash == null) typed else null, preferredSubtitleLanguages)
                if (found.isEmpty() && typed.isNotEmpty()) found = api.search(null, typed, preferredSubtitleLanguages)
                subtitleResults = found.take(20)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                subtitleError = e.message
            } finally {
                searchingSubtitles = false
            }
        }
    }
    fun useSubtitle(result: SubtitleResult) {
        val api = openSubtitles ?: return
        downloadingId = result.id
        scope.launch {
            try {
                val file = api.downloadSubtitleFile(result.id)
                controller.putExternal(
                    ExternalSub("${ExternalSub.PREFIX}os${result.id}", "${result.languageName} — ${result.release}", result.language, Uri.fromFile(file).toString(), MimeTypes.APPLICATION_SUBRIP),
                )
                onSubtitleChosen?.invoke(result.id, result.language)
                closePopup()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                subtitleError = e.message
            } finally {
                downloadingId = null
            }
        }
    }
    fun openSubtitleSearch() {
        if (subtitleQuery.isEmpty()) subtitleQuery = subtitleSearch?.query.orEmpty()
        openPopup(Popup.SUBTITLE_SEARCH)
        if (!searchedOnce) searchSubtitles(useHash = true)
    }

    // The web page's remote: the menus as it shows them, and its choices, handled as if made in
    // the menus here — so they're remembered the same way. Ids: "a<n>" and "s<n>" for the file's
    // own tracks (counted from 0 in file order, as the library remembers them; YouTube's audio
    // languages count the same way), "yt<n>" for YouTube's captions, "q<n>" for qualities,
    // "os<file id>" and "up<id>" for subtitle files, and "off".
    fun subtitleId(key: String): String? =
        if (key.startsWith(ExternalSub.PREFIX)) key.removePrefix(ExternalSub.PREFIX).substringBefore("@")
        else controller.textOrdinal(key)?.let { "s$it" }

    fun remoteTracks(): JsonObject = buildJsonObject {
        val audio = controller.audioChoices
        if (audio.size > 1) {
            put("audio", buildJsonArray {
                for (a in audio) {
                    val n = controller.audioOrdinal(a.key) ?: continue
                    add(buildJsonObject {
                        put("id", "a$n"); put("title", audioName(a))
                        a.language?.let { put("language", it) }
                        a.codec?.let { put("codec", it) }
                        if (a.channels > 0) put("channels", a.channels)
                    })
                }
            })
            audio.firstOrNull { it.selected }?.let { controller.audioOrdinal(it.key) }?.let { put("audioSelected", "a$it") }
        }
        if (qualities.size > 1) {
            put("qualities", buildJsonArray { qualities.forEachIndexed { i, q -> add(buildJsonObject { put("id", "q$i"); put("title", q) }) } })
            put("quality", "q$currentQuality")
        }
        put("subtitles", buildJsonArray {
            for (t in controller.textChoices) {
                val id = subtitleId(t.key) ?: continue
                add(buildJsonObject {
                    put("id", id); put("title", t.label)
                    t.language?.takeIf { it.isNotEmpty() }?.let { put("language", it) }
                    put("kind", when {
                        id.startsWith("os") -> "opensubtitles"
                        id.startsWith("up") -> "added"
                        id.startsWith("yt") -> "youtube"
                        else -> "file"
                    })
                    if (t.forced) put("forced", true)
                })
            }
        })
        val current = controller.currentTextKey()
        put("subtitle", current?.let(::subtitleId) ?: "off")
        val external = current?.startsWith(ExternalSub.PREFIX) == true
        put("delay", if (external) delays[current!!.substringBefore("@")] ?: 0.0 else 0.0)
        // ExoPlayer can only shift a subtitle file, by rewriting it.
        put("delayable", external)
        put("search", loadSubtitle != null)
    }

    fun rememberExternal(id: String, language: String?) {
        when {
            id.startsWith("os") -> id.removePrefix("os").toIntOrNull()?.let { onSubtitleChosen?.invoke(it, language.orEmpty()) }
            id.startsWith("up") -> onSubtitleUploadChosen?.invoke(id.removePrefix("up"), language)
        }
    }

    /** A subtitle file chosen on the remote: shown (fetched first if it's new) and remembered. */
    fun useRemoteSubtitle(id: String, label: String, language: String?) {
        controller.textChoices.firstOrNull { it.key.startsWith(ExternalSub.PREFIX) && subtitleId(it.key) == id }?.let {
            // Chosen again, it starts in sync, as a new choice does on every screen.
            val base = it.key.substringBefore("@")
            val original = originals[base]
            if (it.key != base && original != null) {
                delays[base] = 0.0
                controller.putExternal(original, replacing = it.key)
            } else {
                controller.selectText(it.key)
            }
            rememberExternal(id, language ?: it.language)
            poke()
            return
        }
        val load = loadSubtitle ?: return
        scope.launch {
            val file = runCatching { load(id) }.getOrNull() ?: return@launch
            delays.remove("${ExternalSub.PREFIX}$id")
            originals.remove("${ExternalSub.PREFIX}$id")
            controller.putExternal(ExternalSub("${ExternalSub.PREFIX}$id", label, language.orEmpty(), Uri.fromFile(file).toString(), MimeTypes.APPLICATION_SUBRIP))
            rememberExternal(id, language)
            poke()
        }
    }

    fun remoteChoice(cmd: RemoteCommand) {
        val id = cmd.track
        fun number(prefix: String) = id?.takeIf { it.startsWith(prefix) }?.removePrefix(prefix)?.toIntOrNull()
        when (cmd.action) {
            "audio" -> number("a")?.let(controller::audioKeyAt)?.let { key ->
                if (controller.audioChoices.none { it.key == key && it.selected }) {
                    controller.selectAudio(key)
                    controller.audioOrdinal(key)?.let { onAudioTrackChosen?.invoke(it) }
                }
                poke()
            }
            "quality" -> number("q")?.takeIf { it in qualities.indices && it != currentQuality }?.let { onSelectQuality(it); poke() }
            "delay" -> if (controller.currentTextKey()?.startsWith(ExternalSub.PREFIX) == true) setDelay(cmd.seconds ?: 0.0)
            "volume" -> controller.setVolume(cmd.volume, cmd.muted)
            "subtitle" -> {
                val upload = cmd.upload?.takeIf { u -> u.isNotEmpty() && u.all { it.isLetterOrDigit() } }
                val own = number("s")
                when {
                    cmd.fileId != null -> useRemoteSubtitle("os${cmd.fileId}", cmd.label ?: "OpenSubtitles", cmd.language)
                    upload != null -> useRemoteSubtitle("up$upload", cmd.label ?: "Your subtitle file", cmd.language)
                    id == "off" -> { controller.selectText(null); poke() }
                    own != null -> controller.textKeyAt(own)?.let { key ->
                        controller.selectText(key)
                        onSubtitleTrackChosen?.invoke(own, controller.textChoices.firstOrNull { it.key == key }?.language)
                        poke()
                    }
                    id != null -> useRemoteSubtitle(id, id, null)
                }
            }
        }
    }

    remoteHooks.choose = { remoteChoice(it) }
    remoteHooks.tracks = { if (remote != null) remoteTracks() else null }

    BackHandler {
        when {
            popup != null -> closePopup()
            scrubMode -> commitScrub()
            controlsVisible -> hideControls()
            else -> exit()
        }
    }

    val destinationVideo = remote?.video?.takeIf { c.sync.isEnabled && c.profiles.current?.isChild == false }
    if (moving && destinationVideo != null) {
        MoveToTv(c, destinationVideo,
            freeze = {
                player.pause()
                currentTime = player.currentPosition / 1000.0
                if (!isLive) progressHandler(currentTime, duration)
                currentTime
            },
            onDismiss = { moving = false; showControls() },
            onMoved = { exit() })
    }

    val audioChoices = controller.audioChoices
    val hasAudioChoice = audioChoices.size > 1
    val hasSubtitleChoice = textChoices.isNotEmpty() || canSearchSubtitles
    val currentText = controller.currentTextKey()

    Box(
        Modifier
            .fillMaxSize()
            .onPreviewKeyEvent { e ->
                if (e.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                when (e.nativeKeyEvent.keyCode) {
                    AndroidKeyEvent.KEYCODE_MEDIA_PLAY_PAUSE -> { togglePause(); true }
                    AndroidKeyEvent.KEYCODE_MEDIA_PLAY -> { player.play(); isPaused = false; poke(); true }
                    AndroidKeyEvent.KEYCODE_MEDIA_PAUSE -> { player.pause(); isPaused = true; poke(); true }
                    AndroidKeyEvent.KEYCODE_MEDIA_FAST_FORWARD -> { if (!isLive) seekBy(1); poke(); true }
                    AndroidKeyEvent.KEYCODE_MEDIA_REWIND -> { if (!isLive) seekBy(-1); poke(); true }
                    else -> { if (controlsVisible) hideTick++; false }
                }
            },
    ) {
        AndroidView(
            modifier = Modifier.fillMaxSize(),
            factory = { ctx ->
                PlayerView(ctx).apply {
                    this.player = player
                    useController = false
                    keepScreenOn = true
                    isFocusable = false
                    setShowBuffering(PlayerView.SHOW_BUFFERING_NEVER)
                    subtitleView?.apply {
                        setFractionalTextSize(0.058f)
                        setStyle(CaptionStyleCompat(android.graphics.Color.WHITE, android.graphics.Color.TRANSPARENT, android.graphics.Color.TRANSPARENT, CaptionStyleCompat.EDGE_TYPE_DROP_SHADOW, android.graphics.Color.BLACK, null))
                    }
                }
            },
        )

        if (buffering && !scrubMode && error == null) Spinner(90, Modifier.align(Alignment.Center))
        error?.let { StatusView("exclamationmark.triangle", "Can’t play video", it, modifier = Modifier.background(Color.Black.copy(alpha = 0.7f))) }

        // Skip hint, on the side that was pressed.
        skipHint?.let { (side, seconds) ->
            Column(
                Modifier
                    .align(if (side > 0) Alignment.CenterEnd else Alignment.CenterStart)
                    .padding(horizontal = 130.pt)
                    .size(220.pt)
                    .clip(CircleShape)
                    .background(Color.Black.copy(alpha = 0.6f)),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(8.pt, Alignment.CenterVertically),
            ) {
                Symbol(if (side > 0) "goforward" else "gobackward", 72.pt, Color.White)
                Text("$seconds", fontSize = 50.ptSp, fontWeight = FontWeight.Bold, color = Color.White)
            }
        }

        AnimatedVisibility(sponsorToast != null, Modifier.align(Alignment.TopCenter).padding(top = 120.pt), enter = fadeIn(), exit = fadeOut()) {
            Row(
                Modifier.clip(CircleShape).background(Color.Black.copy(alpha = 0.75f))
                    .border(1.pt, Color.White.copy(alpha = 0.2f), CircleShape)
                    .padding(horizontal = 26.pt, vertical = 14.pt),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.pt),
            ) {
                Symbol("forward.end.alt.fill", 30.pt, Color.White)
                Text("Skipped ${(sponsorToast ?: "").lowercase()}", fontSize = TvFont.callout.ptSp, fontWeight = FontWeight.Medium, color = Color.White)
            }
        }

        if (c.settings.statsOverlay) StatsOverlay(controller, Modifier.align(Alignment.TopStart).padding(48.pt))

        if (!controlsVisible) {
            // Invisible, focusable surface: Left/Right skip, anything else brings the controls.
            Box(
                Modifier
                    .fillMaxSize()
                    .focusRequester(requesters.getValue(Target.SURFACE))
                    .onKeyEvent { e ->
                        if (e.type != KeyEventType.KeyDown) return@onKeyEvent false
                        when (e.nativeKeyEvent.keyCode) {
                            AndroidKeyEvent.KEYCODE_DPAD_LEFT -> { if (!isLive) sideTap(-1); true }
                            AndroidKeyEvent.KEYCODE_DPAD_RIGHT -> { if (!isLive) sideTap(1); true }
                            AndroidKeyEvent.KEYCODE_DPAD_UP, AndroidKeyEvent.KEYCODE_DPAD_DOWN,
                            AndroidKeyEvent.KEYCODE_DPAD_CENTER, AndroidKeyEvent.KEYCODE_ENTER -> { showControls(); true }
                            else -> false
                        }
                    }
                    .focusable(),
            )
        } else {
            ControlBar(
                title = title,
                statusLine = statusLine,
                isLive = isLive,
                liveLabel = liveLabel,
                displayTime = if (scrubMode) scrubTime else currentTime,
                duration = duration,
                scrubMode = scrubMode,
                scrubberHot = scrubMode || scrubberFocused,
                isPaused = isPaused,
                qualityLabel = qualityLabel,
                showQuality = qualities.isNotEmpty(),
                showAudio = hasAudioChoice,
                showSubtitles = hasSubtitleChoice,
                onMove = if (destinationVideo != null) ({ moving = true }) else null,
                requesters = requesters,
                onScrubberFocus = { scrubberFocused = it },
                onScrubClick = { if (scrubMode) commitScrub() else enterScrub() },
                onScrubKey = { sign -> scrubBy(sign) },
                onPlayPause = ::togglePause,
                onQuality = { openPopup(Popup.QUALITY) },
                onAudio = { openPopup(Popup.AUDIO) },
                onSubtitles = {
                    if (textChoices.isEmpty() && canSearchSubtitles) openSubtitleSearch() else openPopup(Popup.SUBTITLES)
                },
                modifier = Modifier.align(Alignment.BottomCenter),
            )
        }

        popup?.let { p ->
            PopupCard(p.title, Modifier.align(Alignment.BottomStart).padding(start = 40.pt, bottom = 210.pt)) {
                val first = requesters.getValue(Target.POPUP)
                var firstUsed = false
                fun firstModifier(): Modifier = if (!firstUsed) { firstUsed = true; Modifier.focusRequester(first) } else Modifier
                when (p) {
                    Popup.QUALITY -> qualities.forEachIndexed { i, q ->
                        PopupRow(q, i == currentQuality, firstModifier()) {
                            onSelectQuality(i)
                            closePopup()
                        }
                    }
                    Popup.AUDIO -> audioChoices.forEach { a ->
                        PopupRow(audioName(a), a.selected, firstModifier()) {
                            controller.selectAudio(a.key)
                            controller.audioOrdinal(a.key)?.let { onAudioTrackChosen?.invoke(it) }
                            closePopup()
                        }
                    }
                    Popup.SUBTITLES -> {
                        PopupRow("Off", currentText == null, firstModifier()) {
                            controller.selectText(null)
                            closePopup()
                        }
                        textChoices.forEach { t ->
                            PopupRow(t.label, t.key == currentText) {
                                controller.selectText(t.key)
                                controller.textOrdinal(t.key)?.let { onSubtitleTrackChosen?.invoke(it, t.language) }
                                closePopup()
                            }
                        }
                        if (canSearchSubtitles) {
                            PopupDivider()
                            PopupRow("Search online…", false) { openSubtitleSearch() }
                        }
                        if (currentText != null && currentText.startsWith(ExternalSub.PREFIX)) {
                            val delayValue = delays[currentText.substringBefore("@")] ?: 0.0
                            PopupDivider()
                            Text(
                                if (delayValue == 0.0) "Timing: in sync" else String.format(Locale.US, "Timing: %+.1fs", delayValue),
                                fontSize = TvFont.callout.ptSp, fontWeight = FontWeight.Medium, color = Color.White.copy(alpha = 0.6f),
                                modifier = Modifier.padding(start = 8.pt, bottom = 2.pt),
                            )
                            PopupRow("Subtitles earlier (−0.5s)", false) { setDelay(delayValue - 0.5) }
                            PopupRow("Subtitles later (+0.5s)", false) { setDelay(delayValue + 0.5) }
                            if (delayValue != 0.0) PopupRow("Reset timing", false) { setDelay(0.0) }
                        }
                    }
                    Popup.SUBTITLE_SEARCH -> {
                        TvTextField(
                            subtitleQuery, { subtitleQuery = it }, "Film or show name",
                            Modifier.fillMaxWidth().then(firstModifier()), onSubmit = { searchSubtitles(useHash = false) }, fontSize = TvFont.body,
                        )
                        PopupRow("Search for “$subtitleQuery”", false) { searchSubtitles(useHash = false) }
                        PopupDivider()
                        when {
                            searchingSubtitles -> Row(Modifier.padding(vertical = 10.pt), horizontalArrangement = Arrangement.spacedBy(12.pt), verticalAlignment = Alignment.CenterVertically) {
                                Spinner(30); Text("Searching…", fontSize = TvFont.body.ptSp, color = Color.White)
                            }
                            subtitleError != null -> Text(subtitleError!!, fontSize = TvFont.callout.ptSp, color = FColors.orange, modifier = Modifier.padding(vertical = 10.pt))
                            subtitleResults.isEmpty() -> Text("Nothing found for this file.", fontSize = TvFont.body.ptSp, color = FColors.secondary, modifier = Modifier.padding(vertical = 10.pt))
                            else -> subtitleResults.forEach { r ->
                                PopupRow("${r.languageName} — ${r.subtitle}", downloadingId == r.id) { useSubtitle(r) }
                            }
                        }
                    }
                }
            }
        }
    }
}

/** The web page's remote's way into the player's menus, set on each composition. */
private class RemoteHooks {
    var choose: (RemoteCommand) -> Unit = {}
    var tracks: () -> JsonObject? = { null }
}

private class Bookkeeping {
    var seekStep = 10.0
    var lastSeekAt = 0L
    var lastLiveSeek = 0L
    var lastProgressSave = 0L
    var lastSkippedSegment: String? = null
    var tapSide = 0
    var tapCount = 0
    var lastTapAt = 0L
    var toastTick by mutableIntStateOf(0)
    var hintTick by mutableIntStateOf(0)
}

private fun matchesLanguage(language: String?, code: String): Boolean {
    val lang = language?.lowercase() ?: return false
    if (lang.startsWith(code)) return true
    val iso3 = runCatching { Locale.forLanguageTag(code).isO3Language }.getOrNull()
    return iso3 != null && (lang == iso3 || lang.startsWith("$iso3-"))
}

@Composable
private fun ControlBar(
    title: String,
    statusLine: String?,
    isLive: Boolean,
    liveLabel: String,
    displayTime: Double,
    duration: Double,
    scrubMode: Boolean,
    scrubberHot: Boolean,
    isPaused: Boolean,
    qualityLabel: String,
    showQuality: Boolean,
    showAudio: Boolean,
    showSubtitles: Boolean,
    onMove: (() -> Unit)?,
    requesters: Map<Target, FocusRequester>,
    onScrubberFocus: (Boolean) -> Unit,
    onScrubClick: () -> Unit,
    onScrubKey: (Int) -> Unit,
    onPlayPause: () -> Unit,
    onQuality: () -> Unit,
    onAudio: () -> Unit,
    onSubtitles: () -> Unit,
    modifier: Modifier,
) {
    val shadow = Shadow(Color.Black.copy(alpha = 0.5f), Offset(0f, 1f), 6f)
    val tabular = TextStyle(fontFeatureSettings = "tnum")
    Column(
        modifier
            .fillMaxWidth()
            .background(Brush.verticalGradient(listOf(Color.Transparent, FColors.canvas.copy(alpha = 0.38f), FColors.canvas.copy(alpha = 0.78f), FColors.canvas.copy(alpha = 0.98f))))
            .padding(start = 80.pt, end = 80.pt, top = 170.pt, bottom = 66.pt),
        verticalArrangement = Arrangement.spacedBy(24.pt),
    ) {
        Text(title, fontSize = 42.ptSp, fontWeight = FontWeight.Bold, color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis, style = TextStyle(shadow = shadow))
        if (statusLine != null) {
            Text(statusLine, fontSize = 24.ptSp, fontWeight = FontWeight.Medium, color = Color.White.copy(alpha = 0.7f), style = tabular.copy(shadow = shadow))
        }
        if (isLive) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.pt)) {
                Box(Modifier.size(16.pt).clip(CircleShape).background(FColors.systemRed))
                Text("LIVE", fontSize = TvFont.title3.ptSp, fontWeight = FontWeight.Bold, color = Color.White)
                Spacer(Modifier.weight(1f))
                Text(liveLabel, fontSize = TvFont.callout.ptSp, color = Color.White.copy(alpha = 0.6f))
            }
        } else {
            Column(verticalArrangement = Arrangement.spacedBy(12.pt)) {
                FocusBox(
                    onClick = onScrubClick,
                    onFocus = onScrubberFocus,
                    modifier = Modifier
                        .fillMaxWidth()
                        .focusRequester(requesters.getValue(Target.SCRUBBER))
                        .onPreviewKeyEvent { e ->
                            if (!scrubMode) return@onPreviewKeyEvent false
                            when (e.nativeKeyEvent.keyCode) {
                                AndroidKeyEvent.KEYCODE_DPAD_LEFT -> { if (e.type == KeyEventType.KeyDown) onScrubKey(-1); true }
                                AndroidKeyEvent.KEYCODE_DPAD_RIGHT -> { if (e.type == KeyEventType.KeyDown) onScrubKey(1); true }
                                AndroidKeyEvent.KEYCODE_DPAD_UP, AndroidKeyEvent.KEYCODE_DPAD_DOWN -> true
                                else -> false
                            }
                        },
                ) { ProgressBar(if (duration > 0) (displayTime / duration).coerceIn(0.0, 1.0).toFloat() else 0f, scrubMode, scrubberHot) }
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(timeString(displayTime), fontSize = TvFont.callout.ptSp, color = if (scrubberHot) Color.White else Color.White.copy(alpha = 0.7f), style = tabular)
                    Spacer(Modifier.weight(1f))
                    if (scrubberHot) {
                        Text(if (scrubMode) "◀ ▶ scrub · click to set" else "click to scrub", fontSize = TvFont.callout.ptSp, color = Color.White.copy(alpha = 0.55f))
                        Spacer(Modifier.weight(1f))
                    }
                    Text(timeString(duration), fontSize = TvFont.callout.ptSp, color = Color.White.copy(alpha = 0.7f), style = tabular)
                }
            }
        }
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(18.pt)) {
            CardButton(
                null, symbol = if (isPaused) "play.fill" else "pause.fill", onClick = onPlayPause,
                modifier = Modifier.focusRequester(requesters.getValue(Target.PLAY)), fontSize = TvFont.title3, horizontalPadding = 24, verticalPadding = 12,
            )
            if (showQuality) CardButton("Quality", onClick = onQuality, modifier = Modifier.focusRequester(requesters.getValue(Target.QUALITY)), fontSize = TvFont.callout, horizontalPadding = 24)
            if (showAudio) CardButton("Audio", onClick = onAudio, modifier = Modifier.focusRequester(requesters.getValue(Target.AUDIO)), fontSize = TvFont.callout, horizontalPadding = 24)
            if (showSubtitles) CardButton("Subtitles", onClick = onSubtitles, modifier = Modifier.focusRequester(requesters.getValue(Target.SUBTITLES)), fontSize = TvFont.callout, horizontalPadding = 24)
            Spacer(Modifier.weight(1f))
            if (onMove != null) CardButton("Move to TV", onClick = onMove, symbol = "tv", fontSize = TvFont.callout, horizontalPadding = 24)
            Text(qualityLabel, modifier = Modifier.widthIn(max = 350.pt), fontSize = TvFont.callout.ptSp, fontWeight = FontWeight.Medium, color = Color.White.copy(alpha = 0.6f), maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

@Composable
private fun ProgressBar(progress: Float, scrubMode: Boolean, hot: Boolean) {
    val barHeight = if (scrubMode) 12.pt else 7.pt
    val knob = if (scrubMode) 28.pt else if (hot) 22.pt else 0.pt
    Canvas(Modifier.fillMaxWidth().height(30.pt)) {
        val h = barHeight.toPx()
        val y = (size.height - h) / 2
        val radius = CornerRadius(h / 2)
        drawRoundRect(Color.White.copy(alpha = if (hot) 0.3f else 0.22f), Offset(0f, y), Size(size.width, h), radius)
        drawRoundRect(FColors.highlight, Offset(0f, y), Size(maxOf(h, size.width * progress), h), radius)
        val k = knob.toPx()
        if (k > 0) {
            val cx = size.width * progress
            drawCircle(Color.Black.copy(alpha = 0.35f), k / 2 + 2, Offset(cx, size.height / 2 + 1))
            drawCircle(Color.White, k / 2, Offset(cx, size.height / 2))
        }
    }
}

@Composable
private fun PopupCard(title: String, modifier: Modifier, content: @Composable () -> Unit) {
    Column(
        modifier
            .width(480.pt)
            .shadow(20.pt, RoundedCornerShape(22.pt))
            .clip(RoundedCornerShape(22.pt))
            .background(FColors.glass)
            .padding(24.pt),
        verticalArrangement = Arrangement.spacedBy(8.pt),
    ) {
        Text(title, fontSize = TvFont.headline.ptSp * 0.8f, fontWeight = FontWeight.SemiBold, color = FColors.highlight, modifier = Modifier.padding(bottom = 4.pt))
        // Focus stays in the menu until Back closes it.
        Column(
            Modifier.heightIn(max = 520.pt).verticalScroll(rememberScrollState())
                .focusProperties { onExit = { cancelFocusChange() } }.focusGroup(),
            verticalArrangement = Arrangement.spacedBy(4.pt),
        ) {
            content()
        }
    }
}

@Composable
private fun PopupRow(label: String, selected: Boolean, modifier: Modifier = Modifier, onClick: () -> Unit) {
    FocusBox(onClick = onClick, modifier = modifier.fillMaxWidth(), focusedScale = 1.03f) { focused ->
        Row(
            Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(12.pt))
                .background(if (focused) Color.White else FColors.panel)
                .padding(horizontal = 20.pt, vertical = 14.pt),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            val tint = if (focused) Color.Black else Color.White
            Text(label, fontSize = TvFont.body.ptSp, color = tint, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
            if (selected) Symbol("checkmark", 28.pt, tint)
        }
    }
}

@Composable
private fun PopupDivider() = Box(Modifier.padding(vertical = 6.pt).fillMaxWidth().height(1.pt).background(Color.White.copy(alpha = 0.15f)))

private fun timeString(seconds: Double): String {
    if (!seconds.isFinite() || seconds < 0) return "0:00"
    val t = seconds.toInt()
    val h = t / 3600
    val m = t % 3600 / 60
    val s = t % 60
    return if (h > 0) String.format(Locale.US, "%d:%02d:%02d", h, m, s) else String.format(Locale.US, "%d:%02d", m, s)
}

/** Codec, resolution, decoder, dropped frames and bandwidth, when enabled in Options. */
@OptIn(UnstableApi::class)
@Composable
private fun StatsOverlay(controller: PlayerController, modifier: Modifier) {
    var text by remember { mutableStateOf("") }
    LaunchedEffect(controller) {
        val player = controller.player
        val stats = controller.stats
        while (true) {
            val f = stats.format
            val counters = player.videoDecoderCounters
            val hdr = when (f?.colorInfo?.colorTransfer) { C.COLOR_TRANSFER_ST2084 -> " HDR10"; C.COLOR_TRANSFER_HLG -> " HLG"; else -> "" }
            text = buildString {
                appendLine(stats.plan)
                if (f != null) appendLine("${f.codecs ?: f.sampleMimeType} ${f.width}×${f.height} @${"%.0f".format(f.frameRate)}fps$hdr ${f.bitrate / 1000} kbps")
                appendLine("decoder ${stats.decoder}")
                appendLine("dropped ${stats.dropped} / rendered ${counters?.renderedOutputBufferCount ?: 0}")
                append("buffer ${player.totalBufferedDuration / 1000}s · net ${stats.bandwidth / 1_000_000} Mbps")
            }
            delay(1000)
        }
    }
    Text(
        text,
        modifier = modifier.clip(RoundedCornerShape(12.pt)).background(Color.Black.copy(alpha = 0.6f)).padding(18.pt),
        color = Color.White, fontSize = 20.ptSp, fontFamily = FontFamily.Monospace, lineHeight = 27.ptSp,
    )
}

// endregion
