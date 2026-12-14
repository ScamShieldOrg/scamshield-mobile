package com.scamshield.scamshield_mobile.watcher

import android.content.Context
import android.content.pm.ApplicationInfo
import com.scamshield.scamshield_mobile.voip.PostCallConfigStore
import org.json.JSONArray
import org.json.JSONObject

data class WatcherLogEntry(
    val timestampMs: Long,
    val source: String,
    val sender: String,
    val bodyPreview: String,
    val action: String,
    val verdict: String?,
    val detail: String?,
    val localLatencyMs: Long,
) {
    fun toMap(): Map<String, Any?> = mapOf(
        "timestampMs" to timestampMs,
        "source" to source,
        "sender" to sender,
        "bodyPreview" to bodyPreview,
        "action" to action,
        "verdict" to verdict,
        "detail" to detail,
        "localLatencyMs" to localLatencyMs,
    )
}

object WatcherStore {
    private const val PREFS_NAME = "scamshield_watcher_proto"
    private const val KEY_ENABLED = "enabled"
    private const val KEY_API_BASE_URL = "api_base_url"
    private const val KEY_DEFAULT_API_BASE_URL = "default_api_base_url"
    private const val KEY_SMS_PREFIXES = "sms_prefixes"
    private const val KEY_ZALO_WHITELIST = "zalo_whitelist"
    private const val KEY_AUTH_TOKEN = "auth_token"
    private const val KEY_AUTH_ACCOUNT_KEY = "auth_account_key"
    private const val KEY_LOGS = "logs"
    private const val MAX_LOGS = 50
    private const val DEFAULT_API_BASE_URL = "http://10.0.2.2:8080/api"

    val dedupCache = DedupCache(windowMs = 5_000L)

    fun loadConfig(context: Context): WatcherConfig {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val enabled = prefs.getBoolean(KEY_ENABLED, true)
        val syncedDefault = prefs.getString(KEY_DEFAULT_API_BASE_URL, null)?.trim().orEmpty()
        val fallback = syncedDefault.ifEmpty { DEFAULT_API_BASE_URL }
        val apiBaseUrl = prefs.getString(KEY_API_BASE_URL, null)
            ?.trim()
            .orEmpty()
            .ifEmpty { fallback }
        val smsRaw = prefs.getString(KEY_SMS_PREFIXES, "0987,0999") ?: ""
        val zaloRaw = prefs.getString(KEY_ZALO_WHITELIST, "Gia dinh,Me") ?: ""
        return WatcherConfig(
            enabled = enabled,
            apiBaseUrl = apiBaseUrl,
            smsPrefixes = splitCsv(smsRaw),
            zaloWhitelist = splitCsv(zaloRaw),
        )
    }

