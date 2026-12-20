package com.futube.app

import com.futube.app.data.*
import com.futube.app.torrent.TorrentFile
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.*
import org.junit.Test

class CatalogTest {
    @Test fun oldCacheAndWebTitlesRoundTrip() {
        val movie = StoreJson.decodeFromString<WatchItem>(
            """{"id":"movie/42","isShow":false,"tmdbId":42,"title":"Film","year":"2024","addedAt":123}""")
        assertNull(movie.poster)
        assertEquals(movie, movie.wire().item(false))
        val show = StoreJson.decodeFromString<MediaValue>(
            """{"tmdbId":42,"name":"Series","posterPath":"/cover.jpg","overview":"Synopsis","extra":true}""")
            .item(true, 123)!!
        assertEquals("show/42", show.id)
        assertEquals("Series", show.wire().name)
        assertNull(show.wire().title)
        assertEquals("https://image.tmdb.org/t/p/w342/cover.jpg", show.poster)
        assertEquals("p/movie:42", movie.markKey("p"))
        assertEquals("p/tv:42:s1e2", show.markKey("p", EpisodeNumber(1, 2)))
    }

    @Test fun episodeMarksAreScopedToOneProfileAndShow() {
        val marks = setOf("p/tv:42:s1e2", "q/tv:42:s1e3", "p/movie:42", "p/tv:420:s1e2", "p/tv:42:s2e3x")
        assertEquals(setOf(EpisodeNumber(1, 2)), episodeNumbers(marks, "p", 42))
    }

    @Test fun nextEpisodeSkipsSpecialsAndStopsAtLastAired() {
        val show = StoreJson.decodeFromString<CatalogTitle>(
            """{"id":42,"seasons":[{"season_number":0,"episode_count":4},{"season_number":1,"episode_count":2},
              {"season_number":2,"episode_count":5}],"last_episode_to_air":{"season_number":2,"episode_number":1}}""")
        assertEquals("S01E01", show.next(emptySet())?.label)
        assertEquals("S02E01", show.next(setOf(EpisodeNumber(1, 2)))?.label)
        assertNull(show.next(setOf(EpisodeNumber(2, 1))))
        assertNull(show.copy(seasons = listOf(Season(1, 4, "2999-01-01"))).next(emptySet()))
        assertNull(show.copy(adult = true, name = "Hidden").item(true))
    }

    @Test fun episodePackDoesNotGuessOrPickSamples() {
        val files = listOf(TorrentFile(1, "Show.S01E01.mkv", 900000000),
            TorrentFile(2, "Show.S01E02.sample.mp4", 100000000),
            TorrentFile(3, "Show.1x02.mkv", 80000000))
        assertEquals(3, EpisodeNumber(1, 2).pick(files)?.id)
        assertNull(EpisodeNumber(1, 3).pick(files))
        assertNull(EpisodeNumber(1, 2).pick(files.take(1)))
        assertNull(EpisodeNumber(1, 2).pick(files.map { it.copy(path = "unknown.mkv") }))
    }

    private val video = Video("abcdefghijk", "Film", "Studio", "id", 100)

    @Test fun moveIncludesPositionAndExactTorrentFile() {
        val payload = transferPayload(video, "p", 17.5)
        assertEquals("17.5", payload["startSeconds"]?.jsonPrimitive?.content)
        assertEquals(video.id, payload["videoId"]?.jsonPrimitive?.content)
        assertNull(transferPayload(video.copy(isLive = true), "p", 17.5)["startSeconds"])
        val file = video.copy(torrent = TorrentRef("magnet:?xt=test", "hash", 7, "file.mkv", 80000000))
        val torrent = transferPayload(file, "p", 17.5)
        assertEquals("7", torrent["fileIndex"]?.jsonPrimitive?.content)
        assertEquals("magnet", torrent["kind"]?.jsonPrimitive?.content)
        assertNull(torrent["videoId"])
    }

    @Test fun moveRequiresFreshPlaybackOfSameTitleAndProfileOnSelectedTv() {
        val now = Playing("p", PlayingVideo(video.id), at = 101, position = 58.0)
        val room = Room("tv", "Living Room", true, now)
        val previous = room.copy(playing = now.copy(at = 100))
        assertTrue(room.started(previous, "p", video, 57.0))
        assertFalse(previous.started(previous, "p", video, 57.0))
        assertFalse(room.started(previous, "q", video, 57.0))
        assertFalse(room.started(previous, "p", video.copy(id = "other"), 57.0))
        assertFalse(room.started(previous, "p", video, 97.0))
        assertFalse(room.copy(id = "other").started(previous, "p", video, 57.0))
        assertFalse(room.copy(online = false).started(previous, "p", video, 57.0))
        assertFalse(room.copy(playing = now.copy(paused = true)).started(previous, "p", video, 57.0))
        assertFalse(room.copy(playing = now.copy(buffering = true)).started(previous, "p", video, 57.0))
    }
}
