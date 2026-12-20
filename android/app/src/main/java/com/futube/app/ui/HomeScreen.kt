package com.futube.app.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextAlign
import androidx.tv.material3.Text
import coil3.SingletonImageLoader
import coil3.request.ImageRequest
import com.futube.app.AppContainer
import com.futube.app.data.Video
import com.futube.app.data.canContinue
import com.futube.app.data.deduplicatedById
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope

/** One Home category. Only a *description* of what to show — its videos load when it's selected. */
internal data class HomeSection(val id: String, val title: String, val symbol: String, val group: Group, val kind: Kind) {
    enum class Group { MAIN, BECAUSE, CHANNELS }
    sealed interface Kind {
        /** Everything watched, most recent first; half-watched ones carry their progress bar. */
        data object RecentlyWatched : Kind
        data object ContinueWatching : Kind
        data object Recommended : Kind
        data class Because(val videoId: String) : Kind
        data class ChannelK(val id: String) : Kind
    }
}

/**
 * Home's state, kept by the shell for the life of the profile so switching tabs and coming back
 * from playback keeps every loaded category and your place in it (tvOS `HomeView`'s @State).
 */
class HomeModel(private val c: AppContainer) {
    private var sections by mutableStateOf<List<HomeSection>>(emptyList())
    var menu by mutableStateOf<List<CategorySection>>(emptyList()); private set
    var selectedId by mutableStateOf("")
    /** Videos per category, filled in as categories are opened and kept across menu rebuilds. */
    val loaded = mutableStateMapOf<String, List<Video>>()
    /** Categories still shown but out of date, refreshed quietly underneath. */
    private val stale = mutableSetOf<String>()
    val gridFocus = GridFocusMemory()
    private val loading = mutableSetOf<String>()
    private var lastHistory: List<Video> = emptyList()

    val isEmpty get() = sections.isEmpty()

    private val library get() = c.library
    private val isChild get() = c.profiles.current?.isChild == true

    /** Rebuilds the menu when the profile or library changes; loaded content survives it. */
    val reloadKey
        get() = listOf(
            c.settings.serverUrl, c.profiles.current, c.profiles.approvedChannels,
            library.followed, library.blockedChannels, library.blockedVideoIds,
            library.history, continuing.map { it.id },
        )

    private val continuing: List<Video>
        get() = filtered(if (isChild) kidsHistory else library.history)
            .filter { it.canContinue(library.resumePositions[it.id]) }

    internal fun section(id: String) = sections.firstOrNull { it.id == id }

    /** Built from what's already on the device, so it appears immediately. */
    fun buildMenu() {
        val built = mutableListOf<HomeSection>()
        if (continuing.isNotEmpty()) {
            built += HomeSection("continue", "Continue Watching", "play.fill", HomeSection.Group.MAIN, HomeSection.Kind.ContinueWatching)
        }
        if (isChild) {
            if (kidsHistory.isNotEmpty()) {
                built += HomeSection("recent", "Watch Again", "clock.arrow.circlepath", HomeSection.Group.MAIN, HomeSection.Kind.RecentlyWatched)
            }
            for (channel in c.profiles.approvedChannels) {
                built += HomeSection("channel:${channel.id}", channel.name, "person.2.fill", HomeSection.Group.CHANNELS, HomeSection.Kind.ChannelK(channel.id))
            }
            return apply(built)
        }
        if (library.history.isNotEmpty()) {
            built += HomeSection("recent", "Recently Watched", "clock.arrow.circlepath", HomeSection.Group.MAIN, HomeSection.Kind.RecentlyWatched)
        }
        if (library.youtubeHistory.isNotEmpty()) {
            built += HomeSection("recommended", "Recommended for You", "sparkles", HomeSection.Group.MAIN, HomeSection.Kind.Recommended)
        }
        for (watched in library.youtubeHistory.take(4)) {
            built += HomeSection("because:${watched.id}", shortTitle(watched.title), "wand.and.stars", HomeSection.Group.BECAUSE, HomeSection.Kind.Because(watched.id))
        }
        val channels = library.followed.ifEmpty { library.watchedChannels }
        for (channel in channels.take(12)) {
            built += HomeSection("channel:${channel.id}", channel.name, "person.2.fill", HomeSection.Group.CHANNELS, HomeSection.Kind.ChannelK(channel.id))
        }
        apply(built)
    }

