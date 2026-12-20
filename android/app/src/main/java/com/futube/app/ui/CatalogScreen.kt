package com.futube.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyGridState
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.focusRestorer
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.tv.material3.Text
import coil3.compose.AsyncImage
import com.futube.app.AppContainer
import com.futube.app.data.*
import com.futube.app.torrent.ProwlarrApi
import com.futube.app.torrent.TorrServerApi
import com.futube.app.torrent.TorrentRelease
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.android.awaitFrame
import kotlinx.coroutines.launch

/** Each tab retains its filter, scroll positions and discovery results while the profile is open. */
class CatalogModel {
    var section by mutableStateOf("library")
    var query by mutableStateOf("")
    var submitted by mutableStateOf("")
    val grids = mutableMapOf<String, LazyGridState>()
    val focused = mutableMapOf<String, String>()
    internal val pages = mutableMapOf<String, CatalogPage>()
}

internal class CatalogPage {
    var titles by mutableStateOf(emptyList<WatchItem>())
    var page by mutableIntStateOf(0)
    var more by mutableStateOf(true)
    var error by mutableStateOf<String?>(null)
    var loading by mutableStateOf(false)
}

@Composable
fun CatalogScreen(c: AppContainer, shows: Boolean) {
    val models = LocalScreenModels.current
    val model = if (shows) models.shows else models.movies
    val pid = c.profiles.current?.id ?: return
    val items = c.watchList.items.filter { it.isShow == shows }
    val sections = listOf(
        CategorySection(null, buildList {
            add(CategoryItem("library", if (shows) "My Shows" else "My Movies", "bookmark.fill"))
            if (!shows) {
                add(CategoryItem("unseen", "To Watch", "play.fill"))
                add(CategoryItem("seen", "Watched", "checkmark.circle"))
            } else add(CategoryItem("started", "In Progress", "play.fill"))
        }),
        CategorySection("Discover", listOf(
            CategoryItem("trending", "Trending", "sparkles"),
            CategoryItem("rated", "Top Rated", "star.fill"),
            CategoryItem("search", "Search", "magnifyingglass"),
        )),
    )
    Box(Modifier.fillMaxSize().backdrop()) {
        CategoryLayout(sections, model.section, { model.section = it }, heading = if (shows) "Shows" else "Movies") { id ->
            val filter = sections.flatMap { it.items }.first { it.id == id }
            val online = id in listOf("search", "trending", "rated")
            val result = remember(model, id, model.submitted) { model.pages.getOrPut(id) { CatalogPage() } }
            val grid = remember(model, id, model.submitted) { model.grids.getOrPut(id) { LazyGridState() } }
            val scope = rememberCoroutineScope()
            suspend fun load() {
                if (result.loading || !result.more || !c.sync.isEnabled) return
                result.loading = true
                result.error = null
                try {
                    val batch = c.catalog.browse(shows, id, model.submitted, result.page + 1)
                    val joined = (result.titles + batch).distinctBy { it.id }
                    result.more = batch.size >= 18 && joined.size > result.titles.size
                    result.titles = joined
                    result.page++
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    result.error = e.message ?: "Couldn’t load titles."
                } finally { result.loading = false }
            }
            val blank = id == "search" && model.submitted.isEmpty()
            LaunchedEffect(result, c.settings.syncUrl, c.settings.tmdbApiKey) {
                if (online && !blank && result.page == 0) load()
            }
            val titles = when (id) {
                "library" -> items
                "seen" -> items.filter { c.watchList.seen(pid, it) }
                "unseen" -> items.filterNot { c.watchList.seen(pid, it) }
                "started" -> items.filter { c.watchList.episodeMarks(pid, it).isNotEmpty() }
                else -> result.titles
            }
            Column(Modifier.fillMaxSize().padding(top = TOP_CHROME.pt, end = 50.pt)) {
                if (id == "search") {
                    val bar = rememberSearchBarState()
                    fun submit(q: String) {
                        model.query = q
                        if (q.trim() == model.submitted) return
                        model.pages.remove(id)
                        model.grids.remove(id)
                        model.focused.remove(id)
                        model.submitted = q.trim()
                    }
                    val label = if (shows) "Search shows" else "Search movies"
                    SearchBar(bar, model.query, label, { model.query = it; if (it.isBlank()) submit("") }, ::submit, label)
                } else Row(Modifier.fillMaxWidth().padding(horizontal = 46.pt, vertical = 18.pt),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(24.pt)) {
                    Text(filter.title, fontSize = 45.ptSp, fontWeight = FontWeight.Bold, color = Color.White)
                    if (titles.isNotEmpty()) Text(titles.size.toString(), color = FColors.secondary, fontSize = 27.ptSp)
                    Spacer(Modifier.weight(1f))
                    Text(if (online) "TMDb" else "Household library", fontSize = 22.ptSp, color = FColors.secondary)
                }

                if (titles.isNotEmpty()) {
                    val previous = remember(grid) { model.focused[id] }
                    val restore = remember(grid) { FocusRequester() }
                    val fallback = gridFallback(grid, previous, restore)
                    LazyVerticalGrid(GridCells.Fixed(5), state = grid, modifier = Modifier.fillMaxSize().focusRestorer(fallback),
                        contentPadding = PaddingValues(start = 46.pt, end = 46.pt, top = 24.pt, bottom = 75.pt),
                        horizontalArrangement = Arrangement.spacedBy(26.pt), verticalArrangement = Arrangement.spacedBy(34.pt)) {
                        items(titles, key = { it.id }) { title ->
                            val target = if (title.id == previous) Modifier.focusRequester(restore) else Modifier
                            Poster(c, title, target.onFocusGained { model.focused[id] = title.id })
                        }
                        if (online && result.more) item(span = { GridItemSpan(maxLineSpan) }) {
                            CardButton(if (result.error != null) "Try again" else if (result.loading) "Loading…" else "Load more",
                                onClick = { scope.launch { load() } }, enabled = !result.loading)
                        }
                    }
                } else when {
                    !c.sync.isEnabled -> StatusView("tv", "Connect your library", "Open Options → Sync Across TVs and enter the server address and token used on the web.")
                    blank -> StatusView("magnifyingglass", "Find a title", "Use the search field above to type or speak.")
                    online && result.error != null -> Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.Center,
                        horizontalAlignment = Alignment.CenterHorizontally) {
                        Text(result.error.orEmpty(), color = FColors.secondary, fontSize = 28.ptSp)
                        VSpace(24)
                        CardButton("Retry", { scope.launch { load() } })
                    }
                    online && result.page == 0 -> StatusView("tv", "Loading…", isLoading = true)
                    online -> StatusView("magnifyingglass", "No matches")
                    c.sync.status.error != null -> StatusView("tv", "Can’t reach the library", "Check Options → Sync Across TVs.")
                    c.sync.status.lastSuccess == null -> StatusView("tv", "Syncing…", isLoading = true)
                    id == "seen" -> StatusView(filter.symbol, "No watched movies yet", "Open a movie in My Movies and choose Mark watched.")
                    id == "unseen" && items.isNotEmpty() -> StatusView(filter.symbol, "All caught up", "Browse Trending to find another movie.")
                    id == "started" -> StatusView(filter.symbol, "No episodes watched yet", "Open a show in My Shows and hold OK on an episode to mark it watched.")
                    else -> StatusView(filter.symbol, "Nothing here yet", "Choose Trending, Top Rated or Search to find titles and add them to your list.")
                }
            }
        }
    }
}

