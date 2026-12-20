package com.futube.app.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.tv.material3.Text
import com.futube.app.AppContainer
import com.futube.app.torrent.ProwlarrApi
import com.futube.app.torrent.QueuedTorrent
import com.futube.app.torrent.ReleaseName
import com.futube.app.torrent.TorrServerApi
import com.futube.app.torrent.TorrentRelease
import com.futube.app.torrent.formatBytes
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * The Torrents tab's state: a Prowlarr search, plus what TorrServer is holding. Kept by the shell
 * so results survive switching tabs and playing something.
 */
class TorrentSearchModel(private val c: AppContainer) {
    var query by mutableStateOf("")
    var releases by mutableStateOf<List<TorrentRelease>>(emptyList()); private set
    /** Releases left out because this TV can't play them (Options → Playback). */
    var hiddenCount by mutableIntStateOf(0); private set
    var incomplete by mutableStateOf(false); private set
    var isSearching by mutableStateOf(false); private set
    var message by mutableStateOf<String?>(null); private set
    /** The query the results answer. */
    var searched by mutableStateOf(""); private set
    /** Everything on TorrServer — including streams another TV started. */
    var onServer by mutableStateOf<List<TorrServerApi.ServerTorrent>>(emptyList()); private set
    private var job: Job? = null
    private var generation = 0
    val listState = LazyListState()

    val canSearch get() = ProwlarrApi.from(c.http, c.settings) != null

    /** Typing only edits the query: each Prowlarr search fans out to every indexer, so it waits
     *  for the keyboard's Search key (or the keyboard closing) instead of firing per keystroke. */
    fun type(text: String) {
        query = text
        if (text.isBlank()) {
            cancel()
            releases = emptyList()
            hiddenCount = 0
            message = null
        }
    }

    fun cancel() {
        generation++
        job?.cancel()
        isSearching = false
        searched = ""
        incomplete = false
    }

    fun searchNow(term: String) = start(term, waitForAll = false)

    fun retry() = start(searched, waitForAll = true)

    private fun start(term: String, waitForAll: Boolean) {
        query = term
        val text = term.trim()
        if (text.isEmpty() || (text == searched && isSearching)) return
        cancel()
        job = c.scope.launch { run(text, waitForAll) }
    }

    private suspend fun run(text: String, waitForAll: Boolean) {
        val token = ++generation
        val api = ProwlarrApi.from(c.http, c.settings) ?: run {
            message = "Add Prowlarr in Options → Torrent Streaming to search."
            return
        }
        searched = text
        isSearching = true
        message = null
        releases = emptyList()
        hiddenCount = 0
        try {
            val response = api.search(text, waitForAll = waitForAll)
            if (token != generation) return
            val found = response.releases
            incomplete = response.incomplete
            val shown = if (c.settings.hideUnplayableReleases) {
                val caps = c.capsNow
                found.filter { it.playsOn(caps) && !it.exceedsDisplay(caps) }
            } else found
            hiddenCount = found.size - shown.size
            releases = shown.take(50)
            if (found.isNotEmpty()) c.library.recordSearch(text, torrents = true)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (token == generation) message = searchError(e)
        } finally {
            if (token == generation) isSearching = false
        }
    }

    fun isPlayable(release: TorrentRelease) = !c.settings.hideUnplayableReleases || release.playsOn(c.capsNow)

    suspend fun refreshServer() {
        val api = TorrServerApi.from(c.http, c.settings) ?: run { onServer = emptyList(); return }
        runCatching { api.list() }
            .onSuccess { onServer = it }
            .onFailure { if (it is CancellationException) throw it else android.util.Log.w("fTube", "TorrServer list failed", it) }
    }

    fun removeFromServer(torrent: TorrServerApi.ServerTorrent) {
        onServer = onServer.filter { it.hash != torrent.hash }
        val api = TorrServerApi.from(c.http, c.settings) ?: return
        c.scope.launch { api.remove(torrent.hash) }
    }
}

/**
 * Torrents: what's streaming at the top — this TV's queue with progress, and anything else
 * TorrServer holds — then a Prowlarr search. Picking a release prepares it in the background;
 * pick it again under Streaming to watch.
 */
