package com.futube.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.tv.material3.Text
import coil3.compose.AsyncImage
import com.futube.app.AppContainer
import com.futube.app.BuildConfig
import com.futube.app.data.AppSettings
import com.futube.app.data.Channel
import com.futube.app.data.ScreenTime
import com.futube.app.data.SponsorCategory
import com.futube.app.player.CodecPreference
import com.futube.app.torrent.ProwlarrApi
import com.futube.app.torrent.TorrServerApi
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

private enum class OptionsPage(val title: String, val symbol: String) {
    SERVER("Server", "server.rack"),
    PLAYBACK("Playback", "play.rectangle"),
    TORRENTS("Torrent Streaming", "arrow.down.circle"),
    RATINGS("Ratings", "star.fill"),
    SUBTITLES("Subtitles", "captions.bubble"),
    REMOTE("Send from Phone", "iphone"),
    SYNC("Sync Across TVs", "arrow.triangle.2.circlepath"),
    SPONSORBLOCK("SponsorBlock", "forward.end.alt"),
    PARENTAL("Parental Controls", "lock.shield"),
    HIDDEN("Hidden", "nosign"),
    ABOUT("About", "info.circle");

    val item get() = CategoryItem(name.lowercase(), title, symbol)
}

/** Settings areas listed in the view's own menu (tvOS `OptionsView`). */
@Composable
fun OptionsScreen(c: AppContainer) {
    val models = LocalScreenModels.current
    val sections = remember {
        listOf(
            CategorySection(null, listOf(OptionsPage.SERVER, OptionsPage.PLAYBACK, OptionsPage.TORRENTS, OptionsPage.RATINGS, OptionsPage.SUBTITLES, OptionsPage.REMOTE, OptionsPage.SYNC).map { it.item }),
            CategorySection("Privacy & Family", listOf(OptionsPage.SPONSORBLOCK, OptionsPage.PARENTAL, OptionsPage.HIDDEN).map { it.item }),
            CategorySection(null, listOf(OptionsPage.ABOUT.item)),
        )
    }
    CategoryLayout(sections, models.optionsPage, onSelect = { models.optionsPage = it }, heading = "Options") { id ->
        val page = OptionsPage.valueOf(id.uppercase())
        Column(Modifier.padding(top = (TOP_CHROME + 20).pt)) {
            Text(page.title, fontSize = 46.ptSp, fontWeight = FontWeight.Bold, color = Color.White,
                modifier = Modifier.padding(start = 40.pt, bottom = 10.pt))
            when (page) {
                OptionsPage.SERVER -> ServerPage(c)
                OptionsPage.PLAYBACK -> PlaybackPage(c)
                OptionsPage.TORRENTS -> TorrentPage(c)
                OptionsPage.RATINGS -> RatingsPage(c)
                OptionsPage.SUBTITLES -> SubtitlePage(c)
                OptionsPage.REMOTE -> RemotePage(c)
                OptionsPage.SYNC -> SyncPage(c)
                OptionsPage.SPONSORBLOCK -> SponsorBlockPage(c)
                OptionsPage.PARENTAL -> ParentalControlsPage(c)
                OptionsPage.HIDDEN -> HiddenPage(c)
                OptionsPage.ABOUT -> AboutPage()
            }
        }
    }
}

private suspend fun <T> attempt(block: suspend () -> T): Result<T> = try {
    Result.success(block())
} catch (e: CancellationException) {
    throw e
} catch (e: Exception) {
    Result.failure(e)
}

