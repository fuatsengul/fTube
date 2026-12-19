package com.futube.app.data

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.builtins.MapSerializer
import kotlinx.serialization.builtins.serializer
import com.futube.app.data.SyncSchema.ChannelValue
import com.futube.app.data.SyncSchema.ProfileValue
import java.util.UUID

/** A viewer profile. Each profile keeps its own history, saved videos and recommendations. */
@Serializable
data class Profile(
    val id: String = UUID.randomUUID().toString(),
    val name: String,
    val kind: Kind = Kind.ADULT,
    /** Index into the avatar palette. */
    val colorIndex: Int = 0,
    /** Avatar symbol name (the tvOS SF Symbol name, mapped to an Android glyph by `Symbols`). */
    val symbol: String = "person.fill",
) {
    @Serializable
    enum class Kind { ADULT, CHILD }

    val isChild: Boolean get() = kind == Kind.CHILD

    companion object {
        /** Symbols offered when creating or editing a profile. */
        val adultSymbols = listOf(
            "person.fill", "person.crop.circle.fill", "face.smiling.fill",
            "star.fill", "bolt.fill", "leaf.fill", "flame.fill", "moon.fill",
        )
        val childSymbols = listOf(
            "teddybear.fill", "pawprint.fill", "gamecontroller.fill", "balloon.fill",
            "sun.max.fill", "fish.fill", "bird.fill", "heart.fill",
        )
        const val PALETTE_SIZE = 6
    }
}

/**
 * Owns the list of viewer profiles, the active profile, and parental settings (tvOS
 * `ProfileStore`). Each profile's history and saved videos live in `Library`.
 */
class ProfileStore(context: Context) : SyncParticipant {
    private val prefs = context.getSharedPreferences("ftube.profiles", Context.MODE_PRIVATE)

    /** Set by the container when sync is wired up. */
    var sync: SyncSink? = null
    /** Each profile's lists, to clear a profile another TV deleted. */
    var library: Library? = null
    /** Whether a profile has been used (watched, saved, given a limit…), to tell it from an
     *  untouched default when joining a sync server. */
    var inUse: (String) -> Boolean = { false }
    /** Moves a profile's lists and screen time to another id (a local profile matched to one of
     *  the family's by name when joining a sync server). */
    var adopt: (from: String, to: String) -> Unit = { _, _ -> }

    private var storedProfiles by prefs.jsonPref("ftube.profiles", ListSerializer(Profile.serializer())) { emptyList() }
    /** Per-profile 4-digit PINs. A family convenience lock, not real security. */
    private var pins by prefs.jsonPref("ftube.profilePINs", MapSerializer(String.serializer(), String.serializer())) { emptyMap() }
    private var lastProfileId by prefs.stringPref("ftube.lastProfileID", "")

    private var storedChildSearch by prefs.boolPref("ftube.childSearchEnabled", true)

    /** Whether child profiles may use Search. Kids' search only queries the approved channels. */
    var childSearchEnabled: Boolean
        get() = storedChildSearch
        set(value) {
            storedChildSearch = value
            sync?.put(SyncSchema.FAMILY, SyncSchema.CHILD_SEARCH, SyncSchema.BoolValue.serializer(), SyncSchema.BoolValue(value))
        }

    /** Channels a parent has approved for child profiles. */
    var approvedChannels by prefs.jsonPref("ftube.approvedChannels", ListSerializer(Channel.serializer())) { emptyList() }
        private set

    val profiles: List<Profile> get() = storedProfiles

    /** The profile currently in use. `null` means "show the profile picker". */
    var current by mutableStateOf<Profile?>(null)
        private set

    val maxProfiles = 6
    val canAddProfile: Boolean get() = profiles.size < maxProfiles

    init {
        if (storedProfiles.isEmpty()) storedProfiles = defaultProfiles()
    }

    /** Two adults and one child to start with — all renamable. */
    private fun defaultProfiles() = listOf(
        Profile(name = "Profile 1", kind = Profile.Kind.ADULT, colorIndex = 0, symbol = "person.fill"),
        Profile(name = "Profile 2", kind = Profile.Kind.ADULT, colorIndex = 1, symbol = "person.crop.circle.fill"),
        Profile(name = "Kids", kind = Profile.Kind.CHILD, colorIndex = 2, symbol = "teddybear.fill"),
    )

    // Selection

    fun select(profile: Profile) {
        current = profile
        lastProfileId = profile.id
    }

    /** Returns to the profile picker. */
    fun signOut() {
        current = null
    }

    // CRUD

    fun add(profile: Profile) {
        if (!canAddProfile) return
        storedProfiles = storedProfiles + profile
        publish(profile)
    }

    fun update(profile: Profile) {
        if (storedProfiles.none { it.id == profile.id }) return
        storedProfiles = storedProfiles.map { if (it.id == profile.id) profile else it }
        if (current?.id == profile.id) current = profile
        publish(profile)
    }

    fun delete(profile: Profile, library: Library) {
        if (storedProfiles.size <= 1) return   // always keep at least one
        storedProfiles = storedProfiles.filter { it.id != profile.id }
        pins = pins - profile.id
        library.eraseData(profile.id)
        if (current?.id == profile.id) current = null
        sync?.delete(SyncSchema.PROFILE, profile.id)
    }

    private fun value(profile: Profile) = ProfileValue(
        profile.id, profile.name, profile.kind, profile.colorIndex, profile.symbol, pins[profile.id]?.takeIf { it.isNotEmpty() },
    )

