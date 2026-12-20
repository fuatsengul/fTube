package com.futube.app.ui

import android.content.Intent
import android.speech.RecognizerIntent
import android.view.KeyEvent as AndroidKeyEvent
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyGridState
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusDirection
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.tv.material3.Text
import com.futube.app.AppContainer
import com.futube.app.data.Video
import com.futube.app.data.deduplicatedById
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.android.awaitFrame
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * YouTube search (tvOS `SearchResultsModel`, minus the torrents, which have their own tab). Kept
 * by the shell so the query and results survive switching tabs and playing something.
 */
class SearchModel(private val c: AppContainer) {
    var query by mutableStateOf("")
    var videos by mutableStateOf<List<Video>>(emptyList()); private set
    var isSearching by mutableStateOf(false); private set
    var message by mutableStateOf<String?>(null); private set
    /** The last query written to history, so browsing results doesn't rewrite it each move. */
    private var lastCommitted = ""
    /** The query the current results answer, so leaving the keyboard doesn't search it again. */
    private var lastRun = ""
    private var job: Job? = null
    private var page = 1
    private var canLoadMore = false
    private var isLoadingMore = false
    /** Identifies the newest search, so a slower earlier one can't write over it. */
    private var generation = 0
    val gridState = LazyGridState()

    private val isChild get() = c.profiles.current?.isChild == true

    /** Each keystroke, searched once typing settles — the results show above the keyboard. */
    fun type(text: String) {
        val trimmed = text.trim()
        query = text
        job?.cancel()
        if (trimmed.isEmpty()) {
            videos = emptyList()
            message = null
            isSearching = false
            lastRun = ""
            return
        }
        job = c.scope.launch {
            delay(600)
            run(trimmed)
        }
    }

    /** The keyboard's Search key, voice, or a recent search. */
    fun searchNow(term: String) {
        query = term
        val text = term.trim()
        if (text.isEmpty() || (text == lastRun && job?.isActive != true)) return
        job?.cancel()
        job = c.scope.launch { run(text) }
    }

    /** Remembers the query once the viewer acts on it: entering the results or choosing one. */
    fun commit() {
        val text = query.trim()
        if (text.isEmpty() || text == lastCommitted || videos.isEmpty()) return
        lastCommitted = text
        c.library.recordSearch(text)
    }

    private suspend fun run(text: String) {
        val token = ++generation
        lastRun = text
        isSearching = true
        message = null
        val api = c.api() ?: run {
            message = "Set an Invidious server in Options."
            isSearching = false
            return
        }
        try {
            val found = if (isChild) api.search(text, c.profiles.approvedChannels.map { it.id }) else api.search(text)
            if (token != generation) return
            videos = c.library.removingBlocked(found.deduplicatedById())
            page = 1
            canLoadMore = !isChild && found.isNotEmpty()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (token == generation) {
                message = e.message ?: "Search failed."
                lastRun = ""
            }
        } finally {
            if (token == generation) isSearching = false
        }
    }

    fun loadMore() {
        if (!canLoadMore || isLoadingMore) return
        val api = c.api() ?: return
        val text = query.trim()
        isLoadingMore = true
        val next = page + 1
        c.scope.launch {
            try {
                val more = api.search(text, next)
                if (text != query.trim()) return@launch
                val combined = c.library.removingBlocked((videos + more).deduplicatedById())
                canLoadMore = combined.size > videos.size
                videos = combined
                page = next
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                canLoadMore = false
            } finally {
                isLoadingMore = false
            }
        }
    }
}