@Composable
private fun ServerPage(c: AppContainer) {
    val settings = c.settings
    var draft by remember { mutableStateOf(settings.serverUrl) }
    var status by remember { mutableStateOf<TestResult>(TestResult.Untested) }
    val scope = rememberCoroutineScope()

    fun test() {
        settings.serverUrl = draft.trim()
        val api = c.api() ?: run { status = TestResult.Failed("Invalid server URL"); return }
        status = TestResult.Testing
        scope.launch {
            // Trending may be disabled; try popular before declaring failure.
            status = attempt { api.trending() }.fold(
                { TestResult.Ok("Connected — ${it.size} trending videos") },
                { attempt { api.popular() }.fold({ TestResult.Ok("Connected") }, { e -> TestResult.Failed(e.message ?: "Couldn't connect") }) },
            )
        }
    }

    FormPage {
        FormSection("Invidious Server") {
            TvTextField(draft, { draft = it }, "https://invidious.example.com", Modifier.fillMaxWidth(), onSubmit = ::test)
            FormButton("Save & Test Connection", "checkmark.circle", onClick = ::test)
            FormStatus(status)
            FormPicker("Quick pick", draft, AppSettings.suggestedServers.let { if (draft in it) it else listOf(draft) + it }, { it }) { draft = it }
        }
    }
}

@Composable
private fun PlaybackPage(c: AppContainer) {
    val s = c.settings
    FormPage {
        FormSection("Playback") {
            FormPicker("Preferred resolution", s.preferredHeight, AppSettings.resolutionChoices, AppSettings::resolutionLabel) { s.preferredHeight = it }
            FormToggle(
                "Proxy video through server", s.proxyStreams,
                "Off (recommended): play directly from YouTube — faster and more reliable on a home network. On: route through your server if direct playback is blocked.",
            ) { s.proxyStreams = it }
            FormPicker("Video codec", s.codec, CodecPreference.entries, { it.label }) { s.codec = it }
            FormCaption("Auto picks the sharpest stream this TV decodes in hardware — AV1 first, then VP9, then H.264.")
        }
        FormSection("Picture") {
            FormToggle("HDR", s.hdr, "Play HDR versions when both the video and the TV support it.") { s.hdr = it }
            FormToggle("Playback statistics", s.statsOverlay, "Shows codec, resolution, dropped frames and bandwidth over the video.") { s.statsOverlay = it }
        }
        val caps = c.capsNow
        if (caps != null) {
            FormSection("This TV") {
                for (line in caps.summary) {
                    val (label, value) = line.split(":", limit = 2).let { it[0].trim() to it.getOrNull(1)?.trim() }
                    FormInfo(label, value)
                }
            }
        }
    }
}