@Composable
fun TorrentsScreen(c: AppContainer) {
    val model = LocalScreenModels.current.torrents
    val bar = rememberSearchBarState()
    var listFocused by remember { mutableStateOf(false) }
    var recentMenu by remember { mutableStateOf<String?>(null) }
    PreferSearchBar(bar, enabled = !listFocused)

    BackHandler(enabled = listFocused) { bar.focus() }
    BackHandler(enabled = model.isSearching && !bar.editing) { model.cancel(); bar.focus() }
    DisposableEffect(model) { onDispose { if (model.isSearching) model.cancel() } }
    LaunchedEffect(bar.focusTick) { if (bar.focusTick > 0) model.listState.scrollToItem(0) }
    // TorrServer's list is only watched while the tab is open.
    LaunchedEffect(Unit) {
        while (true) {
            model.refreshServer()
            delay(3000)
        }
    }

    val queue = c.torrentQueue.items
    val others = model.onServer.filter { s ->
        queue.none { q -> q.hash.equals(s.hash, ignoreCase = true) || q.magnet.contains(s.hash, ignoreCase = true) }
    }
    val recents = if (model.query.isBlank()) c.library.torrentSearchHistory else emptyList()
    // The household's movies and shows from the web page, as ready-made searches.
    val watchItems = if (model.query.isBlank()) c.watchList.unwatched(c.profiles.current?.id).take(12) else emptyList()
    val releases = model.releases
    // A stream appearing above the results would otherwise land off-screen: the list keeps
    // its first visible row in place. Show it, unless the viewer is busy down in the list.
    val streamCount = queue.size + others.size
    LaunchedEffect(streamCount) { if (!listFocused && streamCount > 0) model.listState.scrollToItem(0) }

    Column(Modifier.fillMaxSize().padding(top = TOP_CHROME.pt)) {
        SectionLabel("Movies & shows", Modifier.padding(start = SAFE_X.pt, top = 20.pt, bottom = 18.pt))
        SearchBar(
            bar,
            query = model.query,
            placeholder = "Search torrents",
            onType = model::type,
            onSubmit = model::searchNow,
            voicePrompt = "Search torrents",
        )
        SearchDivider()
        if (model.isSearching) {
            SearchProgress(Modifier.padding(start = SAFE_X.pt, top = 14.pt))
        } else if (model.searched.isNotEmpty() && (model.incomplete || model.releases.isEmpty())) {
            Row(Modifier.padding(start = SAFE_X.pt, top = 14.pt), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(24.pt)) {
                CardButton(if (model.releases.isEmpty()) "Retry" else "Check all", { bar.focus(); model.retry() }, symbol = "arrow.clockwise", fontSize = 24)
                if (model.incomplete) Text("Some indexers did not respond.", color = FColors.secondary, fontSize = 24.ptSp)
            }
        }

        Box(Modifier.weight(1f).fillMaxSize().onFocusChanged { listFocused = it.hasFocus }) {
            val side = (SAFE_X + 60).pt
            LazyColumn(
                state = model.listState,
                contentPadding = PaddingValues(start = side, end = side, top = 8.pt, bottom = 50.pt),
                verticalArrangement = Arrangement.spacedBy(14.pt),
                modifier = Modifier.fillMaxSize(),
            ) {
                val streams = queue.map { Stream.Local(it) } + others.map { Stream.Remote(it) }
                if (streams.isNotEmpty()) {
                    item(key = "h:streams") { SectionHeader("Streaming") }
                    // Keyed by info-hash with one card for both kinds, so a server torrent that
                    // starts preparing here keeps its place and the focus.
                    items(streams, key = { "s:" + it.key }) { stream ->
                        val card = when (stream) {
                            is Stream.Local -> stream.item.card()
                            is Stream.Remote -> stream.torrent.card()
                        }
                        StreamCard(
                            card,
                            onLongClick = {
                                c.coordinator.menu = when (stream) {
                                    is Stream.Local -> queuedActions(c, stream.item)
                                    is Stream.Remote -> listOf(
                                        MenuAction("prepare", "Prepare to Watch", "play.fill") { prepare(c, stream.torrent) },
                                        MenuAction("remove", "Remove from TorrServer", "trash", destructive = true) { model.removeFromServer(stream.torrent) },
                                    )
                                }
                            },
                        ) {
                            when (stream) {
                                is Stream.Local -> selectQueued(c, stream.item)
                                is Stream.Remote -> prepare(c, stream.torrent)
                            }
                        }
                    }
                }
                if (watchItems.isNotEmpty() && model.canSearch) {
                    item(key = "h:watch") { SectionHeader("From your list") }
                    items(watchItems, key = { "w:" + it.id }) { item ->
                        RecentRow(item.label, onLongClick = {
                            val profile = c.profiles.current?.id
                            c.coordinator.menu = buildList {
                                add(MenuAction("search", "Search for ${item.label}", "magnifyingglass") { model.searchNow(item.query) })
                                if (!item.isShow && profile != null && c.sync.isEnabled) {
                                    add(MenuAction("watched", "Mark as Watched", "checkmark.circle") {
                                        c.watchList.markWatched(profile, item)
                                    })
                                }
                            }
                        }, symbol = if (item.isShow) "tv" else "film") { model.searchNow(item.query) }
                    }
                }
                if (recents.isNotEmpty() && model.canSearch) {
                    item(key = "h:recents") { SectionHeader("Recent Searches") }
                    items(recents, key = { "r:$it" }) { term ->
                        RecentRow(term, onLongClick = { recentMenu = term }) { model.searchNow(term) }
                    }
                }
                if (releases.isNotEmpty()) {
                    item(key = "h:results") {
                        Column {
                            SectionHeader("Results for “${model.searched}”")
                            if (model.hiddenCount > 0) {
                                Text(
                                    "${model.hiddenCount} more this TV can't play are hidden (Options → Playback).",
                                    fontSize = 20.ptSp, color = Color.White.copy(alpha = 0.4f), modifier = Modifier.padding(bottom = 8.pt),
                                )
                            }
                        }
                    }
                    items(releases, key = { "t:" + it.id }) { release ->
                        ReleaseRow(release, model.isPlayable(release)) {
                            val api = TorrServerApi.from(c.http, c.settings) ?: return@ReleaseRow
                            val title = ReleaseName.display(release.title)
                            c.torrentQueue.enqueue(release.magnet, api, title)
                            c.coordinator.showRemoteStatus("Preparing “$title” — it's under Streaming at the top.")
                        }
                    }
                }
            }
            val nothingListed = queue.isEmpty() && others.isEmpty() && releases.isEmpty() &&
                ((recents.isEmpty() && watchItems.isEmpty()) || !model.canSearch)
            val status = when {
                model.isSearching -> null
                model.message != null -> model.message
                !model.canSearch -> if (nothingListed) "Add Prowlarr in Options → Torrent Streaming to search." else null
                model.query.isNotBlank() && model.query.trim() != model.searched -> "Press Search on the keyboard to look for “${model.query.trim()}”."
                model.searched.isNotEmpty() && releases.isEmpty() ->
                    if (model.hiddenCount > 0) "Nothing this TV can play for “${model.searched}” — ${model.hiddenCount} hidden (Options → Playback)."
                    else "Nothing found for “${model.searched}”."
                nothingListed -> "Search your Prowlarr indexers. What you pick streams through TorrServer."
                else -> null
            }
            if (status != null) {
                if (nothingListed) SearchStatus(status)
                else Text(
                    status, fontSize = 24.ptSp, color = Color.White.copy(alpha = 0.6f), textAlign = TextAlign.Center,
                    modifier = Modifier.align(Alignment.BottomCenter).padding(bottom = 40.pt)
                        .clip(RoundedCornerShape(12.pt)).background(Color.Black.copy(alpha = 0.7f))
                        .padding(horizontal = 24.pt, vertical = 12.pt),
                )
            }
        }
    }

    recentMenu?.let { term ->
        ActionMenu(
            listOf(MenuAction("remove", "Remove", "trash", destructive = true) { c.library.removeSearch(term, torrents = true) }),
            onDismiss = { recentMenu = null },
            title = term,
        )
    }
}

