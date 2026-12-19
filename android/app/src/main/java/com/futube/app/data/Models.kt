package com.futube.app.data

import com.futube.app.torrent.ReleaseName
import kotlinx.serialization.Serializable
import java.util.Locale

/**
 * A torrent-backed item's identity and playback details. Carried on [Video] so history, saved,
 * resume and the cards work for torrents without a parallel type (tvOS `TorrentRef`).
 */
@Serializable
data class TorrentRef(
    /** The magnet, not just the hash: TorrServer needs it to re-add the torrent after a restart. */
    val magnet: String,
    val infoHash: String,
    val fileIndex: Int,
    val fileName: String,
    val fileSizeBytes: Long,
    /** The subtitle last used with this file, so replaying doesn't spend another download. */
    val subtitleFileId: Int? = null,
    val subtitleLanguage: String? = null,
    /** A subtitle file added on the web page, kept by the sync server under this id. Wins over [subtitleFileId]. */
    val subtitleUpload: String? = null,
    /** Seconds the subtitle is shifted by (positive shows it later), as mpv's sub-delay. */
    val subtitleDelay: Double? = null,
    /** One of the file's own subtitle tracks, counting its subtitle tracks from 0 in file order. */
    val subtitleTrack: Int? = null,
    /** The file's audio track to play, counting its audio tracks from 0 in file order. */
    val audioTrack: Int? = null,
) {
    val hasRememberedSubtitle: Boolean get() = subtitleFileId != null || subtitleUpload != null || subtitleTrack != null

    /** Stable id for the library, distinct from any YouTube video id. */
    val itemId: String get() = "torrent:$infoHash:$fileIndex"
}

/** A YouTube video as surfaced through an Invidious instance, or a torrent-backed item. */
@Serializable
data class Video(
    val id: String,
    val title: String,
    val author: String,
    val authorId: String,
    val lengthSeconds: Int,
    val viewCount: Long? = null,
    val publishedText: String? = null,
    val thumbnailUrl: String? = null,
    /** Decide live-vs-VOD from `liveNow`, never from HLS presence: this server returns an
     *  `hlsUrl` for some on-demand videos too. */
    val isLive: Boolean = false,
    val authorThumbnailUrl: String? = null,
    /** Populated only when fetching full details; kept for recent history (drives Home). */
    val related: List<Video> = emptyList(),
    /** Set for torrent-backed items. Anything that talks to Invidious must check this first —
     *  a torrent's id must never be sent to the YouTube side. */
    val torrent: TorrentRef? = null,
) {
    val isTorrent: Boolean get() = torrent != null

    /** A copy without the related-videos payload, to keep persisted data small. */
    val strippingRelated: Video get() = if (related.isEmpty()) this else copy(related = emptyList())

    val durationText: String
        get() {
            if (lengthSeconds <= 0) return if (isLive) "LIVE" else ""
            val h = lengthSeconds / 3600
            val m = (lengthSeconds % 3600) / 60
            val s = lengthSeconds % 60
            return if (h > 0) String.format(Locale.US, "%d:%02d:%02d", h, m, s)
            else String.format(Locale.US, "%d:%02d", m, s)
        }

    val viewCountText: String?
        get() = viewCount?.takeIf { it > 0 }?.let { abbreviate(it) + " views" }

    /** Published text, ignoring the empty/placeholder values some instances return. */
    val publishedDisplay: String?
        get() = publishedText?.takeIf { it.isNotEmpty() && !it.startsWith("0 second") }

    companion object {
        fun abbreviate(n: Long): String = when {
            n >= 1_000_000_000 -> String.format(Locale.US, "%.1fB", n / 1e9)
            n >= 1_000_000 -> String.format(Locale.US, "%.1fM", n / 1e6)
            n >= 1_000 -> String.format(Locale.US, "%.1fK", n / 1e3)
            else -> n.toString()
        }

        /** Builds a library item for a torrent file. */
        fun forTorrent(ref: TorrentRef, title: String, durationSeconds: Int = 0, thumbnailUrl: String? = null) = Video(
            id = ref.itemId,
            title = title,
            // No channel concept here; the release group is the closest honest equivalent.
            author = ReleaseName.group(ref.fileName) ?: "Torrent",
            authorId = "",
            lengthSeconds = durationSeconds,
            thumbnailUrl = thumbnailUrl,
            torrent = ref,
        )
    }
}

/** Invidious can repeat a video across pages; duplicates confuse focus, so always de-duplicate. */
fun List<Video>.deduplicatedById(): List<Video> {
    val seen = HashSet<String>()
    return filter { seen.add(it.id) }
}