@Composable
private fun TorrentPage(c: AppContainer) {
    val s = c.settings
    var torrDraft by remember { mutableStateOf(s.torrServerUrl) }
    var prowlarrDraft by remember { mutableStateOf(s.prowlarrUrl) }
    var keyDraft by remember { mutableStateOf(s.prowlarrApiKey) }
    var tmdbDraft by remember { mutableStateOf(s.tmdbApiKey) }
    var torrStatus by remember { mutableStateOf<TestResult>(TestResult.Untested) }
    var prowlarrStatus by remember { mutableStateOf<TestResult>(TestResult.Untested) }
    var indexers by remember { mutableStateOf<List<String>>(emptyList()) }
    val scope = rememberCoroutineScope()

    fun testTorr() {
        s.torrServerUrl = torrDraft
        torrStatus = TestResult.Testing
        val api = TorrServerApi.from(c.http, s) ?: run {
            torrStatus = TestResult.Failed("That doesn't look like an address — try 192.168.1.105:8090")
            return
        }
        scope.launch {
            torrStatus = attempt { api.version() }.fold(
                { TestResult.Ok("Connected — TorrServer $it") },
                { TestResult.Failed("Couldn't reach it: ${it.message}") },
            )
        }
    }

    fun testProwlarr() {
        s.prowlarrUrl = prowlarrDraft
        s.prowlarrApiKey = keyDraft.trim()
        prowlarrStatus = TestResult.Testing
        indexers = emptyList()
        if (s.prowlarrApiKey.isEmpty()) {
            prowlarrStatus = TestResult.Failed("Add the API key from Prowlarr → Settings → General.")
            return
        }
        val api = ProwlarrApi.from(c.http, s) ?: run {
            prowlarrStatus = TestResult.Failed("That doesn't look like an address — try 192.168.1.105:9696")
            return
        }
        scope.launch {
            prowlarrStatus = attempt { api.indexers() }.fold({ found ->
                indexers = found
                if (found.isEmpty()) TestResult.Failed("Connected, but no indexers are enabled in Prowlarr.")
                else TestResult.Ok("Connected — ${found.size} indexer${if (found.size == 1) "" else "s"}")
            }, { TestResult.Failed(it.message ?: "Couldn't connect") })
        }
    }

    FormPage {
        FormSection("TorrServer") {
            TvTextField(torrDraft, { torrDraft = it }, "e.g. 192.168.1.50:8090", Modifier.fillMaxWidth(), onSubmit = ::testTorr)
            FormButton("Save & Test", "checkmark.circle", onClick = ::testTorr)
            FormStatus(torrStatus)
            FormCaption("Streams a torrent over HTTP so it plays without downloading the whole file first. http:// is assumed if you leave it out.")
        }
        FormSection("Prowlarr") {
            TvTextField(prowlarrDraft, { prowlarrDraft = it }, "e.g. 192.168.1.50:9696", Modifier.fillMaxWidth())
            TvTextField(keyDraft, { keyDraft = it }, "Paste the Prowlarr API key", Modifier.fillMaxWidth(), secret = true)
            FormButton("Save & Test", "checkmark.circle", onClick = ::testProwlarr)
            FormStatus(prowlarrStatus)
            if (indexers.isNotEmpty()) FormInfo("Indexers", indexers.joinToString(", "))
            FormCaption("Search uses whatever indexers Prowlarr has configured — fTube doesn't add any of its own.")
        }
        FormSection("Artwork") {
            TvTextField(tmdbDraft, { tmdbDraft = it }, "TMDb API key", Modifier.fillMaxWidth(), secret = true)
            FormButton("Save", "checkmark.circle") { s.tmdbApiKey = tmdbDraft.trim() }
            FormCaption("Torrent releases carry only a name, so posters are looked up on TMDb to stop them looking bare next to YouTube thumbnails. Free key from themoviedb.org.")
        }
        FormSection("Compatibility") {
            val caps = c.capsNow
            val decodes = listOfNotNull(
                "H.264",
                if (caps?.hevc?.hardware == true) "HEVC" else null,
                if (caps?.av1?.hardware == true) "AV1" else null,
            ).joinToString(", ")
            FormToggle(
                "Only show releases this TV can play", s.hideUnplayableReleases,
                "Hides releases this TV can't decode in hardware (it handles $decodes), and 4K when the screen is smaller.",
            ) { s.hideUnplayableReleases = it }
        }
    }
}

@Composable
private fun RatingsPage(c: AppContainer) {
    val settings = c.settings
    var key by remember(settings.mdbListApiKey) { mutableStateOf(settings.mdbListApiKey) }
    var status by remember { mutableStateOf<TestResult>(TestResult.Untested) }
    val scope = rememberCoroutineScope()
    fun save() {
        val draft = key.trim()
        if (status == TestResult.Testing) return
        if (draft.isBlank()) {
            settings.mdbListApiKey = ""
            status = TestResult.Ok("MDBList disabled.")
            return
        }
        status = TestResult.Testing
        scope.launch {
            val result = attempt { c.ratings.test(draft) }
            if (draft != key.trim()) return@launch
            status = result.fold({
                settings.mdbListApiKey = draft
                TestResult.Ok("Connected to MDBList.")
            }, { TestResult.Failed("Couldn’t verify this key. Check your connection and MDBList account.") })
        }
    }
    FormPage {
        FormSection("Rotten Tomatoes") {
            TvTextField(key, { key = it; status = TestResult.Untested }, "MDBList API key",
                Modifier.fillMaxWidth(), secret = true, onSubmit = ::save)
            FormButton("Save & Test", "checkmark.circle", onClick = ::save)
            FormStatus(status)
            FormCaption("For critic scores, get a key from mdblist.com → Preferences → API. This key is shared across your synced devices. Clear it and save to disable.")
        }
        FormSection("Movie and show details") {
            FormCaption("IMDb scores come from your sync server. Age ratings use Sweden first, then the US or UK. The country is shown with each classification.")
        }
    }
}

