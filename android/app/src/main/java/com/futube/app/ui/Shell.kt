package com.futube.app.ui

import android.app.Activity
import android.view.KeyEvent as AndroidKeyEvent
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusDirection
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.foundation.focusGroup
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.tv.material3.Text
import com.futube.app.AppContainer
import com.futube.app.data.Video
import com.futube.app.data.WatchItem
import com.futube.app.player.PlayerScreen
import com.futube.app.player.TorrentPlayerScreen
import com.futube.app.remote.RemotePlayRequest
import com.futube.app.torrent.QueuedTorrent
import com.futube.app.torrent.TorrServerApi
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.android.awaitFrame
import kotlinx.coroutines.launch

/**
 * Per-profile state of the tabs, kept by the shell so switching tabs or coming back from
 * playback leaves each one as it was — tvOS keeps every tab's view alive in its `TabView`.
 */
class ScreenModels(c: AppContainer, val openMenu: () -> Unit) {
    val home = HomeModel(c)
    val movies = CatalogModel()
    val shows = CatalogModel()
    val shelves = ShelfState()
    var details by mutableStateOf<WatchItem?>(null)
    val search = SearchModel(c)
    val torrents = TorrentSearchModel(c)
    /** What the open tab wants focused when focus comes in from the sidebar (tvOS's preferred
     *  focus); without one, focus goes to the tab's first control. */
    var preferredFocus: FocusRequester? = null
    var historyFilter by mutableStateOf("ALL")
    var savedFilter by mutableStateOf("saved")
    val historyFocus = GridFocusMemory()
    val savedFocus = GridFocusMemory()
    var optionsPage by mutableStateOf("server")
}

val LocalScreenModels = staticCompositionLocalOf<ScreenModels> { error("No ScreenModels") }

private data class ShellTab(val id: String, val title: String, val symbol: String)

/** The collapsed rail is visual only. Opening it never resizes the content or moves its focus. */
private const val RAIL_WIDTH = 112

