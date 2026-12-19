package com.futube.app.data

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.edit
import com.futube.app.data.SyncSchema.MinutesValue
import com.futube.app.data.SyncSchema.SecondsValue
import kotlinx.serialization.Serializable
import java.time.LocalDate
import java.util.Locale
import kotlin.math.roundToInt

/**
 * Daily screen-time budget for kids profiles (tvOS `ScreenTime`). Time is only consumed while a
 * video is actually playing — browsing, pausing or walking away costs nothing. The budget resets
 * each calendar day.
 *
 * With sync, the budget is shared by every TV in the house: each TV counts only its own seconds
 * (so two TVs never overwrite each other's), learns the others' counts, and a parent's "reset"
 * records how much of the day's total is forgiven. Used = everyone's seconds − forgiven.
 */
class ScreenTime(context: Context) : SyncParticipant {
    private val prefs = context.getSharedPreferences("ftube.screentime", Context.MODE_PRIVATE)

    /** Set by the container when sync is wired up. */
    var sync: SyncSink? = null
    /** Names this TV's share of each day's time. */
    var deviceId: String = "local"

    /** Seconds used today by the active profile, across every TV. */
    var usedSeconds by mutableDoubleStateOf(0.0); private set
    /** Daily limit in minutes for the active profile (0 = unlimited). */
    var limitMinutes by mutableIntStateOf(0); private set

    // State, so the pill appears when a profile is configured after the first frame.
    private var profileId by mutableStateOf<String?>(null)
    private var lastPublished = 0L

    /** Today's counts from other TVs and what a parent forgave. */
    @Serializable
    private data class Shared(val day: String, val others: Map<String, Double> = emptyMap(), val forgiven: Double = 0.0) {
        val othersTotal: Double get() = others.values.sum()
    }

    private fun limitKey(id: String) = "ftube.screentime.limit.$id"
    private fun usedKey(id: String) = "ftube.screentime.used.$id"
    private fun dayKey(id: String) = "ftube.screentime.day.$id"
    private fun sharedKey(id: String) = "ftube.screentime.shared.$id"
    private val today: String get() = LocalDate.now().toString()

    /** This TV's own seconds today. */
    private fun own(id: String): Double =
        if (prefs.getString(dayKey(id), null) == today) prefs.getFloat(usedKey(id), 0f).toDouble() else 0.0

    private fun setOwn(id: String, seconds: Double) {
        prefs.edit { putString(dayKey(id), today); putFloat(usedKey(id), seconds.toFloat()) }
    }

    private fun shared(id: String): Shared = prefs.getString(sharedKey(id), null)
        ?.let { runCatching { StoreJson.decodeFromString(Shared.serializer(), it) }.getOrNull() }
        ?.takeIf { it.day == today } ?: Shared(today)

    private fun saveShared(id: String, shared: Shared) {
        prefs.edit { putString(sharedKey(id), StoreJson.encodeToString(Shared.serializer(), shared)) }
    }

    /** Today's total for a profile across every TV, less what a parent forgave. */
    fun used(id: String): Double {
        val s = shared(id)
        return maxOf(0.0, own(id) + s.othersTotal - s.forgiven)
    }

    private fun refresh() {
        val id = profileId ?: return
        usedSeconds = used(id)
    }

    /** Points the tracker at a profile, rolling the day over if needed. */
    fun configure(profile: Profile?) {
        if (profile == null) {
            publishOwn()
            profileId = null; usedSeconds = 0.0; limitMinutes = 0
            return
        }
        if (profile.id != profileId) publishOwn()
        profileId = profile.id
        limitMinutes = limit(profile.id)
        if (prefs.getString(dayKey(profile.id), null) != today) setOwn(profile.id, 0.0)
        refresh()
    }

    fun limit(profileId: String) = prefs.getInt(limitKey(profileId), 0)

    fun setLimit(minutes: Int, profileId: String) {
        prefs.edit { putInt(limitKey(profileId), minutes) }
        if (profileId == this.profileId) limitMinutes = minutes
        sync?.put(SyncSchema.SCREEN_LIMIT, profileId, MinutesValue.serializer(), MinutesValue(minutes))
    }

    /** Gives back today's budget (a parent letting them watch a bit more) — on every TV. */
    fun resetToday(profileId: String) {
        val s = shared(profileId)
        val forgiven = own(profileId) + s.othersTotal
        saveShared(profileId, s.copy(forgiven = forgiven))
        if (profileId == this.profileId) refresh()
        sync?.put(SyncSchema.SCREEN_RESET, SyncSchema.item(profileId, today), SecondsValue.serializer(), SecondsValue(forgiven))
    }

    val isTracked: Boolean get() = profileId != null && limitMinutes > 0