    private fun publish(profile: Profile, at: Long? = null) {
        sync?.put(SyncSchema.PROFILE, profile.id, ProfileValue.serializer(), value(profile), at)
    }

    // Parental controls

    fun hasPin(profile: Profile): Boolean = !pins[profile.id].isNullOrEmpty()

    fun verify(candidate: String, profile: Profile): Boolean = !hasPin(profile) || candidate == pins[profile.id]

    fun setPin(pin: String?, profile: Profile) {
        pins = if (pin.isNullOrEmpty()) pins - profile.id else pins + (profile.id to pin)
        storedProfiles.firstOrNull { it.id == profile.id }?.let { publish(it) }
    }

    fun isApproved(channelId: String) = approvedChannels.any { it.id == channelId }

    fun approve(channel: Channel) {
        if (isApproved(channel.id)) return
        approvedChannels = approvedChannels + channel
        sync?.put(SyncSchema.APPROVED, channel.id, ChannelValue.serializer(), ChannelValue(channel))
    }

    fun removeApproved(channelId: String) {
        approvedChannels = approvedChannels.filter { it.id != channelId }
        sync?.delete(SyncSchema.APPROVED, channelId)
    }

    // region Sync

    override fun applyRemote(records: List<SyncRecord>) {
        for (r in records) when (r.ns) {
            SyncSchema.PROFILE -> if (r.deleted) removeRemote(r.key) else SyncSchema.decode(r, ProfileValue.serializer())?.let(::upsertRemote)
            SyncSchema.APPROVED -> if (r.deleted) {
                approvedChannels = approvedChannels.filter { it.id != r.key }
            } else SyncSchema.decode(r, ChannelValue.serializer())?.let { v ->
                approvedChannels = approvedChannels.filter { it.id != v.channel.id } + v.channel
            }
            SyncSchema.FAMILY -> if (r.key == SyncSchema.CHILD_SEARCH) {
                SyncSchema.decode(r, SyncSchema.BoolValue.serializer())?.let { storedChildSearch = it.value }
            }
        }
    }

    private fun upsertRemote(v: ProfileValue) {
        val profile = Profile(v.id, v.name, v.kind, v.colorIndex, v.symbol)
        storedProfiles = if (storedProfiles.any { it.id == v.id }) storedProfiles.map { if (it.id == v.id) profile else it }
        else storedProfiles + profile
        pins = if (v.pin.isNullOrEmpty()) pins - v.id else pins + (v.id to v.pin)
        if (current?.id == v.id) current = profile
    }

    private fun removeRemote(id: String) {
        if (storedProfiles.none { it.id == id }) return
        storedProfiles = storedProfiles.filter { it.id != id }
        pins = pins - id
        library?.eraseData(id)
        if (current?.id == id) current = null
    }

    /**
     * On joining a server that already has profiles, this TV's profiles that were never used
     * (the defaults a fresh install makes) are dropped rather than added to everyone's picker.
     * Everything else goes up, dated so the server's own copy wins any clash.
     */
    override fun seed(server: List<SyncRecord>): List<SyncRecord> {
        val onServer = server.filter { it.ns == SyncSchema.PROFILE }.associateBy { it.key }
        val serverHasProfiles = onServer.values.any { !it.deleted }
        if (serverHasProfiles) {
            // A profile here with the same name and kind as one of the family's is the same
            // person: its lists move over to that profile rather than making a twin.
            val family = onServer.values.filter { !it.deleted }.mapNotNull { SyncSchema.decode(it, ProfileValue.serializer()) }
            val matched = storedProfiles.mapNotNull { local ->
                if (local.id in onServer) return@mapNotNull null
                family.firstOrNull { it.kind == local.kind && it.name.trim().equals(local.name.trim(), ignoreCase = true) }
                    ?.takeIf { f -> storedProfiles.none { it.id == f.id } }?.let { local to it.id }
            }
            for ((local, familyId) in matched) {
                adopt(local.id, familyId)
                storedProfiles = storedProfiles.filter { it.id != local.id }
                pins = pins - local.id
                if (current?.id == local.id) current = null
                if (lastProfileId == local.id) lastProfileId = familyId
            }
            val defaults = defaultProfiles().map { it.name }.toSet()
            val unused = storedProfiles.filter {
                it.id !in onServer && it.name in defaults && pins[it.id].isNullOrEmpty() && !inUse(it.id)
            }
            if (unused.isNotEmpty()) {
                storedProfiles = storedProfiles - unused.toSet()
                pins = pins - unused.map { it.id }.toSet()
                if (current?.id in unused.map { it.id }) current = null
            }
        }
        val family = buildList {
            for (p in storedProfiles) add(record(SyncSchema.PROFILE, p.id, ProfileValue.serializer(), value(p)))
            for (ch in approvedChannels) add(record(SyncSchema.APPROVED, ch.id, ChannelValue.serializer(), ChannelValue(ch)))
            add(record(SyncSchema.FAMILY, SyncSchema.CHILD_SEARCH, SyncSchema.BoolValue.serializer(), SyncSchema.BoolValue(storedChildSearch)))
        }
        return family
    }

    // endregion
}

/** A record dated [at] — by default the dawn of time, so on joining the server's version wins. */
internal fun <T> record(ns: String, key: String, serializer: kotlinx.serialization.KSerializer<T>, value: T, at: Long = 1): SyncRecord =
    SyncRecord(ns, key, StoreJson.encodeToJsonElement(serializer, value), updatedAt = at)
