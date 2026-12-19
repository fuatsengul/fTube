package com.futube.app.torrent

import com.futube.app.player.DeviceCaps
import java.time.Year
import java.util.Locale

/** One search result from Prowlarr. */
data class TorrentRelease(
    val id: String,
    val title: String,
    val indexer: String,
    val sizeBytes: Long,
    val seeders: Int,
    val leechers: Int,
    val magnet: String,
    val categoryIds: List<Int> = emptyList(),
) {
    val quality: Quality get() = Quality.of(title)
    val codec: Codec get() = Codec.of(title)

    enum class Quality(val label: String) {
        UHD("2160p"), HD1080("1080p"), HD720("720p"), SD("SD");

        companion object {
            fun of(name: String): Quality {
                val n = name.lowercase()
                return when {
                    "2160p" in n || "4k" in n || "uhd" in n -> UHD
                    "1080" in n -> HD1080
                    "720" in n -> HD720
                    else -> SD
                }
            }
        }
    }

    enum class Codec(val label: String) {
        H264("H.264"), HEVC("HEVC"), AV1("AV1"), MPEG4("MPEG-4"), OTHER("—");

        companion object {
            fun of(name: String): Codec {
                val n = name.lowercase().replace(" ", ".")
                return when {
                    "x265" in n || "h265" in n || "h.265" in n || "hevc" in n -> HEVC
                    "av1" in n -> AV1
                    "x264" in n || "h264" in n || "h.264" in n || "avc" in n -> H264
                    "xvid" in n || "divx" in n -> MPEG4
                    else -> OTHER
                }
            }
        }
    }

    /** Whether this TV decodes the release in hardware (the tvOS check was fixed to the A8). */
    fun playsOn(caps: DeviceCaps?): Boolean = when (codec) {
        Codec.H264, Codec.MPEG4, Codec.OTHER -> true
        Codec.HEVC -> caps == null || caps.hevc.hardware
        Codec.AV1 -> caps == null || caps.av1.hardware
    }

    /** 4K only when both the decoder and the panel can show it. */
    fun exceedsDisplay(caps: DeviceCaps?): Boolean = quality == Quality.UHD && caps != null && caps.displayHeight < 2160

    val sizeText: String get() = formatBytes(sizeBytes)
    val healthText: String get() = "$seeders↑ $leechers↓"
    val isHealthy: Boolean get() = seeders >= 3
}

/** A file inside a torrent, as TorrServer lists it. */
data class TorrentFile(val id: Int, val path: String, val lengthBytes: Long) {
    val name: String get() = path.substringAfterLast('/')
    val isVideo: Boolean get() = path.substringAfterLast('.', "").lowercase() in videoExtensions
    /** Samples ride along in many releases and would otherwise win "largest video file". */
    val looksLikeSample: Boolean get() = "sample" in name.lowercase() || lengthBytes < 50L * 1024 * 1024

    companion object {
        private val videoExtensions = setOf("mkv", "mp4", "avi", "m4v", "mov", "ts", "webm", "wmv", "flv", "mpg", "mpeg")
    }
}

fun formatBytes(bytes: Long): String {
    val units = listOf("bytes", "KB", "MB", "GB", "TB")
    var value = bytes.toDouble()
    var unit = 0
    while (value >= 1000 && unit < units.lastIndex) { value /= 1000; unit++ }
    return if (unit == 0) "$bytes bytes" else String.format(Locale.US, if (value >= 100) "%.0f %s" else "%.1f %s", value, units[unit])
}

/** Turns scene release names into something a person would call the film. */
object ReleaseName {
    private val technicalTokens = setOf(
        "1080p", "720p", "2160p", "480p", "360p", "4k", "uhd", "hd",
        "bluray", "blu-ray", "brrip", "bdrip", "bdremux", "remux", "web", "webrip",
        "web-dl", "webdl", "hdtv", "dvdrip", "dvdscr", "cam", "ts", "telesync",
        "x264", "x265", "h264", "h265", "h", "hevc", "avc", "xvid", "divx", "av1",
        "aac", "ac3", "eac3", "dts", "dd", "ddp", "ddp5", "dd5", "truehd", "atmos", "flac",
        "10bit", "8bit", "hdr", "hdr10", "dv", "sdr", "proper", "repack", "extended",
        "internal", "limited", "unrated", "multi", "dual", "dubbed", "subbed",
    )
    private val resolutionLike = Regex("^\\d{3,4}[pi]$")

    fun display(raw: String, maxWords: Int = 9): String {
        val spaced = raw.replace('.', ' ').replace('_', ' ').replace('+', ' ')
        val kept = mutableListOf<String>()
        for (word in spaced.split(' ').filter { it.isNotEmpty() }) {
            val bare = word.trim('[', ']', '(', ')', '{', '}', '-').lowercase()
            if (bare.isEmpty()) continue
            if (bare in technicalTokens || resolutionLike.matches(bare)) break
            kept += word
            if (kept.size >= maxWords) break
        }
        val cleaned = kept.joinToString(" ").trim(' ', '-')
        return cleaned.ifEmpty { raw }
    }

    fun titleAndYear(raw: String): Pair<String, Int?> {
        val cleaned = display(raw)
        val words = cleaned.split(' ')
        val thisYear = Year.now().value
        for (index in words.indices.reversed()) {
            val year = words[index].trim('(', ')', '[', ']').toIntOrNull() ?: continue
            if (year in 1900..thisYear + 1) {
                val remaining = words.subList(0, index).toMutableList()
                while (remaining.lastOrNull()?.toIntOrNull() == year) remaining.removeAt(remaining.lastIndex)
                val title = remaining.joinToString(" ")
                return (title.ifEmpty { cleaned }) to year
            }
        }
        return cleaned to null
    }

    /** The release group ("…-GRP.mkv" → "GRP"), if the name ends in one. */
    fun group(raw: String): String? {
        val name = raw.substringBeforeLast('.', raw).let { if (raw.substringAfterLast('.', "").length in 2..4) it else raw }
        val dash = name.lastIndexOf('-')
        if (dash < 0) return null
        val candidate = name.substring(dash + 1).trim()
        return candidate.takeIf { it.isNotEmpty() && it.length <= 20 && ' ' !in it }
    }
}