    fun saveDefaultApiBaseUrl(context: Context, apiBaseUrl: String?) {
        val cleaned = apiBaseUrl?.trim()?.trimEnd('/').orEmpty()
        if (cleaned.isEmpty()) return
        val normalized = ensureApiSuffix(cleaned)
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_DEFAULT_API_BASE_URL, normalized)
            .apply()
    }

    fun resolveApiBaseUrl(context: Context): String {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        if (isDebuggable(context)) {
            val explicit = prefs.getString(KEY_API_BASE_URL, null)?.trim().orEmpty()
            if (explicit.isNotEmpty()) {
                return ensureApiSuffix(explicit)
            }
        }
        val syncedDefault = prefs.getString(KEY_DEFAULT_API_BASE_URL, null)?.trim().orEmpty()
        if (syncedDefault.isNotEmpty()) {
            return ensureApiSuffix(syncedDefault)
        }
        val postCallSynced = PostCallConfigStore.load(context).syncedDefaultApiBaseUrl.trim()
        if (postCallSynced.isNotEmpty()) {
            return ensureApiSuffix(postCallSynced)
        }
        return DEFAULT_API_BASE_URL
    }

    fun readAuthToken(context: Context): String? {
        return context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .getString(KEY_AUTH_TOKEN, null)
            ?.trim()
            ?.takeIf { it.isNotEmpty() }
    }

    fun readAuthTokenForAccount(context: Context, accountKey: String?): String? {
        val expectedAccount = SmsAnalysisRepository.normalizeAccountKey(accountKey) ?: return null
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val storedAccount = SmsAnalysisRepository.normalizeAccountKey(
            prefs.getString(KEY_AUTH_ACCOUNT_KEY, null),
        )
        if (storedAccount != expectedAccount) return null
        return prefs.getString(KEY_AUTH_TOKEN, null)
            ?.trim()
            ?.takeIf { it.isNotEmpty() }
    }

    fun saveAuthToken(context: Context, token: String?, accountKey: String? = null) {
        val cleaned = token?.trim().orEmpty()
        val cleanedAccount = SmsAnalysisRepository.normalizeAccountKey(accountKey)
        val editor = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE).edit()
        if (cleaned.isEmpty()) {
            editor.remove(KEY_AUTH_TOKEN)
            editor.remove(KEY_AUTH_ACCOUNT_KEY)
        } else {
            editor.putString(KEY_AUTH_TOKEN, cleaned)
            if (cleanedAccount != null) {
                editor.putString(KEY_AUTH_ACCOUNT_KEY, cleanedAccount)
            } else {
                editor.remove(KEY_AUTH_ACCOUNT_KEY)
            }
        }
        editor.apply()
    }

    fun clearAuthTokenIfAccountMismatch(context: Context, activeAccountKey: String?) {
        val targetAccount = SmsAnalysisRepository.normalizeAccountKey(activeAccountKey)
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val storedAccount = SmsAnalysisRepository.normalizeAccountKey(
            prefs.getString(KEY_AUTH_ACCOUNT_KEY, null),
        )
        if (targetAccount == null || storedAccount != targetAccount) {
            prefs.edit()
                .remove(KEY_AUTH_TOKEN)
                .remove(KEY_AUTH_ACCOUNT_KEY)
                .apply()
        }
    }

    private fun isDebuggable(context: Context): Boolean {
        return try {
            (context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
        } catch (_: Exception) {
            false
        }
    }

    private fun ensureApiSuffix(rawUrl: String): String {
        val cleaned = rawUrl.trim().trimEnd('/')
        if (cleaned.isEmpty()) return DEFAULT_API_BASE_URL
        return if (cleaned.endsWith("/api", ignoreCase = true)) cleaned else "$cleaned/api"
    }

    fun saveConfig(
        context: Context,
        enabled: Boolean,
        apiBaseUrl: String,
        smsPrefixes: List<String>,
        zaloWhitelist: List<String>,
    ) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        prefs.edit()
            .putBoolean(KEY_ENABLED, enabled)
            .putString(KEY_API_BASE_URL, apiBaseUrl.trim().ifEmpty { DEFAULT_API_BASE_URL })
            .putString(KEY_SMS_PREFIXES, smsPrefixes.map { it.trim() }.filter { it.isNotEmpty() }.joinToString(","))
            .putString(KEY_ZALO_WHITELIST, zaloWhitelist.map { it.trim() }.filter { it.isNotEmpty() }.joinToString(","))
            .apply()
    }

    fun readGuestToken(context: Context): String? {
        return context.getSharedPreferences("guest_session", Context.MODE_PRIVATE)
            .getString("token", null)
    }

    fun writeGuestToken(context: Context, token: String) {
        context.getSharedPreferences("guest_session", Context.MODE_PRIVATE)
            .edit()
            .putString("token", token)
            .apply()
    }

    @Synchronized
    fun appendLog(context: Context, entry: WatcherLogEntry) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val existing = try {
            JSONArray(prefs.getString(KEY_LOGS, "[]") ?: "[]")
        } catch (_: Exception) {
            JSONArray()
        }
        val updated = JSONArray()
        updated.put(
            JSONObject().apply {
                put("timestampMs", entry.timestampMs)
                put("source", entry.source)
                put("sender", entry.sender)
                put("bodyPreview", entry.bodyPreview.take(120))
                put("action", entry.action)
                put("verdict", entry.verdict)
                put("detail", entry.detail)
                put("localLatencyMs", entry.localLatencyMs)
            },
        )
        val limit = minOf(existing.length(), MAX_LOGS - 1)
        for (i in 0 until limit) {
            updated.put(existing.get(i))
        }
        prefs.edit().putString(KEY_LOGS, updated.toString()).apply()
    }

    @Synchronized
    fun readLogs(context: Context): List<Map<String, Any?>> {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val array = try {
            JSONArray(prefs.getString(KEY_LOGS, "[]") ?: "[]")
        } catch (_: Exception) {
            return emptyList()
        }
        val result = ArrayList<Map<String, Any?>>(array.length())
        for (i in 0 until array.length()) {
            val obj = array.optJSONObject(i) ?: continue
            result.add(
                mapOf(
                    "timestampMs" to obj.optLong("timestampMs"),
                    "source" to obj.optString("source"),
                    "sender" to obj.optString("sender"),
                    "bodyPreview" to obj.optString("bodyPreview"),
                    "action" to obj.optString("action"),
                    "verdict" to obj.opt("verdict")?.takeIf { it != JSONObject.NULL }?.toString(),
                    "detail" to obj.opt("detail")?.takeIf { it != JSONObject.NULL }?.toString(),
                    "localLatencyMs" to obj.optLong("localLatencyMs"),
                ),
            )
        }
        return result
    }

    @Synchronized
    fun clearLogs(context: Context) {
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_LOGS, "[]")
            .apply()
        dedupCache.clear()
    }

    private fun splitCsv(raw: String): List<String> {
        return raw.split(",", "\n")
            .map { it.trim() }
            .filter { it.isNotEmpty() }
    }
}
