package com.scamshield.scamshield_mobile.callerid

import android.content.Context
import android.util.Log
import androidx.core.util.AtomicFile
import com.scamshield.scamshield_mobile.call.CallNumberMatcher
import com.scamshield.scamshield_mobile.voip.PostCallConfigStore
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileNotFoundException
import java.io.FileOutputStream
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference

object CallerIdDirectoryStore {
    private const val TAG = "ScamShieldCallerId"
    const val PREFS_NAME = "scamshield_caller_id_prefs"
    private const val KEY_ENABLED = "enabled"
    private const val KEY_API_BASE_URL = "api_base_url"
    private const val KEY_SYNCED_AT_MS = "synced_at_ms"
    private const val DIRECTORY_FILE_NAME = "caller_id_directory.json"
    private const val DIRECTORY_TMP_FILE_NAME = "caller_id_directory.json.tmp"
    const val HIT_CACHE_TTL_MS = 10L * 60L * 1000L
    const val MISS_CACHE_TTL_MS = 2L * 60L * 1000L
    const val DIRECTORY_MAX_AGE_MS = 7L * 24L * 60L * 60L * 1000L
    private const val MAX_LIVE_CACHE_ENTRIES = 256

    private data class CachedLookup(
        val match: CallerIdMatch?,
        val cachedAtMs: Long,
    )

    private val fileLock = Any()
    private val directoryRef = AtomicReference<CallerIdDirectorySnapshot?>(null)
    private val diskLoaded = AtomicBoolean(false)
    private val liveLookupCache = ConcurrentHashMap<String, CachedLookup>()

    @Volatile
    internal var clock: () -> Long = System::currentTimeMillis

    fun isEnabled(context: Context): Boolean {
        return context.applicationContext
            .getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .getBoolean(KEY_ENABLED, true)
    }

    fun setEnabled(context: Context, enabled: Boolean) {
        context.applicationContext
            .getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putBoolean(KEY_ENABLED, enabled)
            .apply()
    }

    fun setApiBaseUrl(context: Context, apiBaseUrl: String?) {
        val cleaned = apiBaseUrl?.trim().orEmpty()
        if (cleaned.isEmpty()) return
        val normalized = PostCallConfigStore.stripApiSuffix(cleaned)
        val appContext = context.applicationContext
        val prefs = appContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val previous = resolveApiBaseUrl(appContext)
        val changed = previous.isNotEmpty() && !previous.equals(normalized, ignoreCase = true)
        val editor = prefs.edit().putString(KEY_API_BASE_URL, normalized)
        if (changed) {
            synchronized(fileLock) {
                directoryRef.set(null)
                diskLoaded.set(false)
                AtomicFile(File(appContext.filesDir, DIRECTORY_FILE_NAME)).delete()
                File(appContext.filesDir, DIRECTORY_TMP_FILE_NAME).delete()
            }
            liveLookupCache.clear()
            editor.putLong(KEY_SYNCED_AT_MS, 0L)
        }
        editor.apply()
    }

    fun resolveApiBaseUrl(context: Context): String {
        val appContext = context.applicationContext
        val stored = appContext
            .getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .getString(KEY_API_BASE_URL, null)
            ?.trim()
            .orEmpty()
        if (stored.isNotEmpty()) {
            return PostCallConfigStore.stripApiSuffix(stored)
        }
        val fallback = PostCallConfigStore.load(appContext).apiBaseUrl.trim()
        return if (fallback.isNotEmpty()) {
            PostCallConfigStore.stripApiSuffix(fallback)
        } else {
            ""
        }
    }

    fun getSyncedAtMs(context: Context): Long {
        return context.applicationContext
            .getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .getLong(KEY_SYNCED_AT_MS, 0L)
    }

    fun loadDirectory(context: Context): CallerIdDirectorySnapshot? {
        if (diskLoaded.get()) {
            return directoryRef.get()
        }
        synchronized(fileLock) {
            if (diskLoaded.get()) {
                return directoryRef.get()
            }
            val loaded = readSnapshotFromDiskLocked(context.applicationContext)
            directoryRef.set(loaded)
            diskLoaded.set(true)
            return loaded
        }
    }