    /** Installs a freshly built menu without throwing away what's already loaded. */
    private fun apply(built: List<HomeSection>) {
        sections = built
        menu = buildList {
            built.filter { it.group == HomeSection.Group.MAIN }.takeIf { it.isNotEmpty() }?.let { add(CategorySection(null, it.map(::item), id = "main")) }
            built.filter { it.group == HomeSection.Group.BECAUSE }.takeIf { it.isNotEmpty() }?.let { add(CategorySection("Because You Watched", it.map(::item))) }
            built.filter { it.group == HomeSection.Group.CHANNELS }.takeIf { it.isNotEmpty() }?.let { add(CategorySection("Channels", it.map(::item))) }
        }

        val historyChanged = library.history != lastHistory
        lastHistory = library.history

        val kept = mutableMapOf<String, List<Video>>()
        for (section in built) {
            // Lists the library can produce are recomputed in place, so an erased video drops
            // out at once without the grid blanking to a spinner.
            val local = localVideos(section.kind)
            if (local != null) {
                kept[section.id] = local
                stale.remove(section.id)
            } else {
                loaded[section.id]?.let { existing ->
                    kept[section.id] = existing
                    if (historyChanged && section.kind == HomeSection.Kind.Recommended) stale.add(section.id)
                }
            }
        }
        loaded.keys.retainAll(kept.keys)
        loaded.putAll(kept)
        gridFocus.keepOnly(built.map { it.id }.toSet())
        if (built.none { it.id == selectedId }) selectedId = built.firstOrNull()?.id ?: ""
    }

    private fun item(s: HomeSection) = CategoryItem(s.id, s.title, s.symbol)

    private fun localVideos(kind: HomeSection.Kind): List<Video>? = when (kind) {
        HomeSection.Kind.ContinueWatching -> continuing
        HomeSection.Kind.RecentlyWatched -> filtered(if (isChild) kidsHistory else library.history)
        is HomeSection.Kind.Because -> storedRelated(kind.videoId)?.let(::filtered)
        HomeSection.Kind.Recommended -> localRecommendations()
        is HomeSection.Kind.ChannelK -> null
    }

    /** Fetches one category's videos, once — or again if it's gone stale. */
    suspend fun loadIfNeeded(id: String, prefetching: Boolean = false) {
        val section = section(id) ?: return
        val needsRefresh = id in stale
        if ((loaded[id] != null && !needsRefresh) || id in loading) return
        loading += id
        try {
            val videos = when (val kind = section.kind) {
                HomeSection.Kind.RecentlyWatched, HomeSection.Kind.ContinueWatching -> localVideos(kind).orEmpty()
                HomeSection.Kind.Recommended -> recommendations()
                is HomeSection.Kind.Because -> related(kind.videoId)
                is HomeSection.Kind.ChannelK -> {
                    val api = c.api() ?: return
                    filtered(runCatching { api.channelVideos(kind.id).videos }.getOrElse { if (it is CancellationException) throw it; emptyList() })
                }
            }
            loaded[id] = videos
            stale.remove(id)
            // Warm the images so the grid paints complete rather than tile by tile.
            prefetch(videos.take(if (prefetching) 8 else 16).mapNotNull { it.thumbnailUrl })
        } finally {
            loading -= id
        }
    }

    /** Loads the categories either side, so stepping up or down shows a finished grid. */
    suspend fun prefetchNeighbours(id: String) {
        val index = sections.indexOfFirst { it.id == id }.takeIf { it >= 0 } ?: return
        for (i in listOf(index - 1, index + 1)) {
            val neighbour = sections.getOrNull(i) ?: continue
            if (loaded[neighbour.id] == null) loadIfNeeded(neighbour.id, prefetching = true)
        }
    }

    private fun prefetch(urls: List<String>) {
        val loader = SingletonImageLoader.get(c.context)
        for (url in urls) loader.enqueue(ImageRequest.Builder(c.context).data(url).build())
    }

