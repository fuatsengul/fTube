package com.futube.app

import com.futube.app.torrent.ProwlarrApi
import com.futube.app.torrent.SearchFailure
import kotlinx.coroutines.*
import okhttp3.*
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.Assert.*
import org.junit.Test
import java.io.IOException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

class ReleaseSearchTest {
    private val sources = """[{"id":1,"name":"Fast"},{"id":2,"name":"Slow"},
        {"id":3,"name":"Disabled","enable":false},{"id":4,"name":"Movies","capabilities":{"categories":[{"id":2010}]}}]"""
    private val hits = """[{"title":"Test","infoHash":"ABC","seeders":1,"categories":[{"id":5020}]},
        {"title":"Test","infoHash":"abc","seeders":9},{"title":"Excluded","infoHash":"x","categories":[{"id":6000}]}]"""

    private fun api(budget: Long = 1500, answer: (Interceptor.Chain) -> String): ProwlarrApi {
        val client = OkHttpClient.Builder().addInterceptor { chain ->
            val body = answer(chain)
            Response.Builder().request(chain.request()).protocol(Protocol.HTTP_1_1)
                .code(200).message("OK").body(body.toResponseBody()).build()
        }.build()
        return ProwlarrApi(client, "http://localhost", "test", budgetMs = budget, settleMs = 100)
    }

    private fun stall(chain: Interceptor.Chain, stopped: CountDownLatch): Nothing {
        repeat(400) {
            if (chain.call().isCanceled()) {
                stopped.countDown()
                throw IOException("cancelled")
            }
            Thread.sleep(10)
        }
        throw IOException("deadline exceeded")
    }

    @Test fun fastAnswerSurvivesStalledIndexerAndDuplicates() = runBlocking {
        val stopped = CountDownLatch(1)
        val client = api { chain ->
            val url = chain.request().url
            when {
                url.encodedPath.endsWith("/indexer") -> sources
                url.queryParameter("indexerIds") == "1" -> hits
                url.queryParameter("indexerIds") == "2" -> stall(chain, stopped)
                else -> error("Should not search disabled or movie-only sources")
            }
        }
        val result = withTimeout(2500) { client.search("Title S01E01", listOf(ProwlarrApi.TV)) }
        assertTrue(result.incomplete)
        assertEquals(9, result.releases.single().seeders)
        assertTrue(stopped.await(1, TimeUnit.SECONDS))
    }

    @Test fun checkAllIncludesSlowerSourcesWithinDeadline() = runBlocking {
        val client = api { chain ->
            val url = chain.request().url
            when {
                url.encodedPath.endsWith("/indexer") -> sources
                url.queryParameter("indexerIds") == "1" -> hits
                else -> {
                    Thread.sleep(250)
                    """[{"title":"Another","infoHash":"def","seeders":4}]"""
                }
            }
        }
        val result = client.search("Series", listOf(ProwlarrApi.TV), waitForAll = true)
        assertFalse(result.incomplete)
        assertEquals(listOf("Test", "Another"), result.releases.map { it.title })
    }

    @Test fun allStalledSourcesEndWithRetryableError() = runBlocking {
        val stopped = CountDownLatch(2)
        val client = api(400) { chain ->
            if (chain.request().url.encodedPath.endsWith("/indexer")) sources else stall(chain, stopped)
        }
        try {
            withTimeout(2000) { client.search("Series", listOf(ProwlarrApi.TV)) }
            fail("Expected timeout")
        } catch (e: SearchFailure) {
            assertTrue(e.message.orEmpty().contains("timed out"))
        }
        assertTrue(stopped.await(1, TimeUnit.SECONDS))
    }

    @Test fun missingIndexerListUsesBoundedCombinedSearch() = runBlocking {
        val result = api { chain ->
            if (chain.request().url.encodedPath.endsWith("/indexer")) throw IOException("unsupported")
            check(chain.request().url.queryParameter("indexerIds") == null)
            hits
        }.search("Show")
        assertFalse(result.incomplete)
        assertEquals("Test", result.releases.single().title)
    }

    @Test fun backingOutCancelsRequests() = runBlocking {
        val started = CompletableDeferred<Unit>()
        val stopped = CountDownLatch(1)
        val client = api { chain ->
            started.complete(Unit)
            stall(chain, stopped)
        }
        val job = launch { client.search("Show") }
        withTimeout(1000) { started.await() }
        job.cancelAndJoin()
        assertTrue(stopped.await(1, TimeUnit.SECONDS))
    }
}
