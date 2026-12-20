package com.futube.app.data

import android.content.Context
import android.os.Build
import android.provider.Settings
import com.futube.app.BuildConfig
import com.futube.app.player.CodecPreference
import kotlinx.serialization.KSerializer
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.builtins.serializer
import kotlin.properties.ReadWriteProperty
import kotlin.reflect.KProperty

/** User-configurable settings: the Invidious server and playback preferences (tvOS `AppSettings`). */
class AppSettings(context: Context) : SyncParticipant {
    private val prefs = context.getSharedPreferences("ftube.settings", Context.MODE_PRIVATE)

    /** Set by the container when sync is wired up. */
    var sync: SyncSink? = null

    /**
     * Settings the whole house shares through sync — the servers, keys and family-wide choices —
     * by their sync name. The rest (picture, codec, this TV's remote) stay per TV.
     */
    private val shared = LinkedHashMap<String, Shared<*>>()

    private inner class Shared<T>(val name: String, val serializer: KSerializer<T>, val pref: Pref<T>) : ReadWriteProperty<Any?, T> {
        init { shared[name] = this }
        override fun getValue(thisRef: Any?, property: KProperty<*>): T = pref.value
        override fun setValue(thisRef: Any?, property: KProperty<*>, value: T) {
            if (value == pref.value && pref.isSet) return
            pref.value = value
            sync?.put(SyncSchema.SETTING, name, serializer, value)
        }
        fun applyRemote(record: SyncRecord) {
            SyncSchema.decode(record, serializer)?.let { pref.value = it }
        }
        /** Only what someone actually set: a fresh TV's defaults mustn't overwrite the house's. */
        fun seed(): SyncRecord? = if (!pref.isSet) null else record(SyncSchema.SETTING, name, serializer, pref.value)
    }

    private fun sharedString(name: String, key: String, default: String = "") =
        Shared(name, String.serializer(), prefs.stringPref(key, default))

    var serverUrl by sharedString("serverURL", "futube.serverURL", BuildConfig.DEFAULT_SERVER)
    /** Off = play straight from YouTube's CDN, which is faster on a home network. */
    var proxyStreams by prefs.boolPref("futube.proxyStreams", false)
    /** Preferred maximum vertical resolution; 0 = no cap. */
    var preferredHeight by prefs.intPref("futube.preferredHeight", 2160)
    var codecName by prefs.stringPref("ftube.codecPreference", CodecPreference.AUTO.name)
    var hdr by prefs.boolPref("ftube.hdr", true)
    var statsOverlay by prefs.boolPref("ftube.statsOverlay", false)

    /** Skip sponsor segments via SponsorBlock. */
    var sponsorBlockEnabled by Shared("sponsorBlockEnabled", Boolean.serializer(), prefs.boolPref("ftube.sponsorBlockEnabled", true))
    private var sponsorCategoryNames by Shared("sponsorCategories", ListSerializer(String.serializer()),
        prefs.jsonPref("ftube.sponsorCategories", ListSerializer(String.serializer())) {
            SponsorCategory.entries.filter { it.skippedByDefault }.map { it.raw }
        })
    var sponsorCategories: Set<SponsorCategory>
        get() = sponsorCategoryNames.mapNotNull { SponsorCategory.fromRaw(it) }.toSet()
        set(value) { sponsorCategoryNames = value.map { it.raw }.sorted() }

    /** Run the little web server that lets you push a link from a phone or browser. */
    var remoteEnabled by prefs.boolPref("ftube.remoteEnabled", true)

    /** The ftube-sync server that shares profiles, libraries and kids' screen time between TVs. */
    var syncUrl by prefs.stringPref("ftube.syncURL", "")
    var syncToken by prefs.stringPref("ftube.syncToken", "")
    /** What this TV is called in the web UI's "Play on…" list. */
    var tvName by prefs.stringPref("ftube.tvName",
        runCatching { Settings.Global.getString(context.contentResolver, "device_name") }.getOrNull()?.takeIf { it.isNotBlank() }
            ?: Build.MODEL)