/** The YouTube search tab: the search bar across the top, results below. */
@Composable
fun SearchScreen(c: AppContainer) {
    val model = LocalScreenModels.current.search
    val isChild = c.profiles.current?.isChild == true
    val bar = rememberSearchBarState()
    var resultsFocused by remember { mutableStateOf(false) }
    var menuFor by remember { mutableStateOf<String?>(null) }
    PreferSearchBar(bar, enabled = !resultsFocused)

    // Back from the results returns to the search bar rather than leaving the tab.
    BackHandler(enabled = resultsFocused) { bar.focus() }
    LaunchedEffect(bar.focusTick) { if (bar.focusTick > 0) model.gridState.scrollToItem(0) }

    Column(Modifier.fillMaxSize().padding(top = TOP_CHROME.pt)) {
        SectionLabel(if (isChild) "Your channels" else "YouTube", Modifier.padding(start = SAFE_X.pt, top = 20.pt, bottom = 18.pt))
        SearchBar(
            bar,
            query = model.query,
            placeholder = if (isChild) "Search your channels" else "Search YouTube",
            onType = model::type,
            onSubmit = model::searchNow,
            voicePrompt = "Search videos",
        )
        SearchDivider()

        val recents = if (model.query.isEmpty()) c.library.searchHistory else emptyList()
        val videos = model.videos
        val metrics = GridMetrics.search
        BoxWithConstraints(
            Modifier.weight(1f).fillMaxSize().onFocusChanged {
                if (it.hasFocus) model.commit()
                resultsFocused = it.hasFocus
            },
        ) {
            val widthPt = maxWidth.value / LocalPointScale.current - SAFE_X * 2
            val columns = metrics.columns(widthPt)
            val side = (SAFE_X + metrics.sideInset).pt
            LazyVerticalGrid(
                columns = GridCells.Fixed(columns),
                state = model.gridState,
                contentPadding = PaddingValues(start = side, end = side, top = 8.pt, bottom = 50.pt),
                horizontalArrangement = Arrangement.spacedBy(metrics.interitemSpacing.pt),
                verticalArrangement = Arrangement.spacedBy(16.pt),
                modifier = Modifier.fillMaxSize(),
            ) {
                if (recents.isNotEmpty()) {
                    item(key = "h:recents", span = { GridItemSpan(maxLineSpan) }) { SectionHeader("Recent Searches") }
                    items(recents, key = { "r:$it" }, span = { GridItemSpan(maxLineSpan) }) { term ->
                        RecentRow(term, onLongClick = { menuFor = term }) { model.searchNow(term) }
                    }
                }
                if (videos.isNotEmpty()) {
                    item(key = "h:videos", span = { GridItemSpan(maxLineSpan) }) { SectionHeader("Videos") }
                    videoItems(videos, c, showsViewCount = true, onReachEnd = model::loadMore, onSelect = { model.commit(); c.coordinator.play(it) })
                }
            }
            if (recents.isEmpty() && videos.isEmpty()) {
                val status = when {
                    model.isSearching -> "Searching…"
                    model.message != null -> model.message!!
                    isChild && c.profiles.approvedChannels.isEmpty() -> "A grown-up needs to approve some channels first,\nin Options → Parental Controls."
                    model.query.isEmpty() -> if (isChild) "Find videos from your ${c.profiles.approvedChannels.size} channels." else "Press OK to type a video title or channel name."
                    else -> "Nothing matches “${model.query.trim()}”."
                }
                if (model.isSearching) StatusView("magnifyingglass", status, isLoading = true)
                else SearchStatus(status)
            }
        }
    }

    menuFor?.let { term ->
        ActionMenu(
            listOf(MenuAction("remove", "Remove", "trash", destructive = true) { c.library.removeSearch(term) }),
            onDismiss = { menuFor = null },
            title = term,
        )
    }
}

// region Search bar (shared with the Torrents tab)

/** Whether the bar is being typed into, and a way to put focus back on it. */
class SearchBarState {
    var editing by mutableStateOf(false)
    val requester = FocusRequester()
    /** Bumped to move focus back to the bar (after the keyboard closes, or Back from results). */
    var focusTick by mutableIntStateOf(0); private set

    fun focus() {
        editing = false
        focusTick++
    }
}

@Composable
fun rememberSearchBarState() = remember { SearchBarState() }

/** Coming in from the sidebar lands on the search bar. */
@Composable
fun PreferSearchBar(bar: SearchBarState, enabled: Boolean) {
    val models = LocalScreenModels.current
    SideEffect { models.preferredFocus = if (enabled) bar.requester else null }
    DisposableEffect(Unit) { onDispose { if (models.preferredFocus === bar.requester) models.preferredFocus = null } }
}

private const val SEARCH_HEIGHT = 84
private const val SEARCH_FONT = 38

/**
 * A search field that opens the TV's own keyboard (with its voice key, and typing from the Google
 * TV phone remote), plus a mic button. OK on the bar starts typing, holding OK clears it; the
 * keyboard's Search key, Back, or moving off stops typing and hands the text to [onSubmit].
 */
