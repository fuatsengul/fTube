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
class ScreenModels(c: AppContainer) {
    val home = HomeModel(c)
    val search = SearchModel(c)
    val torrents = TorrentSearchModel(c)
    /** What the open tab wants focused when focus comes in from the sidebar (tvOS's preferred
     *  focus); without one, focus goes to the tab's first control. */
    var preferredFocus: FocusRequester? = null
    var historyFilter by mutableStateOf("ALL")
    var savedFilter by mutableStateOf("saved")
    val historyFocus = GridFocusMemory()
    var optionsPage by mutableStateOf("server")
}

val LocalScreenModels = staticCompositionLocalOf<ScreenModels> { error("No ScreenModels") }

private data class ShellTab(val id: String, val title: String, val symbol: String)

/**
 * The app shell (tvOS `RootTabView` with the `.sidebarAdaptable` style): the selected tab fills
 * the screen with a small pill naming it top-left; Back, or Left from the content's edge, opens
 * the sidebar over it. Tabs follow focus in the sidebar, as on tvOS. Kids get a reduced set.
 */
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

    fun closeSidebar() {
        sidebarOpen = false
        focusContentTick++
    }

    // Root Back opens the sidebar; with the sidebar open it leaves the app, as Menu does on tvOS.
    // Registered before the tabs so their own Back handling takes precedence.
    BackHandler(enabled = !sidebarOpen) { sidebarOpen = true }
    BackHandler(enabled = sidebarOpen) { activity?.moveTaskToBack(true) }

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
    val autoReady = c.torrentQueue.items.firstOrNull { it.autoPlay && it.isReady }
    LaunchedEffect(autoReady?.id) { autoReady?.let { selectQueued(c, it) } }
    // A link arrived from the web page or a browser extension.
    LaunchedEffect(c.remote.request) {
        val request = c.remote.request ?: return@LaunchedEffect
        c.remote.request = null
        scope.launch { playRemote(c, request) }
    }
    val models = remember { ScreenModels(c) }
    LaunchedEffect(focusContentTick) {
        awaitFrame()
        val preferred = models.preferredFocus?.let { runCatching { it.requestFocus() }.isSuccess } ?: false
        if (!preferred) runCatching { contentRequester.requestFocus() }
    }
    // Back from a full-screen layer, focus normally returns to where it was (the played card).
    // When there was nowhere — a video opened by intent or from a phone — focus the tab instead
    // of leaving the first remote press to wake focus up.
    var contentHasFocus by remember { mutableStateOf(false) }
    val layerOpen = coordinator.session != null || coordinator.torrent != null || coordinator.channel != null
    LaunchedEffect(layerOpen) {
        if (layerOpen) return@LaunchedEffect
        repeat(3) { awaitFrame() }
        if (!contentHasFocus && !sidebarOpen) focusContentTick++
    }

    CompositionLocalProvider(LocalScreenModels provides models) {
    Box(Modifier.fillMaxSize().backdrop()) {
        // The selected tab.
        Box(
            Modifier
                .fillMaxSize()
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
                    "home" -> HomeScreen(c)
                    "channels" -> ChannelsScreen(c)
                    "search" -> SearchScreen(c)
                    "torrents" -> TorrentsScreen(c)
                    "saved" -> SavedScreen(c)
                    "history" -> HistoryScreen(c)
                    "options" -> OptionsScreen(c)
                }
            }
        }

        // The collapsed sidebar: a pill naming the tab.
        if (!sidebarOpen && selection != "profile") {
            val tab = tabs.firstOrNull { it.id == selection }
            if (tab != null) SidebarPill(tab)
        }

        // Only the screen-time pill and the torrent queue stay pinned top-right.
        Column(
            Modifier.align(Alignment.TopEnd).padding(end = (SAFE_X + 60).pt, top = 64.pt),
            horizontalAlignment = Alignment.End,
            verticalArrangement = Arrangement.spacedBy(12.pt),
        ) {
            ScreenTimePill(c.screenTime)
            // Torrents lists the queue itself; on Search it would cover the search bar.
            if (selection != "search" && selection != "torrents") TorrentQueueBanner(c)
        }

        if (sidebarOpen) {
            Sidebar(
                tabs = tabs,
                selection = selection,
                profileColor = profile.color,
                profileSymbol = profile.symbol,
                onFocusTab = { selection = it },
                onClose = ::closeSidebar,
            )
        }

        RemoteStatusToast(coordinator, Modifier.align(Alignment.BottomCenter))
    }
    }

    // Full-screen layers over the tabs.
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
private fun SidebarPill(tab: ShellTab) {
    Row(
        Modifier.padding(start = 40.pt, top = 52.pt),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.pt),
    ) {
        Text("⟨", fontSize = 30.ptSp, fontWeight = FontWeight.Bold, color = Color.White.copy(alpha = 0.8f))
        Row(
            Modifier
                .clip(CircleShape)
                .background(Color.White.copy(alpha = 0.08f))
                .border(1.pt, Color.White.copy(alpha = 0.06f), CircleShape)
                .padding(start = 14.pt, end = 22.pt, top = 10.pt, bottom = 10.pt),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.pt),
        ) {
            Symbol(tab.symbol, 34.pt, Color.White)
            Text(tab.title, fontSize = 30.ptSp, fontWeight = FontWeight.SemiBold, color = Color.White, maxLines = 1)
        }
    }
}