    // Torrent streaming
    var torrServerUrl by sharedString("torrServerURL", "ftube.torrServerURL")
    var prowlarrUrl by sharedString("prowlarrURL", "ftube.prowlarrURL")
    var prowlarrApiKey by sharedString("prowlarrAPIKey", "ftube.prowlarrAPIKey")
    /** Subtitle languages to prefer, as ISO 639-1 codes, most-wanted first. */
    var subtitleLanguages by Shared("subtitleLanguages", ListSerializer(String.serializer()),
        prefs.jsonPref("ftube.subtitleLanguages", ListSerializer(String.serializer())) { listOf("tr", "en") })
    var openSubtitlesApiKey by sharedString("openSubtitlesAPIKey", "ftube.openSubtitlesAPIKey")
    var openSubtitlesUsername by sharedString("openSubtitlesUsername", "ftube.openSubtitlesUsername")
    var openSubtitlesPassword by sharedString("openSubtitlesPassword", "ftube.openSubtitlesPassword")
    var mdbListApiKey by sharedString("mdbListAPIKey", "ftube.mdbListAPIKey")
    /** TMDb provides catalog metadata and artwork. */
    var tmdbApiKey by sharedString("tmdbAPIKey", "ftube.tmdbAPIKey")
    /** Hide releases this TV can't decode in hardware. */
    var hideUnplayableReleases by prefs.boolPref("ftube.hideUnplayableReleases", true)

    var codec: CodecPreference
        get() = runCatching { CodecPreference.valueOf(codecName) }.getOrDefault(CodecPreference.AUTO)
        set(value) { codecName = value.name }

    val subtitleSearchConfigured: Boolean get() = openSubtitlesApiKey.isNotEmpty()
    val torrentStreamingConfigured: Boolean get() = ServerUrl.parse(torrServerUrl) != null

    /**
     * Accepts credentials passed as intent extras and stores them persistently. Typing an API
     * key and password with a TV remote is miserable, and the repo is public — so secrets are
     * provisioned at install time rather than committed:
     *
     *     adb shell am start -n com.futube.app/.MainActivity \
     *         --es provisionOpenSubtitlesKey <key> --es provisionOpenSubtitlesUser <user> …
     */
    fun importProvisioned(extra: (String) -> String?) {
        val provisioned: List<Pair<String, (String) -> Unit>> = listOf(
            "provisionServerURL" to { v -> serverUrl = v },
            "provisionOpenSubtitlesKey" to { v -> openSubtitlesApiKey = v },
            "provisionOpenSubtitlesUser" to { v -> openSubtitlesUsername = v },
            "provisionOpenSubtitlesPassword" to { v -> openSubtitlesPassword = v },
            "provisionTorrServerURL" to { v -> torrServerUrl = v },
            "provisionProwlarrURL" to { v -> prowlarrUrl = v },
            "provisionProwlarrKey" to { v -> prowlarrApiKey = v },
            "provisionMDBListKey" to { v -> mdbListApiKey = v },
            "provisionTMDbKey" to { v -> tmdbApiKey = v },
            "provisionSyncURL" to { v -> syncUrl = v },
            "provisionSyncToken" to { v -> syncToken = v },
        )
        for ((name, apply) in provisioned) extra(name)?.takeIf { it.isNotBlank() }?.let(apply)
    }

    override fun applyRemote(records: List<SyncRecord>) {
        for (r in records) if (r.ns == SyncSchema.SETTING && !r.deleted) shared[r.key]?.applyRemote(r)
    }

    override fun seed(server: List<SyncRecord>): List<SyncRecord> = shared.values.mapNotNull { it.seed() }

    companion object {
        /** Public Invidious instances offered as quick presets in Options. */
        val suggestedServers = listOf(
            "https://inv.nadeko.net",
            "https://invidious.nerdvpn.de",
            "https://yewtu.be",
            "https://invidious.privacyredirect.com",
        )

        /** This TV does 4K; 0 means no cap. */
        val resolutionChoices = listOf(0, 2160, 1440, 1080, 720, 480, 360)
        fun resolutionLabel(h: Int) = if (h == 0) "Highest available" else "${h}p"

        /** Languages offered in the picker, in the order most useful here. */
        val subtitleLanguageChoices = listOf(
            "tr" to "Turkish", "en" to "English", "de" to "German", "fr" to "French",
            "es" to "Spanish", "it" to "Italian", "ar" to "Arabic", "ru" to "Russian",
        )
    }
}

/** Accepts `192.168.1.5:8090` as readily as a full URL, and drops trailing slashes. */
object ServerUrl {
    fun parse(raw: String): String? {
        var text = raw.trim()
        if (text.isEmpty()) return null
        if (!text.contains("://")) text = "http://$text"
        text = text.trimEnd('/')
        val host = runCatching { java.net.URI(text).host }.getOrNull()
        return if (host.isNullOrEmpty()) null else text
    }
}