@Composable
private fun SubtitlePage(c: AppContainer) {
    val s = c.settings
    var keyDraft by remember { mutableStateOf(s.openSubtitlesApiKey) }
    var userDraft by remember { mutableStateOf(s.openSubtitlesUsername) }
    var passDraft by remember { mutableStateOf(s.openSubtitlesPassword) }

    FormPage {
        FormSection("Preferred Languages") {
            FormCaption("A subtitle track in one of these is turned on automatically when a file carries it, and searches ask for them in this order.")
            for ((code, name) in AppSettings.subtitleLanguageChoices) {
                val rank = s.subtitleLanguages.indexOf(code)
                FormRow({
                    val chosen = s.subtitleLanguages.toMutableSet()
                    if (rank >= 0) chosen.remove(code) else chosen.add(code)
                    // Kept in the picker's own order, so "first choice" is stable.
                    s.subtitleLanguages = AppSettings.subtitleLanguageChoices.map { it.first }.filter { it in chosen }
                }) { tint, focused ->
                    Text(name, fontSize = TvFont.body.ptSp, color = tint, modifier = Modifier.weight(1f))
                    if (rank >= 0) {
                        Text(if (rank == 0) "First choice" else "Then", fontSize = TvFont.caption.ptSp, color = if (focused) Color.Black.copy(alpha = 0.55f) else FColors.secondary)
                    }
                    Text(if (rank >= 0) "On" else "Off", fontSize = TvFont.body.ptSp, color = if (focused) Color.Black.copy(alpha = 0.6f) else FColors.secondary)
                }
            }
        }
        FormSection("OpenSubtitles") {
            if (s.subtitleSearchConfigured) FormInfo("API key set", symbol = "checkmark.circle.fill", tint = FColors.green)
            else FormInfo("No API key — search is unavailable", symbol = "exclamationmark.triangle", tint = FColors.orange)
            TvTextField(keyDraft, { keyDraft = it }, "API key", Modifier.fillMaxWidth(), secret = true)
            TvTextField(userDraft, { userDraft = it }, "Username", Modifier.fillMaxWidth())
            TvTextField(passDraft, { passDraft = it }, "Password", Modifier.fillMaxWidth(), secret = true)
            FormButton("Save", "checkmark.circle") {
                s.openSubtitlesApiKey = keyDraft.trim()
                s.openSubtitlesUsername = userDraft.trim()
                s.openSubtitlesPassword = passDraft
            }
            FormCaption("OpenSubtitles requires a per-application key for every request — there's no anonymous access. Register a free one at opensubtitles.com under your profile → API consumers.")
        }
    }
}

@Composable
private fun RemotePage(c: AppContainer) {
    val s = c.settings
    FormPage {
        FormSection("Send from Phone or Browser") {
            FormToggle(
                "Accept links over the network", s.remoteEnabled,
                "Open the address below on any device on this network and paste a YouTube link to play it here. Works while the TV is on, even with another app open (fTube then comes to the front). Never on a kids profile.",
            ) { s.remoteEnabled = it }
            if (s.remoteEnabled) {
                val address = c.remote.addressText
                if (address != null && c.remote.isRunning) FormInfo("Address", address, monospaced = true)
                else FormInfo("Starting…", tint = FColors.secondary)
            }
        }
    }
}

