package com.futube.app

import android.content.Intent
import android.os.Bundle
import android.os.SystemClock
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.sp
import androidx.tv.material3.LocalTextStyle
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Surface
import androidx.tv.material3.SurfaceDefaults
import androidx.tv.material3.darkColorScheme
import com.futube.app.data.Video
import com.futube.app.remote.ListenerService
import com.futube.app.ui.ProfilePicker
import com.futube.app.ui.ProvidePointScale
import com.futube.app.ui.RootShell

class MainActivity : ComponentActivity() {
    private lateinit var container: AppContainer

    /** A video id handed in by intent (`adb shell am start … --es videoId <id>`), played once a
     *  profile is chosen. */
    private val launchVideo = mutableStateOf<Video?>(null)

    /** When the app last went away, to ask who's watching after a real absence. */
    private var leftAt: Long? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        container = (application as FTubeApplication).container
        if (savedInstanceState == null) handle(intent)
        setContent { FTubeTheme { ProvidePointScale { FTubeRoot(container, launchVideo) } } }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handle(intent)
    }

    override fun onStart() {
        super.onStart()
        container.onScreen = true
        container.remote.setForeground(true)
        // Back after a while: return to "Who's watching?" rather than dropping straight into
        // whoever was last using it — unless a video is open, so the viewer just stepped out, or
        // a phone or the web page just sent something to play (it already chose the profile).
        val away = leftAt?.let { SystemClock.elapsedRealtime() - it } ?: 0
        if (away > REASK_AFTER_MS && container.coordinator.session == null && container.coordinator.torrent == null &&
            container.remote.request == null) {
            container.profiles.signOut()
        }
        leftAt = null
        container.sync.start()
        ListenerService.start(this)
    }

    override fun onStop() {
        super.onStop()
        container.onScreen = false
        container.remote.setForeground(false)
        container.sync.stop()
        if (leftAt == null) leftAt = SystemClock.elapsedRealtime()
    }

    private fun handle(intent: Intent?) {
        intent ?: return
        // Secrets and servers for a fresh install, over adb — nothing private lives in the repo.
        val syncUrl = container.settings.syncUrl
        container.settings.importProvisioned { intent.getStringExtra(it) }
        if (container.settings.syncUrl != syncUrl) container.sync.serverChanged()
        // `--ez autoprofile true` skips the picker (testing).
        if (intent.getBooleanExtra("autoprofile", false) && container.profiles.current == null) {
            container.profiles.profiles.firstOrNull()?.let(container.profiles::select)
        }
        val id = intent.getStringExtra("videoId")?.takeIf { it.isNotBlank() } ?: return
        launchVideo.value = Video(id = id, title = id, author = "", authorId = "", lengthSeconds = 0)
    }

    private companion object {
        const val REASK_AFTER_MS = 10 * 60 * 1000L
    }
}

@Composable
private fun FTubeTheme(content: @Composable () -> Unit) {
    // Two themes: tv-material for TV components, material3 for the bits it lacks.
    androidx.compose.material3.MaterialTheme(colorScheme = androidx.compose.material3.darkColorScheme()) {
        MaterialTheme(colorScheme = darkColorScheme()) {
            // A Surface sets the content colour; bare tv-material Text is black without one.
            // Text sized like tvOS: line height from the font (not bodyLarge's fixed 24 sp, which
            // pads large text and squeezes small) and no extra letter spacing.
            val text = MaterialTheme.typography.bodyLarge.copy(lineHeight = TextUnit.Unspecified, letterSpacing = 0.sp)
            Surface(colors = SurfaceDefaults.colors(containerColor = Color.Black, contentColor = Color.White)) {
                CompositionLocalProvider(LocalTextStyle provides text, content = content)
            }
        }
    }
}

/** The profile picker until a profile is chosen, then the app (tvOS `RootView`). */
@Composable
private fun FTubeRoot(c: AppContainer, launchVideo: MutableState<Video?>) {
    val profile = c.profiles.current
    LaunchedEffect(profile?.id) {
        if (profile != null) c.sync.requestSync()
    }
    LaunchedEffect(profile) {
        c.library.load(profile?.id)
        c.screenTime.configure(profile)
    }
    LaunchedEffect(profile, launchVideo.value) {
        val video = launchVideo.value ?: return@LaunchedEffect
        if (profile == null) return@LaunchedEffect
        launchVideo.value = null
        c.coordinator.play(video)
    }
    Box(Modifier.fillMaxSize().background(Color.Black)) {
        if (profile == null) ProfilePicker(c)
        // Avoid displaying the previous profile's library or focusing the wrong shelf.
        else if (c.library.profileId == profile.id) key(profile.id) { RootShell(c) }
    }
}