@Composable
fun RootShell(c: AppContainer, initialTab: String = "home") {
    val profile = c.profiles.current ?: return
    val isChild = profile.isChild
    val coordinator = c.coordinator
    val scope = rememberCoroutineScope()
    val activity = LocalContext.current as? Activity

    val tabs = buildList {
        add(ShellTab("profile", profile.name, "person.crop.circle"))
        add(ShellTab("home", "Home", "house.fill"))
        if (!isChild) {
            add(ShellTab("movies", "Movies", "film"))
            add(ShellTab("shows", "Shows", "tv"))
            add(ShellTab("personal", "For You", "sparkles"))
        }
        add(ShellTab("channels", "Channels", "person.2.fill"))
        if (!isChild || c.profiles.childSearchEnabled) add(ShellTab("search", "Search", "magnifyingglass"))
        if (!isChild && c.settings.torrentStreamingConfigured) add(ShellTab("torrents", "Torrents", "arrow.down.circle"))
        add(ShellTab("saved", "Saved", "bookmark.fill"))
        if (!isChild) {
            add(ShellTab("history", "History", "clock.arrow.circlepath"))
            add(ShellTab("options", "Options", "gearshape.fill"))
        }
    }
    var selection by remember { mutableStateOf(initialTab.takeIf { id -> tabs.any { it.id == id } } ?: "home") }
    var sidebarOpen by remember { mutableStateOf(false) }
    var focusContentTick by remember { mutableIntStateOf(1) }
    val contentRequester = remember { FocusRequester() }
    val focusManager = LocalFocusManager.current

    fun navigate(id: String) {
        selection = id
        sidebarOpen = false
        focusContentTick++
    }

    LaunchedEffect(tabs) {
        if (tabs.none { it.id == selection }) navigate("home")
    }

    // Child pages handle editors, results and filters before Back reaches the rail.
    BackHandler(enabled = !sidebarOpen) { sidebarOpen = true }

    // A kids profile must never be remote-controllable: a pushed link would sail straight past
    // the approved-channel allowlist.
    LaunchedEffect(isChild, c.settings.remoteEnabled, c.settings.torrServerUrl) {
        c.remote.isAccepting = !isChild
        c.remote.acceptsMagnets = !isChild && c.settings.torrentStreamingConfigured
        c.remote.setEnabled(c.settings.remoteEnabled && !isChild)
    }
    LaunchedEffect(Unit) {
        coordinator.dropTorrentOnServer = { hash ->
            TorrServerApi.from(c.http, c.settings)?.let { api -> c.scope.launch { api.remove(hash) } }
        }
    }
    // A torrent item was chosen from history or Saved.
    LaunchedEffect(coordinator.torrentToResolve) {
        val video = coordinator.torrentToResolve ?: return@LaunchedEffect
        coordinator.torrentToResolve = null
        scope.launch { replayTorrent(c, video) }
    }
    // A torrent sent from the web UI plays by itself as soon as enough is buffered.
    val autoReady = if (isChild) null else c.torrentQueue.items.firstOrNull { it.autoPlay && it.isReady }
    LaunchedEffect(autoReady?.id) { autoReady?.let { selectQueued(c, it) } }
    // A link arrived from the web page or a browser extension.
    LaunchedEffect(c.remote.request) {
        val request = c.remote.request ?: return@LaunchedEffect
        c.remote.request = null
        if (!isChild) scope.launch { playRemote(c, request) }
    }
    val models = remember { ScreenModels(c) { sidebarOpen = true } }
    LaunchedEffect(c.settings.syncUrl, isChild) {
        if (!isChild && c.sync.isEnabled && c.watchList.needsArtwork) {
            try {
                c.sync.restoreArtwork(c.watchList)
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                // Local titles remain usable offline. Retry next time this profile opens.
            }
        }
    }
    LaunchedEffect(focusContentTick, selection) {
        awaitFrame()
        if (sidebarOpen) return@LaunchedEffect
        val preferred = models.preferredFocus?.let { runCatching { it.requestFocus() }.getOrDefault(false) } ?: false
        if (!preferred) runCatching { contentRequester.requestFocus() }
    }
    // Back from a full-screen layer, focus normally returns to where it was (the played card).
    // When there was nowhere — a video opened by intent or from a phone — focus the tab instead
    // of leaving the first remote press to wake focus up.
    var contentHasFocus by remember { mutableStateOf(false) }
    val layerOpen = models.details != null || coordinator.menu != null || coordinator.session != null || coordinator.torrent != null || coordinator.channel != null
    LaunchedEffect(layerOpen, contentHasFocus, sidebarOpen) {
        if (layerOpen || contentHasFocus || sidebarOpen) return@LaunchedEffect
        repeat(3) { awaitFrame() }
        if (!contentHasFocus && !sidebarOpen) focusContentTick++
    }

    CompositionLocalProvider(LocalScreenModels provides models) {
    Box(Modifier.fillMaxSize().backdrop()) {
        // The selected tab.
        Box(
            Modifier
                .fillMaxSize()
                .padding(start = RAIL_WIDTH.pt, top = if (c.screenTime.isTracked) 72.pt else 0.pt)
                .focusRequester(contentRequester)
                .onFocusChanged { contentHasFocus = it.hasFocus }
                .onKeyEvent { e ->
                    // Left past the content's edge opens the sidebar.
                    if (e.type != KeyEventType.KeyDown || e.nativeKeyEvent.keyCode != AndroidKeyEvent.KEYCODE_DPAD_LEFT) return@onKeyEvent false
                    if (!focusManager.moveFocus(FocusDirection.Left)) sidebarOpen = true
                    true
                },
        ) {
            key(selection) {
                when (selection) {
                    "profile" -> ProfilePicker(c, autoFocus = false) { selection = "home"; focusContentTick++ }
                    "home" -> if (isChild) HomeScreen(c) else ShelfHome(c, ::navigate)
                    "movies", "shows" -> if (!isChild) CatalogScreen(c, selection == "shows")
                    "personal" -> HomeScreen(c)
                    "channels" -> ChannelsScreen(c)
                    "search" -> SearchScreen(c)
                    "torrents" -> TorrentsScreen(c)
                    "saved" -> SavedScreen(c)
                    "history" -> HistoryScreen(c)
                    "options" -> OptionsScreen(c)
                }
            }
        }

        val queue = if (isChild) emptyList() else c.torrentQueue.items
        NavigationRail(tabs, selection, profile.color, profile.symbol, queue)
        if (c.screenTime.isTracked) {
            Box(Modifier.align(Alignment.TopEnd).padding(end = SAFE_X.pt, top = 16.pt)) {
                ScreenTimePill(c.screenTime)
            }
        }

        if (sidebarOpen) {
            // A separate focus root prevents arrows from escaping into the grid behind the drawer.
            FullScreenLayer(onDismiss = { sidebarOpen = false }, dim = .32f) {
                Sidebar(
                    tabs = tabs + ShellTab("exit", "Exit fTube", "arrow.uturn.backward"),
                    selection = selection,
                    profileColor = profile.color,
                    profileSymbol = profile.symbol,
                    queue = queue,
                    onSelect = { id ->
                        sidebarOpen = false
                        when (id) {
                            "exit" -> activity?.moveTaskToBack(true)
                            selection -> Unit
                            else -> navigate(id)
                        }
                    },
                )
            }
        }

        RemoteStatusToast(coordinator, Modifier.align(Alignment.BottomCenter))
    }
    }

    // Full-screen layers over the tabs.
    if (!isChild) models.details?.let { item ->
        FullScreenLayer(onDismiss = { models.details = null }) {
            TitleDetails(c, item) { models.details = null }
        }
    }
    coordinator.channel?.let { channel ->
        FullScreenLayer(onDismiss = { coordinator.channel = null }) {
            ChannelVideosScreen(c, channel) { coordinator.channel = null }
        }
    }
    coordinator.session?.let { session ->
        key(session.id) {
            FullScreenLayer(onDismiss = { coordinator.session = null }) {
                PlayerScreen(c, session) { coordinator.session = null }
            }
        }
    }
    coordinator.torrent?.let { playback ->
        key(playback.id) {
            FullScreenLayer(onDismiss = { coordinator.torrent = null }) {
                TorrentPlayerScreen(c, playback) { coordinator.torrent = null }
            }
        }
    }
    ContextMenuHost(coordinator)
}