    fun saveDirectory(context: Context, snapshot: CallerIdDirectorySnapshot): Boolean {
        val appContext = context.applicationContext
        val persisted = synchronized(fileLock) {
            val ok = writeSnapshotToDiskLocked(appContext, snapshot)
            directoryRef.set(snapshot)
            diskLoaded.set(true)
            ok
        }
        liveLookupCache.clear()
        if (persisted) {
            appContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putLong(KEY_SYNCED_AT_MS, snapshot.syncedAtMs)
                .apply()
        }
        return persisted
    }

    fun cacheLiveLookup(
        canonical: String,
        match: CallerIdMatch?,
        nowMs: Long = clock(),
    ) {
        val normalized = CallNumberMatcher.normalize(canonical)
        if (normalized.length < CallerIdDirectoryClient.MIN_CALLER_ID_DIGITS) return
        if (liveLookupCache.size >= MAX_LIVE_CACHE_ENTRIES) {
            pruneExpiredLiveCache(nowMs)
            if (liveLookupCache.size >= MAX_LIVE_CACHE_ENTRIES) {
                liveLookupCache.clear()
            }
        }
        liveLookupCache[normalized] = CachedLookup(match = match, cachedAtMs = nowMs)
    }

    fun lookupLocal(context: Context, rawNumber: String): LocalLookupResult {
        val canonical = CallNumberMatcher.normalize(rawNumber)
        if (canonical.length < CallerIdDirectoryClient.MIN_CALLER_ID_DIGITS) {
            return LocalLookupResult.NotCached
        }
        val nowMs = clock()
        val rawSnapshot = loadDirectory(context)
        val snapshot = rawSnapshot?.takeUnless { loaded ->
            loaded.syncedAtMs > 0L &&
                (nowMs - loaded.syncedAtMs > DIRECTORY_MAX_AGE_MS || nowMs < loaded.syncedAtMs)
        }
        val dirBlacklist = snapshot?.blacklistByCanonical?.get(canonical)
        if (dirBlacklist != null) {
            return LocalLookupResult.CacheHit(dirBlacklist)
        }

        val liveEntry = resolveFreshLiveEntry(canonical, nowMs)
        val liveMatch = liveEntry?.match
        if (liveMatch is CallerIdMatch.Blacklist) {
            return LocalLookupResult.CacheHit(liveMatch)
        }

        val dirWhitelist = snapshot?.whitelistByCanonical?.get(canonical)
        if (dirWhitelist != null) {
            return LocalLookupResult.CacheHit(dirWhitelist)
        }
        if (liveMatch is CallerIdMatch.Whitelist) {
            return LocalLookupResult.CacheHit(liveMatch)
        }
        if (liveEntry != null) {
            return LocalLookupResult.CachedMiss
        }
        return LocalLookupResult.NotCached
    }

    internal fun resetForTesting(context: Context? = null) {
        synchronized(fileLock) {
            directoryRef.set(null)
            diskLoaded.set(false)
            if (context != null) {
                val appContext = context.applicationContext
                AtomicFile(File(appContext.filesDir, DIRECTORY_FILE_NAME)).delete()
                File(appContext.filesDir, DIRECTORY_TMP_FILE_NAME).delete()
                appContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                    .edit()
                    .clear()
                    .apply()
            }
        }
        liveLookupCache.clear()
        clock = System::currentTimeMillis
    }

    private fun resolveFreshLiveEntry(canonical: String, nowMs: Long): CachedLookup? {
        val entry = liveLookupCache[canonical] ?: return null
        val ttlMs = if (entry.match != null) HIT_CACHE_TTL_MS else MISS_CACHE_TTL_MS
        val elapsedMs = nowMs - entry.cachedAtMs
        if (elapsedMs < 0L || elapsedMs > ttlMs) {
            liveLookupCache.remove(canonical, entry)
            return null
        }
        return entry
    }

    private fun pruneExpiredLiveCache(nowMs: Long) {
        val iterator = liveLookupCache.entries.iterator()
        while (iterator.hasNext()) {
            val (_, entry) = iterator.next()
            val ttlMs = if (entry.match != null) HIT_CACHE_TTL_MS else MISS_CACHE_TTL_MS
            val elapsedMs = nowMs - entry.cachedAtMs
            if (elapsedMs < 0L || elapsedMs > ttlMs) {
                iterator.remove()
            }
        }
    }

