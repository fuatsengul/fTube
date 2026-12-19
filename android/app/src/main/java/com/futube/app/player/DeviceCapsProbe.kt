package com.futube.app.player

import android.content.Context
import android.hardware.display.DisplayManager
import android.media.MediaCodecInfo
import android.media.MediaCodecInfo.CodecProfileLevel
import android.media.MediaCodecList
import android.os.Build
import android.view.Display
import com.futube.app.data.CodecFamily

/**
 * Asks MediaCodec what this TV can decode. The answer drives [StreamPlanner], and the summary is
 * shown in Options so a new device can be judged from the sofa.
 */
object DeviceCapsProbe {

    private const val MIME_AV1 = "video/av01"
    private const val MIME_VP9 = "video/x-vnd.on2.vp9"
    private const val MIME_H264 = "video/avc"
    private const val MIME_HEVC = "video/hevc"

    fun probe(context: Context): DeviceCaps {
        val decoders = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.filter { !it.isEncoder }
        val av1 = best(decoders, MIME_AV1, CodecProfileLevel.AV1ProfileMain10HDR10)
        val vp9 = best(decoders, MIME_VP9, CodecProfileLevel.VP9Profile2HDR)
        val h264 = best(decoders, MIME_H264, hdrProfile = null)
        val hevc = best(decoders, MIME_HEVC, CodecProfileLevel.HEVCProfileMain10HDR10)
        val display = context.getSystemService(DisplayManager::class.java).getDisplay(Display.DEFAULT_DISPLAY)
        val hdrTypes = hdrTypes(display)
        val displayHdr10 = Display.HdrCapabilities.HDR_TYPE_HDR10 in hdrTypes

        val summary = buildList {
            add("${Build.MANUFACTURER} ${Build.MODEL} · Android ${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT})")
            if (Build.VERSION.SDK_INT >= 31) add("SoC: ${Build.SOC_MANUFACTURER} ${Build.SOC_MODEL}")
            add(line(CodecFamily.AV1, av1))
            add(line(CodecFamily.VP9, vp9))
            add(line(CodecFamily.H264, h264))
            add(line("HEVC", hevc))
            add("Display: " + display.mode.let { "${it.physicalWidth}×${it.physicalHeight} @ ${"%.2f".format(it.refreshRate)} Hz" } +
                " · HDR: " + hdrTypes.joinToString { hdrName(it) }.ifEmpty { "none" })
            add("Modes: " + display.supportedModes
                .map { "${it.physicalHeight}p${"%.0f".format(it.refreshRate)}" }.distinct().joinToString(" "))
        }
        val displayHeight = display.supportedModes.maxOfOrNull { minOf(it.physicalWidth, it.physicalHeight) } ?: 1080
        return DeviceCaps(av1, vp9, h264, hevc, displayHdr10, displayHeight, summary)
    }

    private fun best(decoders: List<MediaCodecInfo>, mime: String, hdrProfile: Int?): CodecSupport =
        decoders.filter { info -> info.supportedTypes.any { it.equals(mime, ignoreCase = true) } }
            .map { info ->
                val caps = info.getCapabilitiesForType(mime)
                val video = caps.videoCapabilities
                val heights = listOf(4320, 2160, 1440, 1080, 720, 480, 360)
                fun fits(h: Int) = video?.isSizeSupported(h * 16 / 9, h) == true
                fun fits60(h: Int) = runCatching { video?.areSizeAndRateSupported(h * 16 / 9, h, 60.0) == true }.getOrDefault(false)
                CodecSupport(
                    decoderName = info.name,
                    hardware = info.isHardwareAccelerated,
                    maxHeight = heights.firstOrNull(::fits) ?: 0,
                    maxHeightAt60 = heights.firstOrNull(::fits60) ?: 0,
                    hdr10 = hdrProfile != null && caps.profileLevels.any { it.profile == hdrProfile },
                )
            }
            .maxWithOrNull(compareBy<CodecSupport>({ it.hardware }, { it.maxHeight }, { it.hdr10 }))
            ?: CodecSupport()

    @Suppress("DEPRECATION")
    private fun hdrTypes(display: Display): List<Int> =
        if (Build.VERSION.SDK_INT >= 34) display.mode.supportedHdrTypes.toList()
        else display.hdrCapabilities?.supportedHdrTypes?.toList().orEmpty()

    private fun hdrName(type: Int) = when (type) {
        Display.HdrCapabilities.HDR_TYPE_DOLBY_VISION -> "Dolby Vision"
        Display.HdrCapabilities.HDR_TYPE_HDR10 -> "HDR10"
        Display.HdrCapabilities.HDR_TYPE_HLG -> "HLG"
        Display.HdrCapabilities.HDR_TYPE_HDR10_PLUS -> "HDR10+"
        else -> "type $type"
    }

    private fun line(family: CodecFamily, s: CodecSupport): String = line(family.label, s)

    private fun line(label: String, s: CodecSupport): String =
        if (s.maxHeight == 0) "$label: no decoder"
        else "$label: ${if (s.hardware) "HW" else "SW"} ${s.decoderName} · ≤${s.maxHeight}p (≤${s.maxHeightAt60}p60)" +
            if (s.hdr10) " · HDR10" else ""
}