@Composable
private fun NavigationRail(
    tabs: List<ShellTab>, selection: String, profileColor: Color, profileSymbol: String,
    queue: List<QueuedTorrent>,
) {
    Column(
        Modifier.width(RAIL_WIDTH.pt).fillMaxHeight().background(FColors.canvas).padding(start = 16.pt),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(14.pt, Alignment.CenterVertically),
    ) {
        for (tab in tabs) {
            val current = tab.id == selection
            Box(Modifier.size(64.pt).clip(RoundedCornerShape(20.pt))
                .background(if (current) FColors.panel else Color.Transparent),
                contentAlignment = Alignment.Center) {
                if (tab.id == "profile") {
                    Box(Modifier.size(40.pt).clip(CircleShape).background(profileColor), contentAlignment = Alignment.Center) {
                        Symbol(profileSymbol, 25.pt, Color.White)
                    }
                } else {
                    Symbol(tab.symbol, 32.pt, if (current) FColors.highlight else FColors.secondary.copy(.77f))
                }
                if (tab.id == "torrents" && queue.isNotEmpty()) {
                    Box(Modifier.align(Alignment.TopEnd).padding(7.pt).size(12.pt).clip(CircleShape)
                        .background(queueTint(queue)))
                }
            }
        }
    }
}

private fun queueTint(queue: List<QueuedTorrent>) = when {
    queue.any { it.isReady } -> FColors.green
    queue.any { it.state is QueuedTorrent.State.Failed } -> FColors.orange
    else -> FColors.highlight
}

