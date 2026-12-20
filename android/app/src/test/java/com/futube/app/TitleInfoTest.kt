package com.futube.app

import com.futube.app.data.*
import org.junit.Assert.*
import org.junit.Test

class TitleInfoTest {
    @Test fun filmUsesLocalTheatricalRating() {
        val movie = StoreJson.decodeFromString<CatalogTitle>("""{"id":42,"imdb_id":"tt1234567",
            "release_dates":{"results":[
              {"iso_3166_1":"US","release_dates":[{"type":3,"certification":"PG"}]},
              {"iso_3166_1":"SE","release_dates":[{"type":5,"certification":"15"},
                {"type":3,"certification":"11"}]}]}}""")
        assertEquals("SE  11", movie.age)
        assertEquals("tt1234567", movie.imdbId)
    }

    @Test fun seriesUsesExternalIdAndLabeledFallback() {
        val show = StoreJson.decodeFromString<CatalogTitle>("""{"id":42,"external_ids":{"imdb_id":"tt1234567"},
            "content_ratings":{"results":[{"iso_3166_1":"SE","rating":"NR"},
            {"iso_3166_1":"GB","rating":"12"},{"iso_3166_1":"US","rating":"TV-PG"}]}}""")
        assertEquals("US  TV-PG", show.age)
        assertEquals("tt1234567", show.imdbId)
        assertNull(CatalogTitle(42, imdb = "bad-id").imdbId)
        assertNull(Classifications(listOf(CountryRating("US", "Unrated"))).label())
    }

    @Test fun prefersOfficialTrailerAndSkipsOtherVideos() {
        val trailer = Promo("testFilm001", "Trailer", "YouTube", "Trailer")
        val official = trailer.copy(key = "testFilm002", official = true)
        val clips = Promos(listOf(trailer, official, trailer.copy(site = "Vimeo", key = "testFilm003"),
            official.copy(key = "short"), official.copy(type = "Teaser", key = "testFilm004"), trailer))
        assertEquals(listOf(official, trailer), clips.trailers())
    }

    @Test fun filtersLiveVideosLongVideosAndDuplicatesFromSearch() {
        val trailer = Video("testFilm001", "Film TRAILER", "", "", 130)
        assertEquals(listOf(trailer), trailerMatches(listOf(trailer.copy(isLive = true),
            trailer.copy(lengthSeconds = 700), trailer.copy(title = "Film"), trailer, trailer)))
    }

    @Test fun distinguishesCriticsAndAudienceAndPreservesRealZero() {
        val scores = StoreJson.decodeFromString<Ratings>("""{"ratings":[{"source":"popcorn","value":88},
            {"source":"tomatoes","value":0},{"source":"imdb","value":8.4}]}""")
        assertEquals(0, scores.critics)
        assertEquals(8.4, scores.imdb!!, 0.001)
        assertNull(Ratings(listOf(SourceRating("tomatoes", 101.0))).critics)
        assertNull(Ratings(listOf(SourceRating("imdb", 0.0))).imdb)
    }
}
