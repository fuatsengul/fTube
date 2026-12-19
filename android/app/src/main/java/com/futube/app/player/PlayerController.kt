package com.futube.app.player

import android.content.Context
import android.media.AudioManager
import android.net.Uri
import androidx.annotation.OptIn
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.DecoderReuseEvaluation
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.trackselection.DefaultTrackSelector
import androidx.media3.exoplayer.upstream.DefaultBandwidthMeter
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.File
import java.io.IOException
import java.util.Locale

/** A subtitle file played alongside the video: a YouTube caption, or one from OpenSubtitles. */
data class ExternalSub(val id: String, val label: String, val language: String, val uri: String, val mimeType: String) {
    @OptIn(UnstableApi::class)
    fun config(): MediaItem.SubtitleConfiguration =
        MediaItem.SubtitleConfiguration.Builder(Uri.parse(uri))
            .setId(id)
            .setMimeType(mimeType)
            .setLanguage(language.ifEmpty { null })
            .setLabel(label)
            .build()

    companion object {
        const val PREFIX = "ext:"
        fun mimeFor(path: String) = if (path.substringBefore('?').lowercase().endsWith(".vtt")) MimeTypes.TEXT_VTT else MimeTypes.APPLICATION_SUBRIP
    }
}

/** One selectable audio or subtitle track the player has found. */
data class TrackChoice(
    val key: String,
    val label: String,
    val language: String?,
    val selected: Boolean,
    /** Audio: the codec's short name ("ac3") and channel count, for the web page's remote. */
    val codec: String? = null,
    val channels: Int = 0,
    val forced: Boolean = false,
)

/**
 * The ExoPlayer behind both players, with what mpv gave the tvOS app for free: switching
 * subtitle files without losing the place, and choosing audio or subtitle tracks by name.
 */
@OptIn(UnstableApi::class)
class PlayerController(context: Context, private val http: OkHttpClient) {
    private val audioManager = context.getSystemService(AudioManager::class.java)
    val stats = PlaybackStats()
    val player: ExoPlayer
    private var base: MediaItem? = null
    var externalSubs: List<ExternalSub> = emptyList(); private set
    /** A text track to select as soon as it appears, after a reload. */
    private var pendingText: String? = null
    var tracks by mutableStateOf(Tracks.EMPTY); private set

