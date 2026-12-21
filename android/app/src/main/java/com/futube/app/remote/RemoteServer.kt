package com.futube.app.remote

import android.content.Context
import android.net.ConnectivityManager
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.util.Log
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.futube.app.data.MagnetLink
import com.futube.app.data.YouTubeLink
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import java.io.InputStream
import java.net.Inet4Address
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.URLDecoder

/** A request arriving from a phone, laptop or browser extension. */
data class RemotePlayRequest(val kind: Kind, val incognito: Boolean = false) {
    sealed interface Kind {
        data class YouTube(val videoId: String, val startSeconds: Int?) : Kind
        /** A magnet link, streamed through TorrServer rather than Invidious. */
        data class Magnet(val magnet: String, val title: String? = null, val autoPlay: Boolean = false, val fileIndex: Int? = null, val startAt: Double? = null) : Kind
    }
}

/**
 * A tiny HTTP server so you can push a YouTube link to the TV instead of typing a search with the
 * remote (tvOS `RemoteServer`). Open `http://<tv-ip>:8090` on any device on the same network,
 * paste a link, and it plays. The routes match the tvOS app, so the browser extensions work
 * unchanged. It runs while fTube is on screen and, through [ListenerService], while another app is.
 */
class RemoteServer(private val context: Context, private val scope: CoroutineScope) {
    var isRunning by mutableStateOf(false); private set
    /** The address to type into a browser, e.g. `http://192.168.1.42:8090`. */
    var addressText by mutableStateOf<String?>(null); private set
    /** Set when a client asks for something; the app shell observes this and starts playback. */
    var request by mutableStateOf<RemotePlayRequest?>(null)
    /** Called on the main thread after a client set [request], to bring the app to the front. */
    var onRequest: () -> Unit = {}

    /** Kids profiles must never be remote-controllable — that would bypass the allowlist. */
    @Volatile var isAccepting = true
    /** Magnets are only accepted when torrent streaming is configured. */
    @Volatile var acceptsMagnets = false

    private var enabled = false
    private var foreground = false
    private var daemon = false
    private var job: Job? = null
    private var socket: ServerSocket? = null
    private var nsdListener: NsdManager.RegistrationListener? = null
    private val page by lazy { context.assets.open("remote.html").use { it.readBytes() } }

    /** The Options switch, gated on an adult profile. */
    fun setEnabled(on: Boolean) {
        enabled = on
        sync()
    }

    /** The app came on screen / went away. */
    fun setForeground(on: Boolean) {
        foreground = on
        sync()
    }

    /** The background listener started or stopped. */
    fun setDaemon(on: Boolean) {
        daemon = on
        sync()
    }

    private fun sync() {
        if (enabled && (foreground || daemon)) bringUp() else tearDown()
    }

    private fun bringUp() {
        if (job?.isActive == true) return
        job = scope.launch(Dispatchers.IO) {
            while (isActive) {
                try {
                    ServerSocket().use { server ->
                        server.reuseAddress = true
                        server.bind(InetSocketAddress(PORT))
                        socket = server
                        val address = localAddress()?.let { "http://$it:$PORT" }
                        withContext(Dispatchers.Main) { isRunning = true; addressText = address }
                        Log.i(TAG, "listening on $address")
                        register()
                        while (isActive) {
                            val client = server.accept()
                            launch { handle(client) }
                        }
                    }
                } catch (e: Exception) {
                    if (!isActive) break
                    Log.w(TAG, "server failed: ${e.message}")
                    withContext(Dispatchers.Main) { isRunning = false }
                    delay(2000)   // usually the port not yet released; try again
                }
            }
        }
    }

    private fun tearDown() {
        job?.cancel()
        job = null
        runCatching { socket?.close() }
        socket = null
        unregister()
        isRunning = false
        addressText = null
    }

    // region Bonjour-equivalent advertising

    private fun register() {
        val nsd = context.getSystemService(NsdManager::class.java) ?: return
        if (nsdListener != null) return
        val info = NsdServiceInfo().apply { serviceName = "fTube"; serviceType = "_ftube._tcp"; port = PORT }
        val listener = object : NsdManager.RegistrationListener {
            override fun onServiceRegistered(info: NsdServiceInfo) {}
            override fun onRegistrationFailed(info: NsdServiceInfo, code: Int) { Log.w(TAG, "nsd register failed $code") }
            override fun onServiceUnregistered(info: NsdServiceInfo) {}
            override fun onUnregistrationFailed(info: NsdServiceInfo, code: Int) {}
        }
        nsdListener = listener
        runCatching { nsd.registerService(info, NsdManager.PROTOCOL_DNS_SD, listener) }
    }

    private fun unregister() {
        val listener = nsdListener ?: return
        nsdListener = null
        runCatching { context.getSystemService(NsdManager::class.java)?.unregisterService(listener) }
    }

    // endregion

    // region HTTP

    private class HttpRequest(val method: String, val path: String, val body: ByteArray)

    private suspend fun handle(client: Socket) = client.use { socket ->
        socket.soTimeout = 10_000
        val request = runCatching { read(socket.getInputStream()) }.getOrNull() ?: return@use
        val (status, type, body) = route(request)
        val out = socket.getOutputStream()
        val head = buildString {
            append("HTTP/1.1 $status\r\n")
            append("Content-Type: $type\r\n")
            append("Content-Length: ${body.size}\r\n")
            append("Connection: close\r\n")
            // The extensions call in from a page context, so they need CORS.
            append("Access-Control-Allow-Origin: *\r\n")
            append("Access-Control-Allow-Methods: GET, POST, OPTIONS\r\n")
            append("Access-Control-Allow-Headers: Content-Type\r\n")
            append("Access-Control-Allow-Private-Network: true\r\n")
            append("\r\n")
        }
        out.write(head.toByteArray())
        out.write(body)
        out.flush()
    }