@Composable
fun SearchBar(
    bar: SearchBarState,
    query: String,
    placeholder: String,
    onType: (String) -> Unit,
    onSubmit: (String) -> Unit,
    voicePrompt: String,
    modifier: Modifier = Modifier,
) {
    val context = LocalContext.current
    val voiceIntent = remember(voicePrompt) {
        Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
            .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_WEB_SEARCH)
            .putExtra(RecognizerIntent.EXTRA_PROMPT, voicePrompt)
    }
    val voiceAvailable = remember { voiceIntent.resolveActivity(context.packageManager) != null }
    val voice = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        val spoken = result.data?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)?.firstOrNull()
        if (!spoken.isNullOrBlank()) onSubmit(spoken)
    }

    BackHandler(enabled = bar.editing) {
        onSubmit(query)
        bar.focus()
    }
    LaunchedEffect(bar.focusTick) {
        if (bar.focusTick == 0) return@LaunchedEffect
        awaitFrame()
        runCatching { bar.requester.requestFocus() }
    }

    Row(
        modifier.fillMaxWidth().padding(start = SAFE_X.pt, end = SAFE_X.pt),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(24.pt),
    ) {
        if (bar.editing) {
            SearchEditor(
                query, placeholder, onType, Modifier.weight(1f),
                onAction = { text -> onSubmit(text); bar.focus() },
                onFocusLost = { text -> bar.editing = false; onSubmit(text) },
            )
        } else {
            FocusBox(
                onClick = { bar.editing = true },
                onLongClick = { onType("") },
                modifier = Modifier
                    .weight(1f)
                    .focusRequester(bar.requester)
                    // A hardware keyboard (or the remote's digits) starts typing straight away.
                    .onPreviewKeyEvent { e ->
                        if (e.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                        val native = e.nativeKeyEvent
                        if (native.keyCode == AndroidKeyEvent.KEYCODE_DEL) { onType(query.dropLast(1)); return@onPreviewKeyEvent true }
                        val ch = native.unicodeChar
                        if (ch > 0 && !native.isCtrlPressed && !Character.isISOControl(ch)) {
                            onType(query + ch.toChar())
                            bar.editing = true
                            true
                        } else false
                    },
            ) { focused ->
                SearchPlatter(white = focused) {
                    Text(
                        query.ifEmpty { placeholder },
                        fontSize = SEARCH_FONT.ptSp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis,
                        color = when {
                            query.isEmpty() -> if (focused) Color.Black.copy(alpha = 0.60f) else FColors.secondary
                            focused -> Color.Black
                            else -> Color.White
                        },
                        modifier = Modifier.weight(1f),
                    )
                    if (focused && query.isNotEmpty()) {
                        Text("Hold OK to clear", fontSize = 22.ptSp, color = Color.Black.copy(alpha = 0.4f), maxLines = 1)
                    }
                }
            }
        }
        if (voiceAvailable) {
            FocusBox(onClick = { runCatching { voice.launch(voiceIntent) } }, focusedScale = 1.08f) { focused ->
                Box(
                    Modifier.size(SEARCH_HEIGHT.pt).clip(CircleShape)
                        .background(if (focused) Color.White else FColors.panel),
                    contentAlignment = Alignment.Center,
                ) {
                    Symbol("mic.fill", 36.pt, if (focused) Color.Black else Color.White.copy(alpha = 0.7f))
                }
            }
        }
    }
}

/** The rounded bar the query sits in: translucent at rest, white while focused or typing. */
@Composable
private fun SearchPlatter(white: Boolean, content: @Composable RowScope.() -> Unit) {
    Row(
        Modifier
            .fillMaxWidth()
            .height(SEARCH_HEIGHT.pt)
            .clip(RoundedCornerShape(16.pt))
            .background(if (white) Color.White else FColors.panel)
            .padding(horizontal = 28.pt),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(20.pt),
    ) {
        Symbol("magnifyingglass", 36.pt, if (white) FColors.canvas else FColors.highlight)
        content()
    }
}