@Composable
fun TitleDetails(c: AppContainer, item: WatchItem, close: () -> Unit) {
    val profile = c.profiles.current?.id ?: return
    val list = c.watchList
    val saved = list.contains(item)
    val first = remember { FocusRequester() }
    var details by remember { mutableStateOf<CatalogTitle?>(null) }
    var seasonsOpen by remember { mutableStateOf(false) }
    var confirmRemove by remember { mutableStateOf(false) }
    var season by remember { mutableIntStateOf(0) }
    var episodes by remember { mutableStateOf<List<Episode>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var imdb by remember { mutableStateOf<Double?>(null) }
    var ratings by remember(c.settings.mdbListApiKey) { mutableStateOf(Ratings()) }
    var trailerFocused by remember { mutableStateOf(false) }
    var issue by remember { mutableStateOf<String?>(null) }
    var retry by remember { mutableIntStateOf(0) }
    var search by remember { mutableStateOf<String?>(null) }
    var target by remember { mutableStateOf<EpisodeNumber?>(null) }
    val marks = if (item.isShow) list.episodeMarks(profile, item) else emptySet()
    val next = details?.next(marks)
    fun find(ep: EpisodeNumber? = null) {
        target = ep
        search = if (ep == null) item.query else "${item.title} ${ep.label}"
    }
    LaunchedEffect(Unit) { awaitFrame(); first.requestFocus() }
    LaunchedEffect(details?.imdbId) {
        val id = details?.imdbId ?: return@LaunchedEffect
        try { imdb = c.catalog.imdb(id) }
        catch (e: CancellationException) { throw e }
        catch (_: Exception) { /* Ratings never block playback. */ }
    }
    LaunchedEffect(item.id, c.settings.mdbListApiKey) {
        try { ratings = c.ratings.lookup(item, c.settings.mdbListApiKey) }
        catch (e: CancellationException) { throw e }
        catch (_: Exception) { /* Missing ratings are omitted. */ }
    }
    LaunchedEffect(retry, season) {
        issue = null
        loading = true
        episodes = emptyList()
        try {
            val show = details ?: c.catalog.details(item).also { details = it }
            if (!item.isShow) return@LaunchedEffect
            if (season == 0) {
                season = show.next(marks)?.season ?: show.regular.lastOrNull()?.number ?: 0
                if (season == 0) issue = "No seasons listed yet."
            } else episodes = c.catalog.episodes(item.tmdbId, season)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (item.isShow) issue = e.message ?: "Couldn’t load episodes."
        } finally { loading = false }
    }
    Box(Modifier.fillMaxSize().background(FColors.canvas)) {
        Spotlight(item.backdrop ?: details?.backdrop?.let { "https://image.tmdb.org/t/p/w1280$it" } ?: item.poster,
            Modifier.fillMaxWidth().height(790.pt))
        Column(Modifier.fillMaxSize().padding(horizontal = 105.pt, vertical = 64.pt)) {
            SectionLabel(if (item.isShow) "Show" else "Movie")
            VSpace(14)
            Text(item.label, modifier = Modifier.widthIn(max = 1250.pt), fontSize = 58.ptSp, lineHeight = 65.ptSp,
                color = Color.White, fontWeight = FontWeight.Bold, maxLines = 2, overflow = TextOverflow.Ellipsis)
            VSpace(18)
            RatingLine(imdb ?: ratings.imdb, ratings.critics, details?.age)
            Text(item.overview?.takeIf { it.isNotBlank() } ?: details?.overview.orEmpty(), modifier = Modifier.widthIn(max = 1080.pt), fontSize = 27.ptSp, lineHeight = 36.ptSp,
                color = Color(0xFFE0E4EF), maxLines = if (item.isShow) 3 else 7, overflow = TextOverflow.Ellipsis)
            VSpace(34)
            Row(horizontalArrangement = Arrangement.spacedBy(20.pt), verticalAlignment = Alignment.CenterVertically) {
                CardButton(if (next == null) "Find releases" else "Find ${next.label}", { find(next) },
                    Modifier.focusRequester(first), symbol = "magnifyingglass")
                if (!item.isShow) TrailerButton(c, item, details?.videos, loading) { trailerFocused = it }
                if (c.sync.isEnabled) {
                    CardButton(if (saved) "In My List" else "Add to My List", {
                        if (saved) confirmRemove = true else list.add(item)
                    }, symbol = if (saved) "checkmark" else "plus")
                    if (!item.isShow) {
                        val seen = list.seen(profile, item)
                        CardButton(if (seen) "Mark unwatched" else "Mark watched",
                            { list.markWatched(profile, item, on = !seen) }, symbol = "checkmark.circle")
                    }
                }
                if (season > 0) CardButton("Season $season", { seasonsOpen = true }, symbol = "tv")
                CardButton("Back", close, symbol = "chevron.left")
            }
            VSpace(32)
            when {
                trailerFocused && details?.videos?.trailers()?.any { it.key !in c.library.blockedVideoIds } == true ->
                    Text("Hold OK for more trailers or to search YouTube", color = Color.White, fontSize = 25.ptSp)
                item.isShow && loading -> Spinner(45)
                issue != null -> CardButton("${issue.orEmpty().take(78)}   ·   Retry", { retry++ }, fontSize = 24)
                item.isShow && episodes.isNotEmpty() -> {
                    val count = episodes.count { it.id in marks }
                    Text("Season $season    ·    $count of ${episodes.size} watched    ·    Hold OK to change watched status",
                        color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 25.ptSp)
                    VSpace(16)
                    key(season) {
                        val start = episodes.indexOfFirst { it.id == next }.coerceAtLeast(0)
                        LazyColumn(state = androidx.compose.foundation.lazy.rememberLazyListState(start),
                            verticalArrangement = Arrangement.spacedBy(12.pt), contentPadding = PaddingValues(vertical = 10.pt)) {
                            items(episodes, key = { it.number }) { ep ->
                                val seen = ep.id in marks
                                FocusBox(onClick = { if (ep.aired) find(ep.id) },
                                    onLongClick = { if (ep.aired) list.markWatched(profile, item, ep.id, !seen) }) { hot ->
                                    val ink = if (hot) Color.Black else Color.White
                                    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(15.pt))
                                        .background(if (hot) Color.White else FColors.panel).padding(16.pt),
                                        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(22.pt)) {
                                        if (ep.still != null) AsyncImage("https://image.tmdb.org/t/p/w300${ep.still}", null,
                                            Modifier.size(190.pt, 107.pt).clip(RoundedCornerShape(9.pt)), contentScale = ContentScale.Crop)
                                        Column(Modifier.weight(1f)) {
                                            Text("${ep.id.label}    ${ep.name}", fontSize = 27.ptSp, color = ink, fontWeight = FontWeight.Bold,
                                                maxLines = 1, overflow = TextOverflow.Ellipsis)
                                            Text(ep.overview, fontSize = 22.ptSp, lineHeight = 27.ptSp, color = ink.copy(.72f),
                                                maxLines = 2, overflow = TextOverflow.Ellipsis)
                                        }
                                        if (seen) Symbol("checkmark.circle.fill", 34.pt, ink)
                                        Text(if (ep.aired) "Find" else ep.date.orEmpty(), color = ink, fontSize = 24.ptSp)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    if (seasonsOpen) ActionMenu(details?.regular.orEmpty().map { s ->
        MenuAction("s${s.number}", "Season ${s.number}   ·   ${s.count} episodes", if (s.number == season) "checkmark" else "tv") {
            season = s.number
        }
    }, { seasonsOpen = false }, "Seasons")
    if (confirmRemove) ConfirmDialog("Remove from the household list?", "This removes the title for everyone. Watched status and history stay intact.",
        listOf(DialogButton("Remove", true) { list.remove(item) }), { confirmRemove = false })
    search?.let { q ->
        FullScreenLayer(onDismiss = { search = null }) {
            Releases(c, item, q, target) { search = null }
        }
    }
}

@Composable
private fun Releases(c: AppContainer, item: WatchItem, query: String, episode: EpisodeNumber?, close: () -> Unit) {
    val first = remember { FocusRequester() }
    val scope = rememberCoroutineScope()
    var results by remember { mutableStateOf<List<TorrentRelease>>(emptyList()) }
    var status by remember { mutableStateOf("") }
    var searching by remember { mutableStateOf(true) }
    var incomplete by remember { mutableStateOf(false) }
    var opening by remember { mutableStateOf(false) }
    var retry by remember { mutableIntStateOf(0) }
    LaunchedEffect(Unit) { awaitFrame(); first.requestFocus() }
    LaunchedEffect(retry) {
        searching = true
        incomplete = false
        results = emptyList()
        val api = ProwlarrApi.from(c.http, c.settings)
        if (!c.settings.torrentStreamingConfigured || api == null) {
            searching = false
            status = "Connect TorrServer and Prowlarr in Options → Torrent Streaming to find releases."
            return@LaunchedEffect
        }
        try {
            val category = if (item.isShow) ProwlarrApi.TV else ProwlarrApi.MOVIES
            val response = api.search(query, listOf(category), waitForAll = retry > 0)
            incomplete = response.incomplete
            val caps = c.capsNow
            results = response.releases.filter {
                !c.settings.hideUnplayableReleases || (it.playsOn(caps) && !it.exceedsDisplay(caps))
            }.take(50)
            val count = if (results.size == 1) "1 release" else "${results.size} releases"
            status = when {
                response.releases.isEmpty() -> "No releases found."
                results.isEmpty() -> "No compatible releases. Check the filters in Options → Playback."
                incomplete -> "$count   ·   Some indexers did not respond."
                else -> "$count   ·   Choose a release to play"
            }
        } catch (e: CancellationException) { throw e }
        catch (e: Exception) { status = searchError(e) }
        finally { searching = false }
    }
    Column(Modifier.fillMaxSize().backdrop().padding(horizontal = 110.pt, vertical = 68.pt)) {
        SectionLabel(if (item.isShow) "Show releases" else "Movie releases")
        VSpace(20)
        Row(horizontalArrangement = Arrangement.spacedBy(20.pt), verticalAlignment = Alignment.CenterVertically) {
            CardButton("Back", close, Modifier.focusRequester(first), symbol = "chevron.left")
            Text(query, color = Color.White, fontWeight = FontWeight.Bold, fontSize = 38.ptSp, modifier = Modifier.weight(1f),
                maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (!searching && !opening && (results.isEmpty() || incomplete))
                CardButton(if (results.isEmpty()) "Retry" else "Check all", { first.requestFocus(); retry++ }, symbol = "arrow.clockwise")
        }
        if (searching) SearchProgress(Modifier.padding(vertical = 25.pt))
        else Text(status, fontSize = 25.ptSp, color = FColors.secondary, modifier = Modifier.padding(vertical = 25.pt))
        LazyColumn(verticalArrangement = Arrangement.spacedBy(12.pt), contentPadding = PaddingValues(vertical = 10.pt)) {
            items(results, key = { it.id }) { release ->
                ReleaseRow(release, true) {
                    if (opening) return@ReleaseRow
                    val api = TorrServerApi.from(c.http, c.settings) ?: return@ReleaseRow
                    opening = true
                    status = "Opening stream…"
                    scope.launch {
                        try {
                            val torrent = api.openTorrent(release.magnet)
                            val file = when {
                                episode != null -> episode.pick(torrent.files)
                                item.isShow -> torrent.files.singleOrNull { it.isVideo && !it.looksLikeSample }
                                else -> torrent.primaryVideo
                            }
                            if (file == null) {
                                status = "Couldn’t identify the requested video. Choose another release."
                                return@launch
                            }
                            c.coordinator.playTorrent(TorrentPlayback(torrent.hash, api.streamUrl(torrent.hash, file),
                                if (episode == null) item.label else "${item.title} ${episode.label}",
                                file.name, c.settings.torrServerUrl, file.lengthBytes, release.magnet, file.id))
                            close()
                        } catch (e: CancellationException) { throw e }
                        catch (_: Exception) { status = "Couldn’t open this release. Try another one." }
                        finally { opening = false }
                    }
                }
            }
        }
    }
}