internal fun searchError(e: Exception) = (e as? com.futube.app.torrent.SearchFailure)?.message
    ?: "Search failed. Check Prowlarr in Options → Torrent Streaming."

@Composable
internal fun SearchProgress(modifier: Modifier = Modifier) {
    var elapsed by remember { mutableIntStateOf(0) }
    LaunchedEffect(Unit) { while (true) { delay(1000); elapsed++ } }
    Row(modifier, horizontalArrangement = Arrangement.spacedBy(18.pt), verticalAlignment = Alignment.CenterVertically) {
        Spinner(30)
        Text("Searching indexers   ·   ${elapsed}s   ·   Back to cancel", fontSize = 25.ptSp, color = FColors.secondary)
    }
}

private fun queuedActions(c: AppContainer, item: QueuedTorrent): List<MenuAction> = buildList {
    if (item.hash != null && item.file != null) add(MenuAction("play", "Play Now", "play.fill") { selectQueued(c, item) })
    add(MenuAction("remove", "Stop and Remove", "trash", destructive = true) {
        c.torrentQueue.remove(item.id, TorrServerApi.from(c.http, c.settings))
    })
}

/** A torrent already on the server goes through the queue too, so it's buffered before playing. */
private fun prepare(c: AppContainer, torrent: TorrServerApi.ServerTorrent) {
    val api = TorrServerApi.from(c.http, c.settings) ?: return
    c.torrentQueue.enqueue(torrent.magnet, api, ReleaseName.display(torrent.name))
}