    init {
        val dataSource = DefaultDataSource.Factory(context, OkHttpDataSource.Factory(http))
        val trackSelector = DefaultTrackSelector(context).apply {
            setParameters(
                buildUponParameters()
                    // Original audio first; dubs are offered in the Audio menu.
                    .setPreferredAudioRoleFlags(C.ROLE_FLAG_MAIN)
                    // Subtitles start off, as on tvOS; they're chosen in the menu.
                    .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true),
            )
        }
        // Start high: on a home connection to YouTube's CDN the default 1 Mbps guess means
        // ~15 s of 480p before ABR climbs. Too optimistic costs one quick step down instead.
        val bandwidthMeter = DefaultBandwidthMeter.Builder(context).setInitialBitrateEstimate(25_000_000).build()
        player = ExoPlayer.Builder(context)
            .setBandwidthMeter(bandwidthMeter)
            .setMediaSourceFactory(DefaultMediaSourceFactory(dataSource))
            .setTrackSelector(trackSelector)
            .build()
            .apply {
                videoChangeFrameRateStrategy = C.VIDEO_CHANGE_FRAME_RATE_STRATEGY_ONLY_IF_SEAMLESS
                addAnalyticsListener(stats)
                addListener(object : Player.Listener {
                    override fun onTracksChanged(t: Tracks) {
                        tracks = t
                        pendingText?.let { if (selectText(it)) pendingText = null }
                    }
                })
            }
    }

    fun load(item: MediaItem, subs: List<ExternalSub>, startMs: Long) {
        base = item
        externalSubs = subs
        player.setMediaItem(compose(), startMs)
        player.prepare()
        player.playWhenReady = true
    }

    /** A different manifest (a fixed quality), keeping the place and the subtitles. */
    fun replaceBase(item: MediaItem) {
        base = item
        reload(keepText = true)
    }

    /** Adds (or replaces) a subtitle file and turns it on. */
    fun putExternal(sub: ExternalSub, replacing: String? = null) {
        externalSubs = externalSubs.filter { it.id != sub.id && it.id != replacing } + sub
        pendingText = sub.id
        reload(keepText = false)
    }

    private fun reload(keepText: Boolean) {
        if (keepText) pendingText = pendingText ?: currentTextKey()
        val position = player.currentPosition
        val play = player.playWhenReady
        player.setMediaItem(compose(), position)
        player.prepare()
        player.playWhenReady = play
    }

    private fun compose(): MediaItem =
        requireNotNull(base).buildUpon().setSubtitleConfigurations(externalSubs.map { it.config() }).build()

    // region Tracks

    /** A side-loaded file's own id, else the track's place. Media3 prefixes side-loaded ids with
     *  their source ("1:ext:…"), so a plain startsWith never matched and nothing was turned on. */
    private fun key(f: Format, group: Int, index: Int): String {
        val id = f.id ?: return "t$group:$index"
        val at = id.indexOf(ExternalSub.PREFIX)
        return if (at >= 0) id.substring(at) else "t$group:$index"
    }

    val textChoices: List<TrackChoice>
        get() = tracks.groups.withIndex().filter { it.value.type == C.TRACK_TYPE_TEXT }.flatMap { (g, group) ->
            (0 until group.length).filter { group.isTrackSupported(it) }.map { i ->
                val f = group.getTrackFormat(i)
                TrackChoice(key(f, g, i), trackName(f, i), f.language, group.isTrackSelected(i),
                    forced = f.selectionFlags and C.SELECTION_FLAG_FORCED != 0)
            }
        }

    /** Audio by group: each language is a group, whose bitrates ABR switches between. */
    val audioChoices: List<TrackChoice>
        get() = tracks.groups.withIndex().filter { it.value.type == C.TRACK_TYPE_AUDIO && it.value.isSupported }.map { (g, group) ->
            val f = group.getTrackFormat(0)
            TrackChoice("a$g", trackName(f, g), f.language, group.isSelected, codecName(f.sampleMimeType),
                f.channelCount.takeIf { it != Format.NO_VALUE } ?: 0)
        }

    fun currentTextKey(): String? = textChoices.firstOrNull { it.selected }?.key

    /** The file's own tracks of a type in file order, as menu keys: unplayable ones too, and
     *  side-loaded files left out, so the numbering matches mpv's and the web page's. */
    private fun ownKeys(type: Int): List<String> =
        tracks.groups.withIndex().filter { it.value.type == type }.flatMap { (g, group) ->
            if (type == C.TRACK_TYPE_AUDIO) listOf("a$g") else (0 until group.length).map { key(group.getTrackFormat(it), g, it) }
        }.filter { !it.startsWith(ExternalSub.PREFIX) }

    fun audioOrdinal(key: String): Int? = ownKeys(C.TRACK_TYPE_AUDIO).indexOf(key).takeIf { it >= 0 }
    fun audioKeyAt(n: Int): String? = ownKeys(C.TRACK_TYPE_AUDIO).getOrNull(n)
    fun textOrdinal(key: String): Int? = ownKeys(C.TRACK_TYPE_TEXT).indexOf(key).takeIf { it >= 0 }
    fun textKeyAt(n: Int): String? = ownKeys(C.TRACK_TYPE_TEXT).getOrNull(n)

    fun selectText(key: String?): Boolean {
        val params = player.trackSelectionParameters.buildUpon()
        if (key == null) {
            pendingText = null
            player.trackSelectionParameters = params.clearOverridesOfType(C.TRACK_TYPE_TEXT).setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true).build()
            return true
        }
        for ((g, group) in tracks.groups.withIndex()) {
            if (group.type != C.TRACK_TYPE_TEXT) continue
            for (i in 0 until group.length) {
                if (key(group.getTrackFormat(i), g, i) == key) {
                    player.trackSelectionParameters = params
                        .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false)
                        .setOverrideForType(TrackSelectionOverride(group.mediaTrackGroup, i))
                        .build()
                    return true
                }
            }
        }
        // Not there yet (a file still loading): select it when it appears.
        pendingText = key
        return false
    }

    fun selectAudio(key: String) {
        val g = key.removePrefix("a").toIntOrNull() ?: return
        val group = tracks.groups.getOrNull(g) ?: return
        player.trackSelectionParameters = player.trackSelectionParameters.buildUpon()
            .setOverrideForType(TrackSelectionOverride(group.mediaTrackGroup, (0 until group.length).toList()))
            .build()
    }

    // endregion

    fun release() = player.release()

    // region Volume and what's on screen, for the web page's remote

    /** The TV's own volume (0–100) and whether it's muted: the system's media volume, or the
     *  player's where the system's is fixed (an HDMI box whose TV keeps its own). */
    fun volume(): Pair<Double, Boolean> {
        val am = audioManager
        if (am == null || am.isVolumeFixed) return (player.volume * 100.0) to (player.volume == 0f)
        val max = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
        val v = am.getStreamVolume(AudioManager.STREAM_MUSIC) * 100.0 / max
        return Math.round(v).toDouble() to am.isStreamMute(AudioManager.STREAM_MUSIC)
    }

    /** Sets either or both, showing the TV's own volume bar so whoever's watching sees it. */
    fun setVolume(volume: Double?, muted: Boolean?) {
        val am = audioManager
        if (am == null || am.isVolumeFixed) {
            volume?.let { player.volume = (it / 100.0).toFloat().coerceIn(0f, 1f) }
            if (muted == true) player.volume = 0f
            if (muted == false && player.volume == 0f) player.volume = 1f
            return
        }
        runCatching {
            if (volume != null) {
                val max = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                am.setStreamVolume(AudioManager.STREAM_MUSIC, Math.round(volume.coerceIn(0.0, 100.0) / 100.0 * max).toInt(), AudioManager.FLAG_SHOW_UI)
            }
            if (muted != null) {
                am.adjustStreamVolume(AudioManager.STREAM_MUSIC, if (muted) AudioManager.ADJUST_MUTE else AudioManager.ADJUST_UNMUTE, AudioManager.FLAG_SHOW_UI)
            }
        }
    }

    /** {width, height, codec, fps, hdr, audio}: what's playing, as the remote shows it. */
    @OptIn(UnstableApi::class)
    fun streamInfo(): JsonObject = buildJsonObject {
        val v = player.videoFormat ?: stats.format
        if (v != null) {
            if (v.width > 0 && v.height > 0) { put("width", v.width); put("height", v.height) }
            displayCodec(v.sampleMimeType)?.let { put("codec", it) }
            if (v.frameRate > 0) put("fps", Math.round(v.frameRate * 1000.0) / 1000.0)
            when {
                v.sampleMimeType == MimeTypes.VIDEO_DOLBY_VISION -> "Dolby Vision"
                v.colorInfo?.colorTransfer == C.COLOR_TRANSFER_ST2084 -> "HDR10"
                v.colorInfo?.colorTransfer == C.COLOR_TRANSFER_HLG -> "HLG"
                else -> null
            }?.let { put("hdr", it) }
        }
        player.audioFormat?.let { a ->
            val layout = when (a.channelCount) { 1 -> "mono"; 2 -> "stereo"; 6 -> "5.1"; 8 -> "7.1"; else -> a.channelCount.takeIf { it > 0 }?.let { "$it ch" } }
            listOfNotNull(displayCodec(a.sampleMimeType), layout).joinToString(" ").takeIf { it.isNotEmpty() }?.let { put("audio", it) }
        }
    }

    // endregion

    companion object {
        /** "ac3" from "audio/ac3": what the web page's remote shows next to an audio track. */
        fun codecName(mime: String?): String? = when (val m = mime?.substringAfter('/')) {
            null, "" -> null
            "mp4a-latm" -> "aac"
            "mpeg" -> "mp3"
            "vnd.dts", "vnd.dts.hd" -> "dts"
            "true-hd" -> "truehd"
            else -> m
        }

        /** "HEVC" from "video/hevc", "E-AC-3" from "audio/eac3". */
        fun displayCodec(mime: String?): String? = when (val c = codecName(mime)) {
            null -> null
            "hevc" -> "HEVC"; "avc" -> "H.264"; "av01" -> "AV1"; "x-vnd.on2.vp9" -> "VP9"; "dolby-vision" -> "HEVC"
            "eac3", "eac3-joc" -> "E-AC-3"; "ac3" -> "AC-3"; "aac" -> "AAC"; "dts" -> "DTS"; "truehd" -> "TrueHD"
            "opus" -> "Opus"; "flac" -> "FLAC"; "mp3" -> "MP3"; "vorbis" -> "Vorbis"; "raw" -> "PCM"
            else -> c.uppercase(Locale.ROOT)
        }

        /** "English — SDH", from a track's language and label. */
        fun trackName(f: Format, fallback: Int): String {
            val parts = mutableListOf<String>()
            f.language?.takeIf { it.isNotEmpty() && it != "und" }?.let { code ->
                val name = Locale.forLanguageTag(code).getDisplayLanguage(Locale.ENGLISH)
                parts += if (name.isNullOrEmpty() || name == code) code.uppercase() else name.replaceFirstChar { it.titlecase(Locale.ENGLISH) }
            }
            f.label?.takeIf { it.isNotEmpty() && it !in parts }?.let { parts += it }
            if (parts.isEmpty()) parts += "Track ${fallback + 1}"
            return parts.joinToString(" — ")
        }
    }
}

