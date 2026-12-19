package com.futube.app

import com.futube.app.data.CodecFamily
import com.futube.app.data.InvidiousApi
import com.futube.app.data.StreamFormat
import com.futube.app.data.Video
import com.futube.app.data.VideoDetails
import com.futube.app.player.CodecPreference
import com.futube.app.player.CodecSupport
import com.futube.app.player.DashManifestWriter
import com.futube.app.player.DeviceCaps
import com.futube.app.player.PlaybackPlan
import com.futube.app.player.StreamPlanner
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import javax.xml.parsers.DocumentBuilderFactory

class StreamPlannerTest {

    private fun v(itag: String, family: CodecFamily, h: Int, fps: Int = 30, hdr: Boolean = false, codecs: String? = null) =
        StreamFormat(
            itag = itag,
            url = "https://rr1.googlevideo.com/videoplayback?itag=$itag&a=1&b=2",
            mimeType = if (family == CodecFamily.VP9) "video/webm" else "video/mp4",
            codecs = codecs ?: when (family) {
                CodecFamily.VP9 -> if (hdr) "vp9.2" else "vp9"
                CodecFamily.AV1 -> "av01.0.13M.10.0.110.09.16.09.0"
                else -> "avc1.64002A"
            },
            family = family,
            bitrate = h * 1000L + fps,
            initRange = "0-300",
            indexRange = "301-4000",
            width = h * 16 / 9,
            height = h,
            qualityHeight = h,
            fps = fps,
            isHdr = hdr,
            colorTransfer = if (hdr) 16 else null,
        )

    private fun a(itag: String, lang: String = "", original: Boolean = false, drc: Boolean = false) = StreamFormat(
        itag = itag, url = "https://rr1.googlevideo.com/videoplayback?itag=$itag", mimeType = "audio/mp4",
        codecs = "mp4a.40.2", family = CodecFamily.AAC, bitrate = 128_000, initRange = "0-700", indexRange = "701-9000",
        audioLanguage = lang, audioIsOriginal = original, audioIsDrc = drc, audioSampleRate = 44100, audioChannels = 2,
    )

    /** The shape of a real 4K HDR video on the user's server (NNS5Piu-EII). */
    private val details = VideoDetails(
        video = Video("NNS5Piu-EII", "Nature 4K HDR", "x", "x", 600),
        formats = listOf(
            v("299", CodecFamily.H264, 1080, 60), v("136", CodecFamily.H264, 720),
            v("315", CodecFamily.VP9, 2160, 60), v("303", CodecFamily.VP9, 1080, 60),
            v("247", CodecFamily.VP9, 720, 30), v("302", CodecFamily.VP9, 720, 60),
            v("337", CodecFamily.VP9, 2160, 60, hdr = true), v("335", CodecFamily.VP9, 1080, 60, hdr = true),
            v("701", CodecFamily.AV1, 2160, 60, hdr = true), v("699", CodecFamily.AV1, 1080, 60, hdr = true),
            a("140"), a("140", drc = true),
        ),
        progressive = emptyList(), hlsUrl = null, dashUrl = null, captions = emptyList(),
    )

    private val hw4k = CodecSupport("hw", hardware = true, maxHeight = 2160, maxHeightAt60 = 2160, hdr10 = true)
    private val h264Only = CodecSupport("hw.avc", hardware = true, maxHeight = 2160, maxHeightAt60 = 1080)

    private fun plan(caps: DeviceCaps, pref: CodecPreference = CodecPreference.AUTO, hdr: Boolean = true, cap: Int = 2160) =
        StreamPlanner.plan(details, caps, pref, hdr, cap) as PlaybackPlan.Dash

    @Test fun `AV1 HDR when the TV decodes AV1 in hardware and shows HDR`() {
        val p = plan(DeviceCaps(av1 = hw4k, vp9 = hw4k, h264 = h264Only, displayHdr10 = true))
        assertEquals(CodecFamily.AV1, p.family)
        assertTrue(p.hdr)
        assertEquals(2160, p.maxHeight)
    }

    @Test fun `VP9 HDR when there is no AV1 decoder`() {
        val p = plan(DeviceCaps(vp9 = hw4k, h264 = h264Only, displayHdr10 = true))
        assertEquals(CodecFamily.VP9, p.family)
        assertTrue(p.hdr)
    }

