package com.futube.app.data

import java.net.URI
import java.net.URLDecoder

/**
 * Pulls a YouTube video id out of whatever the user pasted: a watch URL with tracking junk, a
 * youtu.be short link, a Shorts link, a link from an Invidious instance, or just the bare id.
 */
object YouTubeLink {
    private val idChars = Regex("^[A-Za-z0-9_-]{11}$")
    private val idBearingPaths = setOf("shorts", "embed", "live", "v", "watch")

    fun isValidId(s: String) = idChars.matches(s)

    fun videoId(text: String): String? {
        val trimmed = text.trim()
        if (trimmed.isEmpty()) return null
        if (isValidId(trimmed)) return trimmed
        val uri = parse(trimmed) ?: return null
        val query = queryItems(uri)
        query["v"]?.takeIf(::isValidId)?.let { return it }
        val segments = uri.path.orEmpty().split("/").filter { it.isNotEmpty() }
        if (uri.host.orEmpty().endsWith("youtu.be")) segments.firstOrNull()?.takeIf(::isValidId)?.let { return it }
        segments.forEachIndexed { i, s ->
            if (s.lowercase() in idBearingPaths) segments.getOrNull(i + 1)?.takeIf(::isValidId)?.let { return it }
        }
        // Last resort: some share links bury the id in a redirect parameter.
        return query.values.firstOrNull(::isValidId)
    }

    /** Optional start offset, from `?t=90`, `?t=1m30s` or `?start=90`. */
    fun startSeconds(text: String): Int? {
        val uri = parse(text.trim()) ?: return null
        val items = queryItems(uri)
        val raw = items["t"] ?: items["start"] ?: return null
        raw.toIntOrNull()?.let { return it }
        var total = 0
        var digits = ""
        for (c in raw.lowercase()) {
            if (c.isDigit()) { digits += c; continue }
            val value = digits.toIntOrNull() ?: 0
            when (c) { 'h' -> total += value * 3600; 'm' -> total += value * 60; 's' -> total += value }
            digits = ""
        }
        digits.toIntOrNull()?.let { total += it }
        return total.takeIf { it > 0 }
    }

    private fun parse(text: String): URI? =
        runCatching { URI(if (text.contains("://")) text else "https://$text") }.getOrNull()

    private fun queryItems(uri: URI): Map<String, String> =
        uri.rawQuery.orEmpty().split("&").mapNotNull { pair ->
            val parts = pair.split("=", limit = 2)
            if (parts.size == 2) parts[0] to runCatching { URLDecoder.decode(parts[1], "UTF-8") }.getOrDefault(parts[1]) else null
        }.toMap()
}

/** Recognises a magnet link, or a bare info hash, in pasted text. */
object MagnetLink {
    private fun isInfoHash(s: String) = (s.length == 40 || s.length == 64) && s.all { it.isDigit() || it.lowercaseChar() in 'a'..'f' }

    fun magnet(text: String): String? {
        val trimmed = text.trim()
        if (trimmed.lowercase().startsWith("magnet:?")) return trimmed
        if (isInfoHash(trimmed)) return "magnet:?xt=urn:btih:$trimmed"
        return null
    }
}
