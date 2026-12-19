package com.futube.app.player

import com.futube.app.data.CodecFamily
import com.futube.app.data.StreamFormat
import com.futube.app.data.VideoDetails

/** What the device can decode for one codec family. Filled in by [DeviceCapsProbe]. */
data class CodecSupport(
    val decoderName: String? = null,
    val hardware: Boolean = false,
    /** Tallest 16:9 picture the decoder accepts at any frame rate. 0 = no decoder. */
    val maxHeight: Int = 0,
    /** Tallest 16:9 picture the decoder accepts at 60fps. */
    val maxHeightAt60: Int = 0,
    /** 10-bit HDR10 profile (VP9 Profile 2 HDR / AV1 Main10 HDR10). */
    val hdr10: Boolean = false,
) {
    /** Software VP9/AV1 can't keep up on a TV SoC; H.264 is always worth trying. */
    fun usable(family: CodecFamily) = maxHeight > 0 && (hardware || family == CodecFamily.H264)

    fun fits(f: StreamFormat): Boolean {
        val h = f.qualityHeight ?: f.height ?: return false
        return h <= if ((f.fps ?: 30) > 30) maxHeightAt60 else maxHeight
    }
}

data class DeviceCaps(
    val av1: CodecSupport = CodecSupport(),
    val vp9: CodecSupport = CodecSupport(),
    val h264: CodecSupport = CodecSupport(),
    /** Only used to judge torrent releases; YouTube never serves HEVC. */
    val hevc: CodecSupport = CodecSupport(),
    val displayHdr10: Boolean = false,
    /** Physical panel height in pixels (2160 on a 4K TV). */
    val displayHeight: Int = 1080,
    val summary: List<String> = emptyList(),
) {
    fun support(family: CodecFamily) = when (family) {
        CodecFamily.AV1 -> av1
        CodecFamily.VP9 -> vp9
        CodecFamily.H264 -> h264
        else -> CodecSupport()
    }
}

/** One entry in the player's Quality menu. */
data class QualityOption(val label: String, val itag: String, val family: CodecFamily, val hdr: Boolean, val height: Int) {
    companion object {
        fun label(f: StreamFormat): String = buildString {
            append(f.displayHeight).append('p')
            f.fps?.takeIf { it >= 50 }?.let { append(it) }
            append(" · ").append(f.family.label)
            if (f.isHdr) append(" HDR")
        }
    }
}

enum class CodecPreference(val label: String) { AUTO("Auto"), AV1("AV1"), VP9("VP9"), H264("H.264") }

/** How a video will be played, and why — shown in the stats overlay. */
sealed interface PlaybackPlan {
    val description: String

    /** A DASH manifest written by us from `adaptiveFormats`. */
    data class Dash(
        val manifestXml: String,
        val family: CodecFamily,
        val hdr: Boolean,
        val maxHeight: Int,
        override val description: String,
    ) : PlaybackPlan

    data class Hls(val url: String, override val description: String = "HLS (live)") : PlaybackPlan
    data class Progressive(val url: String, override val description: String) : PlaybackPlan
    data class ServerDash(val url: String, override val description: String = "Server DASH manifest") : PlaybackPlan
    data class Unplayable(override val description: String) : PlaybackPlan
}

/**
 * Chooses the streams to play and writes the DASH manifest for them.
 *
 * Exactly one video codec family goes into the manifest. ExoPlayer can't switch codecs
 * mid-stream, and left to itself its track selector doesn't reliably prefer AV1 over H.264 — so
 * the choice is made here, deterministically, from what the decoder actually supports.
 */
object StreamPlanner {

    fun plan(
        details: VideoDetails,
        caps: DeviceCaps,
        preference: CodecPreference,
        hdrAllowed: Boolean,
        maxHeightSetting: Int,
        fixed: QualityOption? = null,
    ): PlaybackPlan {
        if (details.video.isLive) {
            details.hlsUrl?.let { return PlaybackPlan.Hls(it) }
        }

        fixed?.let { option -> planFixed(details, option)?.let { return it } }
        val dash = planDash(details, caps, preference, hdrAllowed, maxHeightSetting)
        if (dash != null) return dash

        details.progressive.maxByOrNull { it.height ?: 0 }?.let {
            return PlaybackPlan.Progressive(it.url, "Progressive ${it.height ?: "?"}p (no indexed DASH streams)")
        }
        details.dashUrl?.let { return PlaybackPlan.ServerDash(stripQuery(it)) }
        details.hlsUrl?.let { return PlaybackPlan.Hls(it, "HLS") }
        return PlaybackPlan.Unplayable("No playable streams")
    }

