package com.futube.app.player

import com.futube.app.data.CodecFamily
import com.futube.app.data.StreamFormat

/**
 * Writes an on-demand DASH manifest (`SegmentBase` + byte ranges) for YouTube's adaptive streams.
 *
 * Codec strings are made explicit where the server gives only a family ("vp9", "vp9.2"). ExoPlayer
 * checks the profile and level in a full `vp09.PP.LL.DD…` string against the decoder before
 * choosing a track; a bare "vp9.2" tells it nothing, and a 10-bit HDR stream would then be fed to a
 * decoder that can only do 8-bit.
 */
object DashManifestWriter {

    fun write(durationSeconds: Int, video: List<StreamFormat>, audio: List<StreamFormat>): String = buildString {
        append("""<?xml version="1.0" encoding="UTF-8"?>""").append('\n')
        append("""<MPD xmlns="urn:mpeg:dash:schema:mpd:2011" type="static" profiles="urn:mpeg:dash:profile:isoff-on-demand:2011" minBufferTime="PT1.5S"""")
        if (durationSeconds > 0) append(""" mediaPresentationDuration="PT${durationSeconds}S"""")
        append(">\n<Period>\n")

        var setId = 0
        if (video.isNotEmpty()) {
            val first = video.first()
            append("""<AdaptationSet id="${setId++}" contentType="video" mimeType="${first.mimeType}" subsegmentAlignment="true" startWithSAP="1">""").append('\n')
            if (first.isHdr) {
                // CICP: BT.2020 primaries, PQ or HLG transfer, BT.2020 non-constant matrix.
                append("""<SupplementalProperty schemeIdUri="urn:mpeg:mpegB:cicp:ColourPrimaries" value="9"/>""").append('\n')
                append("""<SupplementalProperty schemeIdUri="urn:mpeg:mpegB:cicp:TransferCharacteristics" value="${first.colorTransfer ?: 16}"/>""").append('\n')
                append("""<SupplementalProperty schemeIdUri="urn:mpeg:mpegB:cicp:MatrixCoefficients" value="9"/>""").append('\n')
            }
            for (f in video) {
                append("""<Representation id="${f.itag}" codecs="${xml(codecsFor(f))}" bandwidth="${f.bitrate}"""")
                f.width?.let { append(""" width="$it"""") }
                f.height?.let { append(""" height="$it"""") }
                f.fps?.let { append(""" frameRate="$it"""") }
                append(">\n")
                segment(f)
                append("</Representation>\n")
            }
            append("</AdaptationSet>\n")
        }

        // One adaptation set per audio language, so the original and each dub are separate tracks.
        val byLanguage = audio.groupBy { it.audioLanguage }
        val singleLanguage = byLanguage.size == 1
        for ((lang, formats) in byLanguage.entries.sortedByDescending { e -> e.value.any { it.audioIsOriginal } }) {
            val first = formats.first()
            append("""<AdaptationSet id="${setId++}" contentType="audio" mimeType="${first.mimeType}" subsegmentAlignment="true" startWithSAP="1"""")
            if (lang.isNotEmpty()) append(""" lang="${xml(lang)}"""")
            append(">\n")
            val main = singleLanguage || formats.any { it.audioIsOriginal }
            append("""<Role schemeIdUri="urn:mpeg:dash:role:2011" value="${if (main) "main" else "dub"}"/>""").append('\n')
            first.audioName?.let { append("<Label>${xml(it)}</Label>\n") }
            for (f in formats.sortedByDescending { it.bitrate }) {
                append("""<Representation id="${xml(f.itag + if (lang.isEmpty()) "" else "-$lang")}" codecs="${xml(f.codecs.ifEmpty { "mp4a.40.2" })}" bandwidth="${f.bitrate}"""")
                f.audioSampleRate?.let { append(""" audioSamplingRate="$it"""") }
                append(">\n")
                f.audioChannels?.let {
                    append("""<AudioChannelConfiguration schemeIdUri="urn:mpeg:dash:23003:3:audio_channel_configuration:2011" value="$it"/>""").append('\n')
                }
                segment(f)
                append("</Representation>\n")
            }
            append("</AdaptationSet>\n")
        }
        append("</Period>\n</MPD>\n")
    }

    private fun StringBuilder.segment(f: StreamFormat) {
        append("<BaseURL>").append(xml(f.url)).append("</BaseURL>\n")
        append("""<SegmentBase indexRange="${f.indexRange}"><Initialization range="${f.initRange}"/></SegmentBase>""").append('\n')
    }

    /** A codecs string ExoPlayer can check against the decoder's profile/level support. */
    internal fun codecsFor(f: StreamFormat): String {
        val c = f.codecs
        return when (f.family) {
            CodecFamily.VP9 -> if (c.startsWith("vp09.")) c else vp9Codecs(f)
            CodecFamily.AV1 -> if (c.startsWith("av01.")) c else av1Codecs(f)
            else -> c
        }
    }

    private fun lumaRate(f: StreamFormat): Long {
        val h = (f.qualityHeight ?: f.height ?: 1080).toLong()
        val w = f.width?.toLong()?.takeIf { f.height != null } ?: (h * 16 / 9)
        val hh = f.height?.toLong() ?: h
        return w * hh * (f.fps ?: 30)
    }

    private fun vp9Codecs(f: StreamFormat): String {
        // VP9 levels by maximum luma sample rate.
        val levels = listOf(
            10 to 829_440L, 11 to 2_764_800L, 20 to 4_608_000L, 21 to 9_216_000L,
            30 to 20_736_000L, 31 to 36_864_000L, 40 to 83_558_400L, 41 to 160_432_128L,
            50 to 311_951_360L, 51 to 588_251_136L, 52 to 1_176_502_272L, 62 to Long.MAX_VALUE,
        )
        val rate = lumaRate(f)
        val level = levels.first { rate <= it.second }.first
        return if (f.isHdr || f.codecs == "vp9.2") "vp09.02.$level.10.01.09.16.09.00"
        else "vp09.00.$level.08"
    }

    private fun av1Codecs(f: StreamFormat): String {
        // AV1 seq_level_idx by maximum luma sample rate (2.0 … 6.0).
        val levels = listOf(
            0 to 5_529_600L, 1 to 10_454_400L, 4 to 24_969_600L, 5 to 39_938_400L,
            8 to 77_856_768L, 9 to 155_713_536L, 12 to 273_715_200L, 13 to 547_430_400L,
            14 to 1_094_860_800L, 16 to Long.MAX_VALUE,
        )
        val rate = lumaRate(f)
        val level = levels.first { rate <= it.second }.first
        val depth = if (f.isHdr) "10" else "08"
        return "av01.0.%02dM.%s".format(level, depth)
    }

    private fun xml(s: String) = s
        .replace("&", "&amp;")
        .replace("<", "&lt;")
        .replace(">", "&gt;")
        .replace("\"", "&quot;")
}