// region Rows

private fun btih(magnet: String) = Regex("btih:([0-9a-zA-Z]+)", RegexOption.IGNORE_CASE).find(magnet)?.groupValues?.get(1)?.lowercase()

/** A row under Streaming: this TV's queue, or something else TorrServer is holding. */
private sealed interface Stream {
    val key: String

    data class Local(val item: QueuedTorrent) : Stream {
        override val key get() = btih(item.magnet) ?: item.id
    }

    data class Remote(val torrent: TorrServerApi.ServerTorrent) : Stream {
        override val key get() = torrent.hash.lowercase()
    }
}

private data class StreamCardModel(
    val title: String,
    val status: String,
    val icon: String,
    val busy: Boolean,
    val accent: Color,
    /** Downloaded share of the file, when known. */
    val progress: Float?,
    val detail: List<String>,
)

/** One of this TV's streams: state, buffer progress and the swarm's numbers. */
private fun QueuedTorrent.card(): StreamCardModel {
    val failed = state is QueuedTorrent.State.Failed
    return StreamCardModel(
        title = title,
        status = statusText,
        icon = when {
            failed -> "exclamationmark"
            isReady -> "play.fill"
            else -> "arrow.down"
        },
        busy = state == QueuedTorrent.State.Resolving,
        accent = when {
            failed -> FColors.orange
            isReady -> FColors.green
            else -> Color.White
        },
        progress = progress.takeIf { totalBytes > 0 }?.toFloat(),
        detail = buildList {
            stats?.let { s ->
                add("↓ ${s.downloadText}")
                add("${s.peers} peers · ${s.seeders} seeds")
            }
            if (totalBytes > 0) add("${formatBytes(bufferedBytes)} of ${formatBytes(totalBytes)}")
        },
    )
}

/** A torrent TorrServer holds that this TV isn't preparing — perhaps another TV is watching it. */
private fun TorrServerApi.ServerTorrent.card(): StreamCardModel = StreamCardModel(
    title = ReleaseName.display(name),
    status = if (isActive) "Active on TorrServer — select to watch here" else "On TorrServer · idle",
    icon = "server.rack",
    busy = false,
    accent = Color.White.copy(alpha = 0.7f),
    progress = null,
    detail = buildList {
        if (isActive) {
            add("↓ ${stats.downloadText}")
            add("${stats.peers} peers · ${stats.seeders} seeds")
        }
        if (sizeBytes > 0) add(formatBytes(sizeBytes))
    },
)