    fun planDash(
        details: VideoDetails,
        caps: DeviceCaps,
        preference: CodecPreference,
        hdrAllowed: Boolean,
        maxHeightSetting: Int,
    ): PlaybackPlan.Dash? {
        val cap = if (maxHeightSetting <= 0) Int.MAX_VALUE else maxHeightSetting
        val video = details.formats.filter { it.isVideo && it.hasIndex && (it.qualityHeight ?: it.height ?: 0) <= cap }
        val audio = details.formats.filter { it.isAudio && it.hasIndex && it.family == CodecFamily.AAC && !it.audioIsDrc }
            .ifEmpty { details.formats.filter { it.isAudio && it.hasIndex && it.family == CodecFamily.AAC } }
        if (video.isEmpty() || audio.isEmpty()) return null

        val useHdr = hdrAllowed && caps.displayHdr10
        val families = when (preference) {
            CodecPreference.AUTO, CodecPreference.AV1 -> listOf(CodecFamily.AV1, CodecFamily.VP9, CodecFamily.H264)
            CodecPreference.VP9 -> listOf(CodecFamily.VP9, CodecFamily.AV1, CodecFamily.H264)
            CodecPreference.H264 -> listOf(CodecFamily.H264, CodecFamily.VP9, CodecFamily.AV1)
        }

        // Every (family, HDR) group this device can decode, in preference order.
        data class Group(val family: CodecFamily, val hdr: Boolean, val formats: List<StreamFormat>) {
            val top get() = formats.maxOf { it.qualityHeight ?: it.height ?: 0 }
        }
        val groups = families.flatMap { family ->
            val support = caps.support(family)
            if (!support.usable(family)) return@flatMap emptyList()
            listOf(true, false).mapNotNull { hdr ->
                if (hdr && (!useHdr || !support.hdr10)) return@mapNotNull null
                val fs = video.filter { it.family == family && it.isHdr == hdr && support.fits(it) }
                if (fs.isEmpty()) null else Group(family, hdr, fs)
            }
        }
        if (groups.isEmpty()) return null

        // Auto: resolution first (a 4K VP9 beats a 1080p H.264), then codec/HDR order.
        // An explicit preference: that codec if it plays at all.
        val chosen = if (preference == CodecPreference.AUTO) {
            val best = groups.maxOf { it.top }
            groups.first { it.top == best }
        } else groups.first()

        val reps = onePerHeight(chosen.formats)
        val xml = DashManifestWriter.write(
            durationSeconds = details.video.lengthSeconds,
            video = reps,
            audio = audio,
        )
        val top = reps.maxOf { it.qualityHeight ?: it.height ?: 0 }
        val label = buildString {
            append("DASH ").append(chosen.family.label)
            if (chosen.hdr) append(" HDR")
            append(" ≤").append(top).append("p · ").append(reps.size).append(" reps")
        }
        return PlaybackPlan.Dash(xml, chosen.family, chosen.hdr, top, label)
    }

    /** Audio for the manifest: AAC (every TV decodes it), without YouTube's DRC duplicates. */
    private fun audioFormats(details: VideoDetails): List<StreamFormat> =
        details.formats.filter { it.isAudio && it.hasIndex && it.family == CodecFamily.AAC && !it.audioIsDrc }
            .ifEmpty { details.formats.filter { it.isAudio && it.hasIndex && it.family == CodecFamily.AAC } }

    /**
     * Every quality this TV can decode, best first — the Quality menu (tvOS lists the same
     * "1080p60 · VP9" options). Choosing one pins playback to that single stream.
     */
    fun qualityOptions(details: VideoDetails, caps: DeviceCaps, hdrAllowed: Boolean): List<QualityOption> {
        if (details.video.isLive) return emptyList()
        val useHdr = hdrAllowed && caps.displayHdr10
        val rank = listOf(CodecFamily.AV1, CodecFamily.VP9, CodecFamily.H264)
        val seen = HashSet<String>()
        return details.formats
            .filter { f ->
                val support = caps.support(f.family)
                f.isVideo && f.hasIndex && f.family in rank && support.usable(f.family) && support.fits(f) &&
                    (!f.isHdr || (useHdr && support.hdr10))
            }
            .sortedWith(
                compareByDescending<StreamFormat> { it.displayHeight }
                    .thenByDescending { it.fps ?: 0 }
                    .thenByDescending { it.isHdr }
                    .thenBy { rank.indexOf(it.family) }
                    .thenByDescending { it.bitrate },
            )
            .mapNotNull { f ->
                val label = QualityOption.label(f)
                if (seen.add(label)) QualityOption(label, f.itag, f.family, f.isHdr, f.displayHeight) else null
            }
    }

    private fun planFixed(details: VideoDetails, option: QualityOption): PlaybackPlan.Dash? {
        val format = details.formats.firstOrNull { it.itag == option.itag && it.isVideo } ?: return null
        val audio = audioFormats(details)
        if (audio.isEmpty()) return null
        val xml = DashManifestWriter.write(details.video.lengthSeconds, listOf(format), audio)
        return PlaybackPlan.Dash(xml, format.family, format.isHdr, format.displayHeight, "DASH ${option.label} (fixed)")
    }

    /**
     * One representation per height: the highest frame rate, then highest bitrate. YouTube
     * offers 720p30 next to 720p60; keeping both lets ABR flip frame rates mid-video.
     */
    internal fun onePerHeight(formats: List<StreamFormat>): List<StreamFormat> =
        formats.groupBy { it.qualityHeight ?: it.height ?: 0 }
            .map { (_, fs) -> fs.maxWith(compareBy<StreamFormat>({ it.fps ?: 0 }, { it.bitrate })) }
            .sortedByDescending { it.qualityHeight ?: it.height ?: 0 }

    /** The companion's manifest route 500s on any `local=` parameter, so drop the query. */
    private fun stripQuery(url: String) = url.substringBefore("?")
}