/** A YouTube channel. */
@Serializable
data class Channel(
    val id: String,
    val name: String,
    val thumbnailUrl: String? = null,
    val subCountText: String? = null,
)

/** Codec family of an adaptive stream. */
enum class CodecFamily(val label: String) { AV1("AV1"), VP9("VP9"), H264("H.264"), AAC("AAC"), OPUS("Opus"), OTHER("?") }

/**
 * One adaptive (DASH) stream from `adaptiveFormats`: video-only or audio-only, with the byte
 * ranges of its init segment and index. Those ranges are what let us write our own DASH manifest
 * instead of relying on the server's, which (with Invidious companion) omits VP9 entirely and
 * fails outright when asked to proxy.
 */
data class StreamFormat(
    val itag: String,
    /** Absolute URL, already resolved against the instance for proxied (`local=true`) paths. */
    val url: String,
    /** Container MIME type, e.g. `video/webm`, `audio/mp4`. */
    val mimeType: String,
    /** Codecs string as given by the server, e.g. `vp9`, `vp9.2`, `avc1.64002A`, `av01.0.13M.10…`. */
    val codecs: String,
    val family: CodecFamily,
    val bitrate: Long,
    val initRange: String?,
    val indexRange: String?,
    // Video only
    val width: Int? = null,
    val height: Int? = null,
    /** The YouTube quality label height ("1080p" → 1080). Equals the short side, so it is right
     *  for vertical videos too, unlike [height]. */
    val qualityHeight: Int? = null,
    val fps: Int? = null,
    val isHdr: Boolean = false,
    /** CICP transfer characteristics for HDR streams: 16 = PQ (HDR10), 18 = HLG. */
    val colorTransfer: Int? = null,
    // Audio only
    val audioLanguage: String = "",
    val audioIsOriginal: Boolean = false,
    val audioIsDrc: Boolean = false,
    val audioName: String? = null,
    val audioContentType: String? = null,
    val audioSampleRate: Int? = null,
    val audioChannels: Int? = null,
) {
    val isVideo: Boolean get() = mimeType.startsWith("video/")
    val isAudio: Boolean get() = mimeType.startsWith("audio/")
    val hasIndex: Boolean get() = !initRange.isNullOrEmpty() && !indexRange.isNullOrEmpty()
    val displayHeight: Int get() = qualityHeight ?: height ?: 0
}

/** A combined audio+video progressive stream (typically ≤720p). The last-resort fallback. */
data class ProgressiveStream(val url: String, val height: Int?, val container: String)

data class Caption(val label: String, val languageCode: String, val url: String) {
    val id: String get() = label
}

/** A selectable audio language — YouTube exposes the original plus dubbed/auto-dubbed tracks. */
data class AudioTrack(
    /** The `lang` of the manifest's adaptation set; empty when the server doesn't say. */
    val languageCode: String,
    /** "English (Original)", "German (Auto-dubbed)", … */
    val displayName: String,
    val isOriginal: Boolean,
) {
    companion object {
        /** Human name for a language code, with a suffix describing how it was produced. */
        fun name(languageCode: String, contentType: String?): String {
            val language = if (languageCode.isEmpty()) "Default" else {
                val locale = Locale.forLanguageTag(languageCode)
                locale.getDisplayName(Locale.ENGLISH).takeIf { it.isNotBlank() } ?: languageCode
            }
            return when (contentType) {
                "original" -> "$language (Original)"
                "dubbed-auto" -> "$language (Auto-dubbed)"
                "dubbed" -> "$language (Dubbed)"
                else -> language
            }
        }
    }
}

/** Everything needed to start playback of one video. */
data class VideoDetails(
    val video: Video,
    val formats: List<StreamFormat>,
    val progressive: List<ProgressiveStream>,
    val hlsUrl: String?,
    val dashUrl: String?,
    val captions: List<Caption>,
) {
    /** Audio languages on offer, original first (from the non-DRC AAC streams). */
    val audioTracks: List<AudioTrack>
        get() {
            val aac = formats.filter { it.isAudio && it.family == CodecFamily.AAC && it.hasIndex }
            return aac.groupBy { it.audioLanguage }.map { (lang, fs) ->
                val original = fs.any { it.audioIsOriginal }
                val type = fs.firstNotNullOfOrNull { it.audioContentType } ?: if (original) "original" else null
                AudioTrack(lang, AudioTrack.name(lang, type), original)
            }.sortedByDescending { it.isOriginal }
        }
}

/** A page of channel uploads. */
data class ChannelVideosPage(val videos: List<Video>, val continuation: String?)