@Composable
private fun StreamCard(card: StreamCardModel, onLongClick: () -> Unit, onClick: () -> Unit) {
    FocusBox(onClick = onClick, onLongClick = onLongClick, focusedScale = 1.02f, modifier = Modifier.fillMaxWidth()) { focused ->
        val primary = if (focused) Color.Black else Color.White
        val secondary = if (focused) Color.Black.copy(alpha = 0.55f) else Color.White.copy(alpha = 0.55f)
        Row(
            Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(18.pt))
                .background(if (focused) Color.White else FColors.panel)
                .padding(horizontal = 26.pt, vertical = 20.pt),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(24.pt),
        ) {
            Box(
                Modifier.size(64.pt).clip(CircleShape)
                    .background(if (focused) Color.Black.copy(alpha = 0.08f) else Color.White.copy(alpha = 0.10f)),
                contentAlignment = Alignment.Center,
            ) {
                if (card.busy) Spinner(32) else Symbol(card.icon, 30.pt, if (focused) Color.Black else card.accent)
            }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(8.pt)) {
                Text(card.title, fontSize = 28.ptSp, fontWeight = FontWeight.SemiBold, color = primary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(card.status, fontSize = 22.ptSp, color = if (focused) secondary else card.accent.copy(alpha = 0.85f), maxLines = 1, overflow = TextOverflow.Ellipsis)
                card.progress?.let { progress ->
                    Box(
                        Modifier.padding(top = 4.pt).fillMaxWidth().height(8.pt).clip(CircleShape)
                            .background(if (focused) Color.Black.copy(alpha = 0.12f) else Color.White.copy(alpha = 0.15f)),
                    ) {
                        Box(
                            Modifier.fillMaxHeight().fillMaxWidth(progress.coerceIn(0f, 1f)).clip(CircleShape)
                                .background(if (focused) Color.Black else card.accent),
                        )
                    }
                }
            }
            if (card.detail.isNotEmpty()) {
                Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(6.pt)) {
                    for (line in card.detail) Text(line, fontSize = 20.ptSp, color = secondary, maxLines = 1)
                }
            }
        }
    }
}

private val darkGreen = Color(0xFF176B29)
private val darkOrange = Color(0xFF9E5200)

/** One torrent release: name plus quality, codec, size, health and indexer badges. */
@Composable
internal fun ReleaseRow(release: TorrentRelease, playable: Boolean, onClick: () -> Unit) {
    FocusBox(onClick = onClick, focusedScale = 1.02f, modifier = Modifier.fillMaxWidth()) { focused ->
        Column(
            Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(16.pt))
                .background(if (focused) Color.White else FColors.panel)
                .padding(horizontal = 28.pt, vertical = 18.pt),
            verticalArrangement = Arrangement.spacedBy(12.pt),
        ) {
            Text(release.title, fontSize = 26.ptSp, fontWeight = FontWeight.Medium, color = if (focused) Color.Black else Color.White, maxLines = 2, overflow = TextOverflow.Ellipsis)
            Row(horizontalArrangement = Arrangement.spacedBy(10.pt)) {
                Badge(release.quality.label, Color.White, Color.Black, focused)
                if (playable) Badge(release.codec.label, Color.White, Color.Black, focused)
                else Badge(release.codec.label, FColors.orange, darkOrange, focused)
                Badge(release.sizeText, Color.White, Color.Black, focused)
                if (release.isHealthy) Badge(release.healthText, FColors.green, darkGreen, focused)
                else Badge(release.healthText, FColors.orange, darkOrange, focused)
                Badge(release.indexer, Color.White.copy(alpha = 0.5f), Color.Black.copy(alpha = 0.5f), focused)
            }
        }
    }
}

@Composable
private fun Badge(text: String, tint: Color, focusedTint: Color, focused: Boolean) {
    Text(
        text, fontSize = 18.ptSp, fontWeight = FontWeight.SemiBold, color = if (focused) focusedTint else tint,
        modifier = Modifier
            .clip(RoundedCornerShape(8.pt))
            .background(if (focused) Color.Black.copy(alpha = 0.08f) else Color.White.copy(alpha = 0.10f))
            .padding(horizontal = 10.pt, vertical = 4.pt),
    )
}

// endregion