    /** Pools recommendations across recent watches, ranked by how many suggest each video. */
    private suspend fun recommendations(): List<Video> = coroutineScope {
        val lists = library.youtubeHistory.take(8).map { v -> async { related(v.id, ranked = false) } }.awaitAll()
        rank(lists)
    }

    private fun localRecommendations(): List<Video>? {
        val lists = library.youtubeHistory.take(8).map { storedRelated(it.id) ?: return null }
        return rank(lists)
    }

    /** Ranks suggestions by how many recent watches put them forward, minus anything watched. */
    private fun rank(lists: List<List<Video>>): List<Video> {
        val watched = library.history.map { it.id }.toSet()
        data class Score(val video: Video, val count: Int, val order: Int)
        val score = LinkedHashMap<String, Score>()
        lists.forEachIndexed { index, list ->
            for (video in list) {
                if (video.id in watched) continue
                val existing = score[video.id]
                score[video.id] = existing?.copy(count = existing.count + 1) ?: Score(video, 1, index)
            }
        }
        val ordered = score.values.sortedWith(compareByDescending<Score> { it.count }.thenBy { it.order }).map { it.video }
        return filtered(ordered)
    }

    /** Related videos for one watch — from what history stores, else fetched. */
    private suspend fun related(videoId: String, ranked: Boolean = true): List<Video> {
        // A torrent id must never reach the Invidious API.
        if (videoId.startsWith("torrent:")) return emptyList()
        storedRelated(videoId)?.let { return if (ranked) filtered(it) else it }
        val api = c.api() ?: return emptyList()
        val related = try {
            api.videoDetails(videoId).video.related
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            return emptyList()
        }
        return if (ranked) filtered(related) else related
    }

    /** A kids profile's history, limited to channels still approved. */
    private val kidsHistory: List<Video>
        get() {
            val approved = c.profiles.approvedChannels.map { it.id }.toSet()
            return library.history.filter { it.authorId in approved }
        }

    private fun storedRelated(videoId: String): List<Video>? {
        if (videoId.startsWith("torrent:")) return null
        return library.history.firstOrNull { it.id == videoId }?.related?.takeIf { it.isNotEmpty() }
    }

    private fun filtered(videos: List<Video>) = library.removingBlocked(videos.deduplicatedById())

    private fun shortTitle(title: String): String {
        val trimmed = title.trim()
        return if (trimmed.length <= 34) trimmed else trimmed.take(34) + "…"
    }
}

@Composable
fun HomeScreen(c: AppContainer) {
    val model = LocalScreenModels.current.home
    val reloadKey = model.reloadKey
    LaunchedEffect(reloadKey) { model.buildMenu() }

    if (model.isEmpty) {
        if (c.profiles.current?.isChild == true) {
            StatusView(
                "figure.child", "Nothing here yet",
                "A grown-up can add channels in Options → Parental Controls, and they'll show up here.",
                // tvOS centres it in the space below the top chrome.
                modifier = Modifier.padding(top = 60.pt), openMenu = LocalScreenModels.current.openMenu,
            )
        } else {
            Box(Modifier.fillMaxSize().padding(top = 60.pt), contentAlignment = Alignment.Center) {
                Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(30.pt)) {
                    FTubeLogo(70)
                    Text(
                        "Play a video to start getting recommendations in For You.",
                        fontSize = TvFont.body.ptSp, color = FColors.secondary, textAlign = TextAlign.Center,
                        modifier = Modifier.widthIn(max = 820.pt),
                    )
                    CardButton("Open menu", LocalScreenModels.current.openMenu, symbol = "chevron.left")
                }
            }
        }
        return
    }

    CategoryLayout(model.menu, model.selectedId, onSelect = { model.selectedId = it },
        heading = if (c.profiles.current?.isChild == true) "Home" else "For You") { id ->
        val section = model.section(id) ?: return@CategoryLayout
        val videos = model.loaded[id]
        when {
            videos == null -> StatusView(section.symbol, "Loading…", isLoading = true)
            videos.isEmpty() -> StatusView(section.symbol, "Nothing here")
            else -> VideoGrid(videos, c, focusMemory = model.gridFocus, focusKey = id) { c.coordinator.play(it) }
        }
        LaunchedEffect(id) {
            model.loadIfNeeded(id)
            model.prefetchNeighbours(id)
        }
    }
}
