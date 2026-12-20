package com.futube.app.player

import com.futube.app.data.RemoteCommand
import com.futube.app.data.StoreJson
import com.futube.app.data.SyncEngine
import com.futube.app.data.Video
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlin.math.abs

/**
 * Shows the web page what this TV is playing, and takes its remote's buttons.
 *
 * The player says when something starts, how it's going on every tick, and when it ends. That
 * goes on to the sync server straight away for anything a person would notice (a pause, a seek,
 * a new video), and otherwise every 15 seconds: the page moves the position along by itself in
 * between. The buttons come back as `control` commands through the sync engine's command poll.
 * The player's menus go along too — audio, subtitles, quality and the subtitle timing, with
 * what's chosen — straight away whenever they change, and the page's choices come back as
 * `control` commands the player handles as if chosen on the TV. Main thread only.
 */
class TvRemote(private val sync: SyncEngine, private val profileId: () -> String?) {
    /** What to show. [video] is the library's item, so the page can carry on with it elsewhere;
     *  null for a private (incognito) watch, which also hides the title. */
    data class Item(
        val title: String,
        val subtitle: String,
        val thumbnailUrl: String?,
        val video: Video?,
        val isLive: Boolean = false,
    )

    class Controls(
        val play: () -> Unit,
        val pause: () -> Unit,
        val toggle: () -> Unit,
        val seek: (Double) -> Unit,
        val skip: (Double) -> Unit,
        val stop: () -> Unit,
        /** audio, subtitle, quality, delay and volume. */
        val choose: (RemoteCommand) -> Unit = {},
    )

    private class Sent(val at: Long, val position: Double, val duration: Double, val paused: Boolean, val buffering: Boolean)

    private var token: Any? = null
    private var item: Item? = null
    private var controls: Controls? = null
    private var position = 0.0
    private var duration = 0.0
    private var paused = false
    private var buffering = true
    private var lastSent: Sent? = null
    private var tracks: JsonObject? = null
    private var player: JsonObject? = null

    /** A player opened. The token is for [end], so an old player closing late doesn't clear
     *  the one that replaced it. */
    fun begin(item: Item, controls: Controls): Any {
        val t = Any()
        token = t
        this.item = item
        this.controls = controls
        position = 0.0; duration = 0.0; paused = false; buffering = true
        tracks = null
        player = null
        send()
        return t
    }

    /** The player's menus as the page's remote shows them (see PlayerChrome); sent at once when
     *  they change. */
    fun setTracks(value: JsonObject) {
        if (item == null || value == tracks) return
        tracks = value
        send()
    }

    /** The volume and what's on screen ({volume, muted, stream}); sent at once when they change. */
    fun setPlayer(value: JsonObject) {
        if (item == null || value == player) return
        player = value
        send()
    }

    fun update(position: Double, duration: Double, paused: Boolean, buffering: Boolean) {
        if (item == null) return
        this.position = position; this.duration = duration; this.paused = paused; this.buffering = buffering
        val last = lastSent ?: return send()
        val elapsed = (System.currentTimeMillis() - last.at) / 1000.0
        val expected = if (last.paused || last.buffering) last.position else last.position + elapsed
        val noticeable = paused != last.paused || buffering != last.buffering || abs(position - expected) > DRIFT || (last.duration <= 0 && duration > 0)
        if (noticeable || (elapsed >= REFRESH && !paused)) send()
    }

    fun end(token: Any?) {
        if (token == null || token !== this.token) return
        this.token = null
        item = null
        controls = null
        lastSent = null
        tracks = null
        player = null
        sync.reportNowPlaying(null)
    }

    /** A button pressed on the web page. */
    fun handle(cmd: RemoteCommand) {
        val c = controls ?: return
        val seconds = cmd.seconds ?: 0.0
        when (cmd.action) {
            "play" -> c.play()
            "pause" -> c.pause()
            "toggle" -> c.toggle()
            "seek" -> c.seek(maxOf(0.0, seconds))
            "skip" -> c.skip(seconds)
            "stop" -> c.stop()
            "audio", "subtitle", "quality", "delay", "volume" -> c.choose(cmd)
        }
    }

    private fun send() {
        val item = item ?: return
        lastSent = Sent(System.currentTimeMillis(), position, duration, paused, buffering)
        val private = item.video == null
        val playing: JsonObject = buildJsonObject {
            put("title", if (private) "Private video" else item.title)
            put("subtitle", if (private) "" else item.subtitle)
            put("position", position)
            put("duration", duration)
            put("paused", paused)
            put("buffering", buffering)
            put("live", item.isLive)
            if (!private) item.thumbnailUrl?.let { put("thumbnailUrl", it) }
            profileId()?.let { put("profile", JsonPrimitive(it)) }
            item.video?.let { put("video", StoreJson.encodeToJsonElement(Video.serializer(), it.strippingRelated)) }
            tracks?.let { put("tracks", it) }
            player?.forEach { (k, v) -> put(k, v) }
        }
        sync.reportNowPlaying(playing)
    }

    private companion object {
        const val REFRESH = 15.0
        const val DRIFT = 2.5
    }
}