/**
 * Subtitle timing. ExoPlayer has no subtitle delay, so a shifted copy of the file is written and
 * played instead — the same effect as mpv's `sub-delay` for any external subtitle.
 */
object SubtitleShift {
    private val time = Regex("""(?:(\d+):)?(\d{2}):(\d{2})([.,])(\d{3})""")

    fun shift(text: String, seconds: Double): String = text.lineSequence().joinToString("\n") { line ->
        if (!line.contains("-->")) line
        else time.replace(line) { m ->
            val (h, mm, ss, sep, ms) = m.destructured
            val total = (h.ifEmpty { "0" }.toLong() * 3600 + mm.toLong() * 60 + ss.toLong()) * 1000 + ms.toLong()
            val shifted = (total + (seconds * 1000).toLong()).coerceAtLeast(0)
            String.format(
                Locale.US, "%02d:%02d:%02d%s%03d",
                shifted / 3_600_000, shifted / 60_000 % 60, shifted / 1000 % 60, sep, shifted % 1000,
            )
        }
    }

    /** Writes [source] (a URL or a file) shifted by [seconds], returning the new file. */
    suspend fun write(http: OkHttpClient, source: String, seconds: Double, cacheDir: File, name: String): File = withContext(Dispatchers.IO) {
        val text = if (source.startsWith("http")) {
            http.newCall(Request.Builder().url(source).build()).execute().use {
                if (!it.isSuccessful) throw IOException("HTTP ${it.code}")
                it.body.string()
            }
        } else {
            File(Uri.parse(source).path ?: source).readText()
        }
        val ext = if (text.trimStart().startsWith("WEBVTT")) "vtt" else "srt"
        File(cacheDir, "ftube-shift-$name.$ext").apply { writeText(shift(text, seconds)) }
    }
}

/** What the decoder is actually doing, for the statistics overlay. */
@OptIn(UnstableApi::class)
class PlaybackStats : AnalyticsListener {
    var plan: String = ""
    var decoder: String = ""
    var format by mutableStateOf<Format?>(null)
    var dropped: Int = 0
    var bandwidth: Long = 0

    override fun onVideoDecoderInitialized(
        eventTime: AnalyticsListener.EventTime, decoderName: String, initializedTimestampMs: Long, initializationDurationMs: Long,
    ) { decoder = decoderName }

    override fun onVideoInputFormatChanged(eventTime: AnalyticsListener.EventTime, f: Format, e: DecoderReuseEvaluation?) {
        format = f
    }

    override fun onDroppedVideoFrames(eventTime: AnalyticsListener.EventTime, droppedFrames: Int, elapsedMs: Long) {
        dropped += droppedFrames
    }

    override fun onBandwidthEstimate(eventTime: AnalyticsListener.EventTime, totalLoadTimeMs: Int, totalBytesLoaded: Long, bitrateEstimate: Long) {
        bandwidth = bitrateEstimate
    }
}