    val remainingSeconds: Double
        get() = if (!isTracked) Double.POSITIVE_INFINITY else maxOf(0.0, limitMinutes * 60.0 - usedSeconds)

    val isExhausted: Boolean get() = isTracked && remainingSeconds <= 0

    /** Called by the player on each tick while video is actually playing. */
    fun addPlaybackTime(seconds: Double) {
        val id = profileId ?: return
        if (!isTracked) return
        refresh()   // a day can roll over mid-session, and other TVs' time may have come in
        val add = minOf(seconds, remainingSeconds)
        if (add <= 0) return
        setOwn(id, own(id) + add)
        refresh()
        // Other TVs pick this up on their next sync; every few seconds is plenty.
        val now = System.currentTimeMillis()
        if (now - lastPublished >= PUBLISH_EVERY_MS || isExhausted) publishOwn()
    }

    private fun publishOwn() {
        val id = profileId ?: return
        val sync = sync ?: return
        val seconds = own(id)
        if (seconds <= 0) return
        lastPublished = System.currentTimeMillis()
        sync.put(SyncSchema.SCREEN_USED, usedRecordKey(id, today, deviceId), SecondsValue.serializer(), SecondsValue(seconds), soon = false)
    }

    /** Moves a profile's limit and today's time to another id. */
    fun moveData(from: String, to: String) {
        val limit = limit(from)
        if (limit > 0 && limit(to) == 0) prefs.edit { putInt(limitKey(to), limit) }
        val seconds = own(from)
        if (seconds > own(to)) setOwn(to, seconds)
        prefs.edit { remove(limitKey(from)); remove(usedKey(from)); remove(dayKey(from)); remove(sharedKey(from)) }
    }

    // region Sync

    override fun applyRemote(records: List<SyncRecord>) {
        var touched = false
        for (r in records) when (r.ns) {
            SyncSchema.SCREEN_LIMIT -> {
                val minutes = if (r.deleted) 0 else SyncSchema.decode(r, MinutesValue.serializer())?.minutes ?: continue
                prefs.edit { putInt(limitKey(r.key), minutes) }
                if (r.key == profileId) limitMinutes = minutes
            }
            SyncSchema.SCREEN_USED -> {
                val (profile, rest) = SyncSchema.split(r.key) ?: continue
                val day = rest.substringBefore('/')
                val device = rest.substringAfter('/', "")
                if (day != today || device.isEmpty() || r.deleted) continue
                val seconds = SyncSchema.decode(r, SecondsValue.serializer())?.seconds ?: continue
                // Counts only grow, so the larger one is the latest.
                if (device == deviceId) {
                    if (seconds > own(profile)) setOwn(profile, seconds)
                } else {
                    val s = shared(profile)
                    if (seconds > (s.others[device] ?: 0.0)) saveShared(profile, s.copy(others = s.others + (device to seconds)))
                }
                touched = true
            }
            SyncSchema.SCREEN_RESET -> {
                val (profile, day) = SyncSchema.split(r.key) ?: continue
                if (day != today) continue
                val forgiven = if (r.deleted) 0.0 else SyncSchema.decode(r, SecondsValue.serializer())?.seconds ?: continue
                saveShared(profile, shared(profile).copy(forgiven = forgiven))
                touched = true
            }
        }
        if (touched) refresh()
    }

    /** Limits, and this TV's time today. The server's limits win over this TV's. */
    override fun seed(server: List<SyncRecord>): List<SyncRecord> = buildList {
        val prefix = "ftube.screentime.limit."
        for ((key, value) in prefs.all) {
            if (!key.startsWith(prefix)) continue
            val id = key.removePrefix(prefix)
            val minutes = value as? Int ?: continue
            if (minutes > 0) add(record(SyncSchema.SCREEN_LIMIT, id, MinutesValue.serializer(), MinutesValue(minutes)))
            val seconds = own(id)
            if (seconds > 0) {
                add(record(SyncSchema.SCREEN_USED, usedRecordKey(id, today, deviceId), SecondsValue.serializer(),
                    SecondsValue(seconds), at = System.currentTimeMillis()))
            }
        }
    }

    // endregion

    /** "24:31" style remaining time. */
    val remainingText: String
        get() {
            if (!isTracked) return ""
            val total = remainingSeconds.roundToInt()
            return String.format(Locale.US, "%d:%02d", total / 60, total % 60)
        }

    companion object {
        /** Minute options a parent can pick from. */
        val limitChoices = listOf(0, 15, 30, 45, 60, 90, 120)
        private const val PUBLISH_EVERY_MS = 10_000L

        fun usedRecordKey(profile: String, day: String, device: String) = SyncSchema.item(profile, "$day/$device")
    }
}
