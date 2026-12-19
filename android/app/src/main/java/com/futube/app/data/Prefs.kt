package com.futube.app.data

import android.content.SharedPreferences
import androidx.compose.runtime.mutableStateOf
import androidx.core.content.edit
import kotlinx.serialization.KSerializer
import kotlinx.serialization.json.Json
import kotlin.properties.ReadWriteProperty
import kotlin.reflect.KProperty

/** JSON for everything persisted locally. Lenient on read so older data never fails to load. */
val StoreJson = Json {
    ignoreUnknownKeys = true
    coerceInputValues = true
    explicitNulls = false
}

/**
 * A preference that Compose can observe: reading it in a composable subscribes to changes, and
 * writing it persists immediately. SharedPreferences rather than DataStore so every store reads
 * synchronously at start-up — the equivalent of `UserDefaults` in the tvOS app. Unlike tvOS,
 * Android app storage is durable and has no small size budget.
 */
class Pref<T>(
    private val prefs: SharedPreferences,
    private val key: String,
    private val read: SharedPreferences.(String) -> T,
    private val write: SharedPreferences.Editor.(String, T) -> Unit,
) : ReadWriteProperty<Any?, T> {
    private val state = mutableStateOf(prefs.read(key))
    var value: T
        get() = state.value
        set(value) {
            state.value = value
            prefs.edit { write(key, value) }
        }
    /** Whether it was ever set, as opposed to reading its default. */
    val isSet: Boolean get() = prefs.contains(key)
    override fun getValue(thisRef: Any?, property: KProperty<*>): T = value
    override fun setValue(thisRef: Any?, property: KProperty<*>, value: T) {
        this.value = value
    }
}

fun SharedPreferences.stringPref(key: String, default: String) =
    Pref(this, key, { getString(it, null) ?: default }, { k, v -> putString(k, v) })

fun SharedPreferences.boolPref(key: String, default: Boolean) =
    Pref(this, key, { if (contains(it)) getBoolean(it, default) else default }, { k, v -> putBoolean(k, v) })

fun SharedPreferences.intPref(key: String, default: Int) =
    Pref(this, key, { if (contains(it)) getInt(it, default) else default }, { k, v -> putInt(k, v) })

fun <T> SharedPreferences.jsonPref(key: String, serializer: KSerializer<T>, default: () -> T) =
    Pref(
        this, key,
        { getString(it, null)?.let { raw -> runCatching { StoreJson.decodeFromString(serializer, raw) }.getOrNull() } ?: default() },
        { k, v -> putString(k, StoreJson.encodeToString(serializer, v)) },
    )