@Composable
private fun SyncPage(c: AppContainer) {
    val s = c.settings
    val sync = c.sync
    var urlDraft by remember { mutableStateOf(s.syncUrl) }
    var tokenDraft by remember { mutableStateOf(s.syncToken) }
    var nameDraft by remember { mutableStateOf(s.tvName) }
    var result by remember { mutableStateOf<TestResult>(TestResult.Untested) }
    val scope = rememberCoroutineScope()

    fun save() {
        val url = urlDraft.trim()
        val token = tokenDraft.trim()
        if (url.isEmpty()) {
            s.syncUrl = ""
            result = TestResult.Ok("Sync is off")
            return
        }
        result = TestResult.Testing
        scope.launch {
            result = sync.test(url, token).fold({
                val changed = url != s.syncUrl
                s.syncUrl = url
                s.syncToken = token
                if (changed) sync.serverChanged() else sync.requestSync()
                TestResult.Ok("Connected — syncing")
            }, { TestResult.Failed("Couldn't connect: ${it.message}") })
        }
    }

    FormPage {
        FormSection("Sync Server") {
            TvTextField(urlDraft, { urlDraft = it }, "e.g. 192.168.1.118:3100", Modifier.fillMaxWidth())
            TvTextField(tokenDraft, { tokenDraft = it }, "Token", Modifier.fillMaxWidth(), secret = true)
            FormButton("Save & Test", "checkmark.circle", onClick = ::save)
            FormStatus(result)
            FormCaption("Every TV pointed at the same ftube-sync server shares profiles, history, saved videos, follows, blocks, kids' screen time, and the server addresses and keys set in Options — a new TV needs only this page. Leave the address empty to keep this TV on its own.")
        }
        if (sync.isEnabled) {
            FormSection("This TV") {
                fun saveName() {
                    if (nameDraft.isBlank() || nameDraft.trim() == s.tvName) return
                    s.tvName = nameDraft.trim()
                    sync.nameChanged()
                }
                TvTextField(nameDraft, { nameDraft = it }, "e.g. Living Room", Modifier.fillMaxWidth(), onSubmit = ::saveName)
                FormButton("Save Name", "checkmark.circle", onClick = ::saveName)
                FormCaption("The name in the web UI's \"Play on…\" list. The web UI is at ${s.syncUrl.trim().let { if ("://" in it) it else "http://$it" }.trimEnd('/')} — open it on a phone or computer and sign in with the same token.")
            }
            FormSection("Status") {
                val st = sync.status
                // Re-read every few seconds so "12 s ago" stays true.
                var now by remember { mutableStateOf(System.currentTimeMillis()) }
                LaunchedEffect(Unit) { while (true) { delay(5000); now = System.currentTimeMillis() } }
                when {
                    st.syncing -> FormInfo("Syncing…", symbol = "hourglass", tint = FColors.secondary)
                    st.error != null -> FormInfo("Last sync failed", st.error, symbol = "exclamationmark.triangle", tint = FColors.orange)
                    st.lastSuccess != null -> FormInfo("Last synced", ago(now - st.lastSuccess))
                    else -> FormInfo("Not synced yet", tint = FColors.secondary)
                }
                if (st.pending > 0) FormInfo("Waiting to send", "${st.pending} change${if (st.pending == 1) "" else "s"}")
                FormButton("Sync Now", "arrow.triangle.2.circlepath") { scope.launch { sync.syncNow() } }
            }
        }
    }
}

private fun ago(ms: Long): String {
    val s = (ms / 1000).coerceAtLeast(0)
    return when {
        s < 5 -> "just now"
        s < 60 -> "$s s ago"
        s < 3600 -> "${s / 60} min ago"
        else -> "${s / 3600} h ago"
    }
}

@Composable
private fun SponsorBlockPage(c: AppContainer) {
    val s = c.settings
    FormPage {
        FormSection {
            FormToggle(
                "Skip sponsor segments", s.sponsorBlockEnabled,
                "Community-submitted timestamps from sponsor.ajay.app. fTube asks using a hashed prefix of the video id, so the server is never told which video you're watching.",
            ) { s.sponsorBlockEnabled = it }
        }
        if (s.sponsorBlockEnabled) {
            FormSection("Categories to skip") {
                for (category in SponsorCategory.entries) {
                    val on = category in s.sponsorCategories
                    FormToggle(category.title, on, category.detail) {
                        s.sponsorCategories = if (it) s.sponsorCategories + category else s.sponsorCategories - category
                    }
                }
            }
        }
    }
}

/** Parental controls: which channels kids may watch, PINs, screen time, kids' search. */
@Composable
private fun ParentalControlsPage(c: AppContainer) {
    val profiles = c.profiles
    var query by remember { mutableStateOf("") }
    var found by remember { mutableStateOf<List<Channel>>(emptyList()) }
    var searching by remember { mutableStateOf(false) }
    var searchError by remember { mutableStateOf<String?>(null) }
    var limitsRevision by remember { mutableStateOf(0) }

    LaunchedEffect(query) {
        val text = query.trim()
        if (text.length < 2) {
            found = emptyList()
            searchError = null
            return@LaunchedEffect
        }
        delay(500)
        val api = c.api() ?: run { searchError = "Set an Invidious server in Options."; return@LaunchedEffect }
        searching = true
        searchError = null
        attempt { api.searchChannels(text) }.fold(
            { channels ->
                found = channels.take(12)
                if (found.isEmpty()) searchError = "No channels found for “$text”."
            },
            { searchError = it.message },
        )
        searching = false
    }

    FormPage {
        FormSection {
            FormCaption("Kids profiles can only watch the channels you approve here — on Home, in the Channels tab, and in search results. Approve a few to get started.")
        }
        FormSection("Find Channels to Approve") {
            TvTextField(query, { query = it }, "Search channels (e.g. Numberblocks)", Modifier.fillMaxWidth())
            when {
                searching -> FormInfo("Searching…", symbol = "hourglass", tint = FColors.secondary)
                searchError != null -> FormInfo(searchError!!, symbol = "exclamationmark.triangle", tint = FColors.orange)
            }
            for (channel in found) ChannelRow(channel, approved = profiles.isApproved(channel.id)) { profiles.approve(channel) }
        }
        FormSection("Approved Channels (${profiles.approvedChannels.size})") {
            if (profiles.approvedChannels.isEmpty()) {
                FormCaption("None yet — kids profiles will be empty until you approve at least one channel.")
            }
            for (channel in profiles.approvedChannels) {
                FormRow({ profiles.removeApproved(channel.id) }) { tint, focused ->
                    ChannelAvatar(channel)
                    Text(channel.name, fontSize = TvFont.body.ptSp, color = tint, modifier = Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Symbol("minus.circle", 28.pt, if (focused) Color(0xFFD70015) else FColors.systemRed)
                    Text("Remove", fontSize = TvFont.body.ptSp, color = if (focused) Color(0xFFD70015) else FColors.systemRed)
                }
            }
        }
        val approvedIds = profiles.approvedChannels.map { it.id }.toSet()
        val fromHistory = c.library.watchedChannels.filter { it.id !in approvedIds }.take(12)
        if (fromHistory.isNotEmpty()) {
            FormSection("From Your Watch History") {
                for (channel in fromHistory) ChannelRow(channel, approved = false) { profiles.approve(channel) }
            }
        }
        FormSection("PINs") {
            for (profile in profiles.profiles) {
                if (profiles.hasPin(profile)) FormInfo(profile.name, "PIN set", symbol = if (profile.isChild) "figure.child" else "person.fill")
                else FormInfo(profile.name, "No PIN", symbol = if (profile.isChild) "figure.child" else "person.fill")
            }
            FormCaption("Each profile has its own PIN, set while editing it (profile picker → Manage Profiles). Give the adult profiles a PIN so a child can't switch into them. Stored on this device only — a family convenience lock, not strong security.")
        }
        FormSection("Daily Screen Time") {
            val children = profiles.profiles.filter { it.isChild }
            if (children.isEmpty()) FormInfo("No kids profiles yet.", tint = FColors.secondary)
            androidx.compose.runtime.key(limitsRevision) {
                for (profile in children) {
                    FormPicker(profile.name, c.screenTime.limit(profile.id), ScreenTime.limitChoices, { if (it == 0) "Unlimited" else "$it min" }) {
                        c.screenTime.setLimit(it, profile.id)
                        limitsRevision++
                    }
                    FormButton("Give ${profile.name} a fresh day", "arrow.clockwise") { c.screenTime.resetToday(profile.id) }
                }
            }
            FormCaption("The countdown only runs while a video is actually playing — browsing, pausing or walking away costs nothing. It resets each day.")
        }
        FormSection("Kids Profiles") {
            FormToggle(
                "Allow search", profiles.childSearchEnabled,
                "Kids' search only looks inside the approved channels, so it can't surface anything else. Turn off for the youngest viewers.",
            ) { profiles.childSearchEnabled = it }
        }
    }
}

@Composable
private fun ChannelRow(channel: Channel, approved: Boolean, onApprove: () -> Unit) {
    FormRow({ if (!approved) onApprove() }) { tint, focused ->
        ChannelAvatar(channel)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.pt)) {
            Text(channel.name, fontSize = TvFont.body.ptSp, color = tint, maxLines = 1, overflow = TextOverflow.Ellipsis)
            channel.subCountText?.let {
                Text(it, fontSize = TvFont.caption.ptSp, color = if (focused) Color.Black.copy(alpha = 0.55f) else FColors.secondary)
            }
        }
        Symbol(if (approved) "checkmark.circle.fill" else "plus.circle", 34.pt, if (approved) FColors.green else if (focused) Color(0xFFC62828) else FColors.red)
    }
}