@Composable
private fun Sidebar(
    tabs: List<ShellTab>,
    selection: String,
    profileColor: Color,
    profileSymbol: String,
    onFocusTab: (String) -> Unit,
    onClose: () -> Unit,
) {
    val requesters = remember { tabs.associate { it.id to FocusRequester() } }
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
                        AndroidKeyEvent.KEYCODE_DPAD_RIGHT -> { if (e.type == KeyEventType.KeyDown) onClose(); true }
                        AndroidKeyEvent.KEYCODE_DPAD_LEFT -> true
                        else -> false
                    }
                },
            verticalArrangement = Arrangement.spacedBy(6.pt),
        ) {
            for (tab in tabs) {
                FocusBox(
                    onClick = onClose,
                    modifier = Modifier.fillMaxWidth().focusRequester(requesters.getValue(tab.id)),
                    onFocus = { if (it) onFocusTab(tab.id) },
                ) { focused ->
                    val tint = if (focused) Color.Black else Color.White
                    Row(
                        Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(20.pt))
                            .background(
                                when {
                                    focused -> Color.White
                                    tab.id == selection -> Color.White.copy(alpha = 0.14f)
                                    else -> Color.Transparent
                                },
                            )
                            .padding(horizontal = 18.pt, vertical = 14.pt),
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
                            Box(Modifier.size(44.pt), contentAlignment = Alignment.Center) { Symbol(tab.symbol, 34.pt, tint) }
                        }
                        Text(
                            tab.title, fontSize = TvFont.callout.ptSp, fontWeight = FontWeight.SemiBold, color = tint,
                            maxLines = 1, overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }
        }
    }
    LaunchedEffect(Unit) {
        awaitFrame()
        runCatching { requesters[selection]?.requestFocus() }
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

/**
 * Top-right list of torrents being prepared in the background (tvOS `TorrentQueueBanner`). Select
 * a ready one to play it, a failed one to dismiss it; long-press to remove.
 */
@Composable
fun TorrentQueueBanner(c: AppContainer) {
    val items = c.torrentQueue.items
    if (items.isEmpty()) return
    var menuFor by remember { mutableStateOf<QueuedTorrent?>(null) }
    Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(10.pt)) {
        for (item in items) {
            key(item.id) {
                TorrentQueueRow(item, onLongClick = { menuFor = item }) { selectQueued(c, item) }
            }
        }
    }
    menuFor?.let { item ->
        ActionMenu(
            listOf(MenuAction("remove", "Remove from queue", "trash", destructive = true) {
                c.torrentQueue.remove(item.id, TorrServerApi.from(c.http, c.settings))
            }),
            onDismiss = { menuFor = null },
            title = item.title,
        )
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
            fileIndex = file.id, incognito = item.incognito,
        ),
    )
    c.torrentQueue.handOff(item.id)
}

@Composable
fun TorrentQueueRow(item: QueuedTorrent, modifier: Modifier = Modifier, onLongClick: () -> Unit, onClick: () -> Unit) {
    FocusBox(onClick = onClick, onLongClick = onLongClick, modifier = modifier, focusedScale = 1.04f) { focused ->
        val failed = item.state is QueuedTorrent.State.Failed
        val tint = when {
            failed -> FColors.orange
            item.isReady -> FColors.green
            else -> Color.White
        }
        Row(
            Modifier
                .widthIn(max = 640.pt)
                .clip(CircleShape)
                .background(if (focused) Color.White else Color.Black.copy(alpha = 0.55f))
                .border(1.pt, Color.White.copy(alpha = if (focused) 0f else 0.12f), CircleShape)
                .padding(start = 10.pt, end = 22.pt, top = 9.pt, bottom = 9.pt),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.pt),
        ) {
            Box(
                Modifier.size(40.pt).clip(CircleShape)
                    .background(if (focused) Color.Black.copy(alpha = 0.10f) else Color.White.copy(alpha = 0.15f)),
                contentAlignment = Alignment.Center,
            ) {
                if (item.state == QueuedTorrent.State.Resolving) Spinner(22)
                else Symbol(
                    when {
                        failed -> "exclamationmark"
                        item.isReady -> "play.fill"
                        else -> "arrow.down"
                    },
                    22.pt, if (focused) Color.Black else tint,
                )
            }
            Text(
                item.title, fontSize = 24.ptSp, fontWeight = FontWeight.Bold,
                color = if (focused) Color.Black else Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f, fill = false),
            )
            Text(
                item.statusText, fontSize = 20.ptSp, maxLines = 1, overflow = TextOverflow.Ellipsis,
                color = if (focused) Color.Black.copy(alpha = 0.55f) else Color.White.copy(alpha = 0.55f),
            )
        }
    }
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
            c.torrentQueue.enqueue(kind.magnet, api, kind.title ?: "Torrent", request.incognito, kind.autoPlay)
        }
    }
}