@Composable
private fun Sidebar(
    tabs: List<ShellTab>,
    selection: String,
    profileColor: Color,
    profileSymbol: String,
    queue: List<QueuedTorrent>,
    onSelect: (String) -> Unit,
) {
    // Moving past a tab never mounts its screen or triggers a network request.
    val requesters = remember(tabs) { tabs.associate { it.id to FocusRequester() } }
    var highlighted by remember(tabs) { mutableStateOf(selection) }
    Box(Modifier.fillMaxSize()) {
        Box(
            Modifier.fillMaxHeight().width(1000.pt)
                .background(Brush.horizontalGradient(listOf(Color.Black.copy(alpha = 0.75f), Color.Transparent))),
        )
        Column(
            Modifier
                .padding(start = 40.pt, top = 40.pt, bottom = 40.pt)
                .width(460.pt)
                .fillMaxHeight()
                .clip(RoundedCornerShape(36.pt))
                .background(GlassColor)
                .border(1.pt, Color.White.copy(alpha = 0.08f), RoundedCornerShape(36.pt))
                .padding(18.pt)
                // Its own focus group, so Up/Down move between tabs rather than to whatever
                // content lies under the panel; nothing leaves it except Right and Select.
                .focusProperties { onExit = { cancelFocusChange() } }
                .focusGroup()
                .onPreviewKeyEvent { e ->
                    when (e.nativeKeyEvent.keyCode) {
                        AndroidKeyEvent.KEYCODE_DPAD_RIGHT -> { if (e.type == KeyEventType.KeyDown && highlighted != "exit") onSelect(highlighted); true }
                        AndroidKeyEvent.KEYCODE_DPAD_LEFT -> true
                        else -> false
                    }
                },
            verticalArrangement = Arrangement.spacedBy(6.pt),
        ) {
            Box(Modifier.padding(start = 18.pt, top = 12.pt, bottom = 22.pt)) { FTubeLogo(40) }
            for (tab in tabs) {
                FocusBox(
                    onClick = { onSelect(tab.id) },
                    modifier = Modifier.fillMaxWidth().focusRequester(requesters.getValue(tab.id)),
                    onFocus = { if (it) highlighted = tab.id },
                ) { focused ->
                    val tint = if (focused) Color.Black else Color.White
                    Row(
                        Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(20.pt))
                            .background(
                                when {
                                    focused -> Color.White
                                    tab.id == selection -> FColors.selected
                                    else -> Color.Transparent
                                },
                            )
                            .padding(horizontal = 18.pt, vertical = 11.pt),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(18.pt),
                    ) {
                        if (tab.id == "profile") {
                            Box(
                                Modifier.size(44.pt).clip(CircleShape)
                                    .background(Brush.linearGradient(listOf(profileColor, profileColor.copy(alpha = 0.6f)))),
                                contentAlignment = Alignment.Center,
                            ) { Symbol(profileSymbol, 24.pt, Color.White) }
                        } else {
                            Box(Modifier.size(44.pt), contentAlignment = Alignment.Center) { Symbol(tab.symbol, 34.pt, if (!focused && tab.id == selection) FColors.highlight else tint) }
                        }
                        Text(
                            tab.title, fontSize = 29.ptSp, fontWeight = FontWeight.SemiBold, color = tint,
                            maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f),
                        )
                        if (tab.id == "torrents" && queue.isNotEmpty()) {
                            val ready = queue.count { it.isReady }
                            Text(if (ready > 0) "$ready ready" else "${queue.size} queued", fontSize = 22.ptSp,
                                color = if (focused) FColors.canvas else queueTint(queue))
                        }
                    }
                }
            }
        }
    }
    LaunchedEffect(tabs, selection) {
        requesters[selection]?.requestFocus()
    }
}