@Composable
private fun ChannelAvatar(channel: Channel) {
    Box(Modifier.size(48.pt).clip(CircleShape).background(Color.Gray.copy(alpha = 0.4f)), contentAlignment = Alignment.Center) {
        if (channel.thumbnailUrl != null) {
            AsyncImage(channel.thumbnailUrl, null, contentScale = ContentScale.Crop, modifier = Modifier.size(48.pt))
        } else {
            Symbol("person.fill", 26.pt, Color.White)
        }
    }
}

/** Everything this profile has chosen never to see again. */
@Composable
private fun HiddenPage(c: AppContainer) {
    val library = c.library
    FormPage {
        if (library.blockedChannels.isEmpty() && library.blockedVideoIds.isEmpty()) {
            FormSection {
                FormCaption("Nothing hidden yet. Long-press any video and choose “Never show this video” or “Never show <channel>”.")
            }
        }
        if (library.blockedChannels.isNotEmpty()) {
            FormSection("Hidden Channels (${library.blockedChannels.size})") {
                for (channel in library.blockedChannels) {
                    FormRow({ library.unblockChannel(channel.id) }) { tint, focused ->
                        Symbol("nosign", 30.pt, tint)
                        Text(channel.name, fontSize = TvFont.body.ptSp, color = tint, modifier = Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.pt)) {
                            val accent = if (focused) Color(0xFFC62828) else FColors.red
                            Symbol("arrow.uturn.backward", 28.pt, accent)
                            Text("Unhide", fontSize = TvFont.body.ptSp, color = accent, fontWeight = FontWeight.Medium)
                        }
                    }
                }
            }
        }
        if (library.blockedVideoIds.isNotEmpty()) {
            FormSection("Hidden Videos (${library.blockedVideoIds.size})") {
                FormButton("Unhide them all", "eye") { library.unblockAllVideos() }
                FormCaption("Individually hidden videos aren't listed by name — they're only stored as ids.")
            }
        }
    }
}

@Composable
private fun AboutPage() {
    FormPage {
        FormSection("About") {
            FormInfo("App", "fTube")
            FormInfo("Version", BuildConfig.VERSION_NAME)
            FormCaption("A clean YouTube front-end for Android TV, powered by Invidious. No ads, no tracking.")
        }
    }
}
