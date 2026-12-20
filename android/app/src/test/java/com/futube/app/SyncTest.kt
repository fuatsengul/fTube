package com.futube.app

import com.futube.app.data.Library
import com.futube.app.data.StoreJson
import com.futube.app.data.SyncRecord
import com.futube.app.data.SyncSchema
import com.futube.app.data.SyncSchema.HistoryValue
import com.futube.app.data.Video
import com.futube.app.data.carried
import com.futube.app.data.RemoteCommand
import com.futube.app.torrent.TorrServerApi
import com.futube.app.torrent.TorrentFile
import com.futube.app.data.canContinue
import org.junit.Assert.assertFalse
import kotlinx.serialization.builtins.ListSerializer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SyncTest {
    private fun video(id: String, related: List<Video> = emptyList()) =
        Video(id = id, title = id, author = "a", authorId = "c", lengthSeconds = 60, related = related)

    @Test fun continueWatchingUsesResumeBoundaries() {
        val v = video("v").copy(lengthSeconds = 600)
        assertFalse(v.canContinue(null))
        assertFalse(v.canContinue(19.9))
        assertTrue(v.canContinue(20.0))
        assertTrue(v.canContinue(555.0))
        assertFalse(v.canContinue(555.1))
        assertTrue(v.copy(lengthSeconds = 0).canContinue(300.0))
        assertFalse(v.copy(isLive = true).canContinue(300.0))
    }

    @Test fun castUsesTheSelectedEpisode() {
        val torrent = TorrServerApi.Torrent("hash", "Season", listOf(
            TorrentFile(0, "Ep1.mkv", 100_000_000),
            TorrentFile(1, "Ep2.mkv", 150_000_000),
            TorrentFile(2, "sub.srt", 10_000),
        ))
        val command = StoreJson.decodeFromString(RemoteCommand.serializer(),
            """{"id":"cast","kind":"magnet","fileIndex":0}""")
        assertEquals(0, torrent.videoFor(command.fileIndex)?.id)
        assertEquals(1, torrent.videoFor(null)?.id)
        assertNull(torrent.videoFor(2))
        assertNull(torrent.videoFor(3))
    }

    @Test fun splitsProfileKeys() {
        assertEquals("p1" to "abc", SyncSchema.split("p1/abc"))
        assertEquals("p1" to "2026-12-17/dev", SyncSchema.split("p1/2026-12-17/dev"))
        assertNull(SyncSchema.split("p1"))
        assertNull(SyncSchema.split("/x"))
        assertNull(SyncSchema.split("p1/"))
    }

    @Test fun mergesRemoteWatchesByDate() {
        val local = listOf(video("c"), video("b"), video("a"))
        val dates = mapOf("c" to 300L, "b" to 200L, "a" to 100L)
        val incoming = listOf(HistoryValue(video("x"), 250), HistoryValue(video("a"), 400))
        val (merged, newDates) = Library.mergeHistory(local, dates, incoming, max = 10)
        assertEquals(listOf("a", "c", "x", "b"), merged.map { it.id })
        assertEquals(400L, newDates["a"])
        assertEquals(250L, newDates["x"])
    }

    @Test fun undatedEntriesKeepTheirPlace() {
        // "u" predates watch dates; it stays right behind "b".
        val local = listOf(video("b"), video("u"), video("a"))
        val dates = mapOf("b" to 300L, "a" to 100L)
        val (merged, _) = Library.mergeHistory(local, dates, listOf(HistoryValue(video("x"), 200)), max = 10)
        assertEquals(listOf("b", "u", "x", "a"), merged.map { it.id })
    }

    @Test fun mergeKeepsLocalSuggestionsAndTrims() {
        val withRelated = video("a", related = List(12) { video("r$it") })
        val (merged, _) = Library.mergeHistory(listOf(withRelated, video("b")), mapOf("a" to 10L, "b" to 5L),
            listOf(HistoryValue(video("a"), 20), HistoryValue(video("z"), 1)), max = 2)
        assertEquals(listOf("a", "b"), merged.map { it.id })
        assertEquals(12, merged[0].related.size)
    }

    @Test fun carriesAFewSuggestionsWithoutTheirOwn() {
        val deep = video("r", related = listOf(video("rr")))
        val v = video("a", related = List(12) { deep }).carried
        assertEquals(SyncSchema.RELATED_CARRIED, v.related.size)
        assertTrue(v.related.all { it.related.isEmpty() })
    }

    @Test fun upsertsListEntries() {
        val list = listOf("a", "b")
        assertEquals(listOf("c", "a", "b"), Library.upsert(list, "c", "c", { it }, atFront = true))
        assertEquals(listOf("a", "b", "c"), Library.upsert(list, "c", "c", { it }, atFront = false))
        assertEquals(listOf("b"), Library.upsert(list, "a", null, { it }, atFront = true))
        assertEquals(list, Library.upsert(list, "a", "a", { it }, atFront = true))
    }

    /** The wire format the Go server reads: no nulls, tombstones without a value. */
    @Test fun recordsMatchTheServerFormat() {
        val tomb = SyncRecord("saved", "p/v", deleted = true, updatedAt = 5)
        val json = StoreJson.encodeToString(SyncRecord.serializer(), tomb)
        assertTrue(json, !json.contains("null") && !json.contains("value"))
        val server = """[{"ns":"history","key":"p/v","value":{"video":{"id":"v","title":"t","author":"a","authorId":"c","lengthSeconds":3},"watchedAt":9},"updatedAt":7,"device":"tv","seq":3,"extra":1}]"""
        val parsed = StoreJson.decodeFromString(ListSerializer(SyncRecord.serializer()), server).single()
        assertEquals(3L, parsed.seq)
        assertEquals(9L, SyncSchema.decode(parsed, HistoryValue.serializer())?.watchedAt)
    }
}