    private fun writeSnapshotToDiskLocked(
        appContext: Context,
        snapshot: CallerIdDirectorySnapshot,
    ): Boolean {
        val root = JSONObject().apply {
            put("syncedAtMs", snapshot.syncedAtMs)
            put(
                "blacklist",
                JSONArray().apply {
                    for (entry in snapshot.blacklistByCanonical.values) {
                        put(
                            JSONObject().apply {
                                put("canonicalNumber", entry.canonicalNumber)
                                put("displayNumber", entry.displayNumber)
                                put("categoryName", entry.categoryName)
                                put("severityLabel", entry.severityLabel)
                                put("warningCount", entry.warningCount)
                                put("description", entry.description)
                            },
                        )
                    }
                },
            )
            put(
                "whitelist",
                JSONArray().apply {
                    for (entry in snapshot.whitelistByCanonical.values) {
                        put(
                            JSONObject().apply {
                                put("canonicalNumber", entry.canonicalNumber)
                                put("displayNumber", entry.displayNumber)
                                put("organizationName", entry.organizationName)
                                put("brandName", entry.brandName)
                                put("verificationReason", entry.verificationReason)
                            },
                        )
                    }
                },
            )
        }
        val payload = root.toString().toByteArray(Charsets.UTF_8)
        val atomicFile = AtomicFile(File(appContext.filesDir, DIRECTORY_FILE_NAME))
        var outputStream: FileOutputStream? = null
        return try {
            outputStream = atomicFile.startWrite()
            outputStream.write(payload)
            atomicFile.finishWrite(outputStream)
            true
        } catch (error: Exception) {
            if (outputStream != null) {
                atomicFile.failWrite(outputStream)
            }
            Log.w(TAG, "WRITE_DIRECTORY_FAILED: ${error.message}")
            false
        }
    }

    private fun readSnapshotFromDiskLocked(appContext: Context): CallerIdDirectorySnapshot? {
        val atomicFile = AtomicFile(File(appContext.filesDir, DIRECTORY_FILE_NAME))
        val raw = try {
            atomicFile.readFully().toString(Charsets.UTF_8)
        } catch (_: FileNotFoundException) {
            return null
        } catch (error: Exception) {
            Log.w(TAG, "READ_DIRECTORY_FAILED: ${error.message}")
            return null
        }
        return try {
            val root = JSONObject(raw)
            val syncedAtMs = root.optLong("syncedAtMs", 0L)
            val blacklistMap = LinkedHashMap<String, CallerIdMatch.Blacklist>()
            val blacklistArray = root.optJSONArray("blacklist")
            if (blacklistArray != null) {
                for (i in 0 until blacklistArray.length()) {
                    val obj = blacklistArray.optJSONObject(i) ?: continue
                    val canonical = obj.optString("canonicalNumber", "").trim()
                    if (canonical.length < CallerIdDirectoryClient.MIN_CALLER_ID_DIGITS) continue
                    blacklistMap[canonical] = CallerIdMatch.Blacklist(
                        canonicalNumber = canonical,
                        displayNumber = obj.optString("displayNumber", canonical),
                        categoryName = obj.optString("categoryName", ""),
                        severityLabel = obj.optString("severityLabel", ""),
                        warningCount = obj.optLong("warningCount", 0L).coerceAtLeast(0L),
                        description = obj.optString("description", ""),
                    )
                }
            }
            val whitelistMap = LinkedHashMap<String, CallerIdMatch.Whitelist>()
            val whitelistArray = root.optJSONArray("whitelist")
            if (whitelistArray != null) {
                for (i in 0 until whitelistArray.length()) {
                    val obj = whitelistArray.optJSONObject(i) ?: continue
                    val canonical = obj.optString("canonicalNumber", "").trim()
                    if (canonical.length < CallerIdDirectoryClient.MIN_CALLER_ID_DIGITS) continue
                    whitelistMap[canonical] = CallerIdMatch.Whitelist(
                        canonicalNumber = canonical,
                        displayNumber = obj.optString("displayNumber", canonical),
                        organizationName = obj.optString("organizationName", ""),
                        brandName = obj.optString("brandName", ""),
                        verificationReason = obj.optString("verificationReason", ""),
                    )
                }
            }
            CallerIdDirectorySnapshot(
                blacklistByCanonical = blacklistMap,
                whitelistByCanonical = whitelistMap,
                syncedAtMs = syncedAtMs,
            )
        } catch (error: Exception) {
            Log.w(TAG, "READ_DIRECTORY_FAILED: ${error.message}")
            null
        }
    }
}