    @Test fun `SDR VP9 when HDR is switched off, since this video's AV1 is HDR only`() {
        val p = plan(DeviceCaps(av1 = hw4k, vp9 = hw4k, h264 = h264Only, displayHdr10 = true), hdr = false)
        assertEquals(CodecFamily.VP9, p.family)
        assertFalse(p.hdr)
        assertFalse(p.manifestXml.contains("vp09.02"))
    }

    @Test fun `software VP9 is never chosen, falls back to H264`() {
        val sw = hw4k.copy(hardware = false)
        val p = plan(DeviceCaps(av1 = sw, vp9 = sw, h264 = h264Only, displayHdr10 = true))
        assertEquals(CodecFamily.H264, p.family)
        assertEquals(1080, p.maxHeight)
    }

    @Test fun `explicit H264 preference wins over resolution`() {
        val p = plan(DeviceCaps(av1 = hw4k, vp9 = hw4k, h264 = h264Only, displayHdr10 = true), pref = CodecPreference.H264)
        assertEquals(CodecFamily.H264, p.family)
    }

    @Test fun `resolution cap is respected`() {
        val p = plan(DeviceCaps(vp9 = hw4k, h264 = h264Only), hdr = false, cap = 1080)
        assertEquals(1080, p.maxHeight)
        assertFalse(p.manifestXml.contains("""height="2160""""))
    }

    @Test fun `one representation per height, highest frame rate kept`() {
        val p = plan(DeviceCaps(vp9 = hw4k, h264 = h264Only), hdr = false)
        assertTrue(p.manifestXml.contains("""id="302""""))
        assertFalse(p.manifestXml.contains("""id="247""""))
    }

    @Test fun `manifest is well-formed XML with escaped URLs and no DRC audio`() {
        val p = plan(DeviceCaps(av1 = hw4k, vp9 = hw4k, h264 = h264Only, displayHdr10 = true))
        val doc = DocumentBuilderFactory.newInstance().apply { isNamespaceAware = true }
            .newDocumentBuilder().parse(p.manifestXml.byteInputStream())
        assertEquals("MPD", doc.documentElement.localName)
        assertEquals(1, doc.getElementsByTagNameNS("*", "AdaptationSet").length - 1) // one audio set
        val base = doc.getElementsByTagNameNS("*", "BaseURL").item(0).textContent
        assertTrue(base.contains("&a=1&b=2"))
        assertEquals(1, Regex("""id="140"""").findAll(p.manifestXml).count())
    }

    @Test fun `bare vp9 codec strings become full profile strings`() {
        assertEquals("vp09.02.51.10.01.09.16.09.00", DashManifestWriter.codecsFor(v("337", CodecFamily.VP9, 2160, 60, hdr = true)))
        assertEquals("vp09.00.41.08", DashManifestWriter.codecsFor(v("303", CodecFamily.VP9, 1080, 60)))
        assertEquals("vp09.00.40.08", DashManifestWriter.codecsFor(v("248", CodecFamily.VP9, 1080, 30)))
    }

    @Test fun `dubbed audio gets one adaptation set per language, original marked main`() {
        val dubbed = details.copy(formats = details.formats.filter { it.isVideo } + listOf(
            a("140", "en-US", original = true), a("140", "de-DE"), a("140", "es-US"),
        ))
        val p = StreamPlanner.plan(dubbed, DeviceCaps(vp9 = hw4k), CodecPreference.AUTO, false, 2160) as PlaybackPlan.Dash
        assertEquals(3, Regex("""contentType="audio"""").findAll(p.manifestXml).count())
        val firstAudio = p.manifestXml.substringAfter("""contentType="audio"""")
        assertTrue(firstAudio.substringBefore("</AdaptationSet>").contains("""lang="en-US""""))
        assertTrue(firstAudio.substringBefore("</AdaptationSet>").contains("""value="main""""))
    }

    @Test fun `live videos use HLS`() {
        val live = details.copy(video = details.video.copy(isLive = true), hlsUrl = "https://x/live.m3u8")
        assertTrue(StreamPlanner.plan(live, DeviceCaps(vp9 = hw4k), CodecPreference.AUTO, true, 2160) is PlaybackPlan.Hls)
    }

    @Test fun `xtags parsing`() {
        val tags = InvidiousApi.xtags("https://x/videoplayback?a=1&xtags=acont%3Doriginal%3Adrc%3D1%3Alang%3Den-US&b=2")
        assertEquals(mapOf("acont" to "original", "drc" to "1", "lang" to "en-US"), tags)
    }
}