    /** Just enough HTTP/1.1 to serve one page and accept one POST. */
    private fun read(input: InputStream): HttpRequest? {
        val buffer = java.io.ByteArrayOutputStream()
        var headerEnd = -1
        val chunk = ByteArray(8192)
        while (headerEnd < 0) {
            val n = input.read(chunk)
            if (n < 0) return null
            buffer.write(chunk, 0, n)
            val bytes = buffer.toByteArray()
            headerEnd = indexOf(bytes, "\r\n\r\n".toByteArray())
            if (buffer.size() > 256 * 1024) return null
        }
        val all = buffer.toByteArray()
        val head = String(all, 0, headerEnd)
        val lines = head.split("\r\n")
        val requestLine = lines.first().split(" ")
        if (requestLine.size < 2) return null
        val length = lines.drop(1).firstNotNullOfOrNull { line ->
            val parts = line.split(":", limit = 2)
            if (parts.size == 2 && parts[0].trim().equals("content-length", true)) parts[1].trim().toIntOrNull() else null
        } ?: 0
        val body = java.io.ByteArrayOutputStream()
        body.write(all, headerEnd + 4, all.size - headerEnd - 4)
        while (body.size() < length) {
            val n = input.read(chunk)
            if (n < 0) break
            body.write(chunk, 0, n)
        }
        return HttpRequest(requestLine[0].uppercase(), requestLine[1], body.toByteArray().copyOf(minOf(length, body.size())))
    }

    private fun indexOf(data: ByteArray, pattern: ByteArray): Int {
        outer@ for (i in 0..data.size - pattern.size) {
            for (j in pattern.indices) if (data[i + j] != pattern[j]) continue@outer
            return i
        }
        return -1
    }

    private suspend fun route(r: HttpRequest): Triple<String, String, ByteArray> {
        val path = r.path.substringBefore("?")
        return when {
            r.method == "OPTIONS" -> Triple("204 No Content", "text/plain", ByteArray(0))
            r.method == "GET" && (path == "/" || path == "/index.html") -> Triple("200 OK", "text/html; charset=utf-8", page)
            r.method == "GET" && path == "/status" ->
                json("200 OK", buildJsonObject { put("app", "fTube"); put("accepting", isAccepting) })
            r.method == "POST" && path == "/play" -> play(r)
            else -> json("404 Not Found", buildJsonObject { put("error", "not found") })
        }
    }

    private suspend fun play(r: HttpRequest): Triple<String, String, ByteArray> {
        if (!isAccepting) return error("403 Forbidden", "fTube is on a kids profile and won't accept links right now.")
        val text = String(r.body)
        // Accept either JSON {"url": "..."} or a plain form body, whichever the client sent.
        val obj = runCatching { Json.parseToJsonElement(text).jsonObject }.getOrNull()
        val raw: String?
        val incognito: Boolean
        if (obj != null) {
            raw = obj.string("url") ?: obj.string("v")
            incognito = (obj["incognito"] as? JsonPrimitive)?.booleanOrNull ?: false
        } else {
            raw = runCatching { URLDecoder.decode(text, "UTF-8") }.getOrDefault(text).takeIf { it.isNotBlank() }
            incognito = false
        }
        raw ?: return error("400 Bad Request", "Nothing to play in that.")

        // A magnet is checked first: its display name can contain something that looks like a
        // video id, and the link type is unambiguous from its scheme.
        MagnetLink.magnet(raw)?.let { magnet ->
            if (!acceptsMagnets) return error("409 Conflict", "Torrent streaming isn't set up in fTube Options.")
            withContext(Dispatchers.Main) { request = RemotePlayRequest(RemotePlayRequest.Kind.Magnet(magnet), incognito); onRequest() }
            return json("200 OK", buildJsonObject { put("ok", true); put("kind", "magnet"); put("incognito", incognito) })
        }
        val id = YouTubeLink.videoId(raw) ?: return error("400 Bad Request", "That isn't a YouTube link or a magnet.")
        val start = YouTubeLink.startSeconds(raw)
        withContext(Dispatchers.Main) { request = RemotePlayRequest(RemotePlayRequest.Kind.YouTube(id, start), incognito); onRequest() }
        // Not even the device log gets the id of a private watch.
        Log.i(TAG, if (incognito) "play (incognito)" else "play $id")
        return json("200 OK", buildJsonObject { put("ok", true); put("kind", "youtube"); put("videoId", id); put("incognito", incognito) })
    }

    private fun JsonObject.string(key: String) = (this[key] as? JsonPrimitive)?.contentOrNull

    private fun error(status: String, message: String) = json(status, buildJsonObject { put("error", message) })

    private fun json(status: String, obj: JsonObject) = Triple(status, "application/json", obj.toString().toByteArray())

    // endregion

    /** The TV's LAN address, so Options can show you what to type. */
    private fun localAddress(): String? {
        val cm = context.getSystemService(ConnectivityManager::class.java) ?: return null
        val props = cm.getLinkProperties(cm.activeNetwork) ?: return null
        return props.linkAddresses.map { it.address }.firstOrNull { it is Inet4Address && !it.isLoopbackAddress }?.hostAddress
    }

    companion object {
        /** Fixed, so the web page and the browser extensions can rely on it. */
        const val PORT = 8090
        private const val TAG = "fTubeRemote"
    }
}