/** Progress or failure of a pushed link, or any other toast. */
@Composable
private fun RemoteStatusToast(coordinator: PlaybackCoordinator, modifier: Modifier) {
    val status = coordinator.remoteStatus
    AnimatedVisibility(status != null, modifier = modifier, enter = fadeIn(), exit = fadeOut()) {
        val shown = remember { mutableStateOf(status) }
        if (status != null) shown.value = status
        val s = shown.value ?: return@AnimatedVisibility
        Row(
            Modifier
                .padding(bottom = 80.pt)
                .widthIn(max = 1500.pt)
                .clip(CircleShape)
                .background(Color.Black.copy(alpha = 0.85f))
                .border(1.pt, Color.White.copy(alpha = 0.2f), CircleShape)
                .padding(horizontal = 36.pt, vertical = 22.pt),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(16.pt),
        ) {
            if (s.isError) Symbol("exclamationmark.triangle.fill", 38.pt, FColors.orange) else Spinner(38)
            Text(s.message, fontSize = TvFont.headline.ptSp, color = Color.White, maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
    }
}

fun selectQueued(c: AppContainer, item: QueuedTorrent) {
    val api = TorrServerApi.from(c.http, c.settings)
    if (item.state is QueuedTorrent.State.Failed) {
        c.torrentQueue.remove(item.id, api)
        return
    }
    // Playable as soon as there's a file, even mid-buffer — waiting is a choice.
    val hash = item.hash ?: return
    val file = item.file ?: return
    if (api == null) return
    c.coordinator.playTorrent(
        TorrentPlayback(
            hash = hash, url = api.streamUrl(hash, file), title = item.title, fileName = file.name,
            serverUrl = c.settings.torrServerUrl, fileSizeBytes = file.lengthBytes, magnet = item.magnet,
            fileIndex = file.id, incognito = item.incognito, startAt = item.startAt,
        ),
    )
    c.torrentQueue.handOff(item.id)
}

/**
 * Re-opens a torrent from the library. The file may still be cached on the server, in which case
 * this is immediate; otherwise the magnet is re-added and we wait for peers.
 */
private suspend fun replayTorrent(c: AppContainer, video: Video) {
    val ref = video.torrent ?: return
    val coordinator = c.coordinator
    val api = TorrServerApi.from(c.http, c.settings) ?: run {
        coordinator.showRemoteStatus("Torrent streaming isn't set up in Options.", isError = true)
        return
    }
    coordinator.showRemoteStatus("Opening ${video.title}…", sticky = true)
    try {
        val torrent = api.openTorrent(ref.magnet)
        // Prefer the exact file that was watched; fall back to the main video.
        val file = torrent.files.firstOrNull { it.id == ref.fileIndex } ?: torrent.primaryVideo
        if (file == null) {
            coordinator.showRemoteStatus("That file isn't in the torrent any more.", isError = true)
            return
        }
        coordinator.remoteStatus = null
        coordinator.playTorrent(
            TorrentPlayback(
                hash = torrent.hash, url = api.streamUrl(torrent.hash, file), title = video.title, fileName = file.name,
                serverUrl = c.settings.torrServerUrl, fileSizeBytes = file.lengthBytes, magnet = ref.magnet,
                fileIndex = file.id, subtitleFileId = ref.subtitleFileId,
            ),
        )
    } catch (e: CancellationException) {
        throw e
    } catch (_: Exception) {
        coordinator.showRemoteStatus("Couldn't reopen this — the torrent may have no seeders now.", isError = true)
    }
}

/** Turns a pushed link into real playback. */
private suspend fun playRemote(c: AppContainer, request: RemotePlayRequest) {
    when (val kind = request.kind) {
        is RemotePlayRequest.Kind.YouTube -> {
            val start = kind.startSeconds?.toDouble()
            val placeholder = Video(id = kind.videoId, title = "Loading…", author = "", authorId = "", lengthSeconds = 0)
            // Fetching details first gives the player, history and the session a proper title.
            val video = try {
                c.api()?.videoDetails(kind.videoId)?.video ?: placeholder
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                placeholder   // let the player try anyway
            }
            c.coordinator.play(video, start, request.incognito)
        }
        is RemotePlayRequest.Kind.Magnet -> {
            // Queued rather than blocking: finding peers can take most a minute.
            val api = TorrServerApi.from(c.http, c.settings) ?: run {
                c.coordinator.showRemoteStatus("Torrent streaming isn't set up in Options.", isError = true)
                return
            }
            c.torrentQueue.enqueue(kind.magnet, api, kind.title ?: "Torrent", request.incognito, kind.autoPlay, kind.fileIndex, kind.startAt)
        }
    }
}