/** The query while typing: a real text field, so the system keyboard opens. */
@Composable
private fun SearchEditor(
    query: String,
    placeholder: String,
    onType: (String) -> Unit,
    modifier: Modifier,
    onAction: (String) -> Unit,
    onFocusLost: (String) -> Unit,
) {
    // Cursor at the end, so typing adds to the query rather than starting before it.
    var value by remember { mutableStateOf(TextFieldValue(query, TextRange(query.length))) }
    val editor = remember { FocusRequester() }
    val focusManager = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current
    var hadFocus by remember { mutableStateOf(false) }
    Box(modifier) {
        SearchPlatter(white = true) {
            BasicTextField(
                value = value,
                onValueChange = {
                    value = it
                    if (it.text != query) onType(it.text)
                },
                singleLine = true,
                textStyle = TextStyle(color = Color.Black, fontSize = SEARCH_FONT.ptSp, fontWeight = FontWeight.SemiBold),
                cursorBrush = SolidColor(Color.Black),
                keyboardOptions = KeyboardOptions(
                    capitalization = KeyboardCapitalization.None,
                    autoCorrectEnabled = false,
                    keyboardType = KeyboardType.Text,
                    imeAction = ImeAction.Search,
                ),
                keyboardActions = KeyboardActions(onAny = { onAction(value.text) }),
                decorationBox = { inner ->
                    Box(contentAlignment = Alignment.CenterStart) {
                        if (value.text.isEmpty()) {
                            Text(placeholder, fontSize = SEARCH_FONT.ptSp, fontWeight = FontWeight.SemiBold, color = Color.Black.copy(alpha = 0.4f), maxLines = 1)
                        }
                        inner()
                    }
                },
                modifier = Modifier
                    .weight(1f)
                    .focusRequester(editor)
                    // With the keyboard put away, Up/Down leave the field and OK brings the
                    // keyboard back. (Compose only does this for some remotes, not all.)
                    .onPreviewKeyEvent { e ->
                        if (e.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                        when (e.key) {
                            Key.DirectionDown -> { focusManager.moveFocus(FocusDirection.Down); true }
                            Key.DirectionUp -> { focusManager.moveFocus(FocusDirection.Up); true }
                            Key.DirectionCenter -> { keyboard?.show(); true }
                            else -> false
                        }
                    }
                    .onFocusChanged {
                        if (hadFocus && !it.isFocused) onFocusLost(value.text)
                        hadFocus = it.isFocused
                    },
            )
        }
    }
    LaunchedEffect(Unit) {
        awaitFrame()
        runCatching { editor.requestFocus() }
    }
}

@Composable
fun SearchDivider() {
    Box(Modifier.padding(start = SAFE_X.pt, end = SAFE_X.pt, top = 24.pt).fillMaxWidth().height(1.pt).background(Color.White.copy(alpha = 0.2f)))
}

/** A one-line status centred on the screen, where results would be. */
@Composable
fun SearchStatus(text: String) {
    Box(Modifier.fillMaxSize()) {
        Text(
            text, fontSize = 30.ptSp, color = FColors.secondary, textAlign = TextAlign.Center,
            modifier = Modifier.align(Alignment.TopCenter).padding(top = 290.pt),
        )
    }
}

// endregion

@Composable
fun SectionHeader(title: String, modifier: Modifier = Modifier) {
    Text(
        title, fontSize = 29.ptSp, fontWeight = FontWeight.SemiBold, color = FColors.highlight,
        modifier = modifier.padding(top = 20.pt, bottom = 8.pt),
    )
}

@Composable
fun RecentRow(term: String, onLongClick: () -> Unit, symbol: String = "clock.arrow.circlepath", onClick: () -> Unit) {
    FocusBox(onClick = onClick, onLongClick = onLongClick, focusedScale = 1.03f, modifier = Modifier.fillMaxWidth()) { focused ->
        Row(
            Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(14.pt))
                .background(if (focused) Color.White else FColors.panel)
                .padding(horizontal = 22.pt, vertical = 12.pt),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(14.pt),
        ) {
            Symbol(symbol, 26.pt, if (focused) Color.Black.copy(alpha = 0.5f) else Color.White.copy(alpha = 0.5f))
            Text(term, fontSize = 24.ptSp, fontWeight = FontWeight.Medium, color = if (focused) Color.Black else Color.White, maxLines = 1)
        }
    }
}
