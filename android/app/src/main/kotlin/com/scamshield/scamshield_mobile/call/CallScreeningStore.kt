package com.scamshield.scamshield_mobile.call

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

data class CallLogEntry(
    val timestampMs: Long,
    val rawNumber: String,
    val normalizedNumber: String,
    val action: String,
    val reason: String,
    val latencyMs: Long,
)

object CallScreeningStore {
    private const val PREFS_NAME = "scamshield_call_screening_proto"
    private const val KEY_ENABLED = "enabled"
    private const val KEY_BLACKLIST = "blacklist"
    private const val KEY_LOGS = "logs"
    private const val MAX_LOGS = 50
    private const val DEFAULT_BLACKLIST = "0999888777,+84999111222"

    fun loadConfig(context: Context): CallScreenConfig {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val enabled = prefs.getBoolean(KEY_ENABLED, true)
        val rawList = prefs.getString(KEY_BLACKLIST, DEFAULT_BLACKLIST) ?: DEFAULT_BLACKLIST
        return CallScreenConfig(
            enabled = enabled,
            blacklist = splitCsv(rawList),
        )
    }

    fun saveConfig(context: Context, enabled: Boolean, blacklist: List<String>) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        prefs.edit()
            .putBoolean(KEY_ENABLED, enabled)
            .putString(KEY_BLACKLIST, blacklist.map { it.trim() }.filter { it.isNotEmpty() }.joinToString(","))
            .apply()
    }

    @Synchronized
    fun appendLog(context: Context, entry: CallLogEntry) {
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
                put("rawNumber", entry.rawNumber)
                put("normalizedNumber", entry.normalizedNumber)
                put("action", entry.action)
                put("reason", entry.reason)
                put("latencyMs", entry.latencyMs)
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
                    "rawNumber" to obj.optString("rawNumber"),
                    "normalizedNumber" to obj.optString("normalizedNumber"),
                    "action" to obj.optString("action"),
                    "reason" to obj.optString("reason"),
                    "latencyMs" to obj.optLong("latencyMs"),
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
    }

    private fun splitCsv(raw: String): List<String> {
        return raw.split(",", "\n")
            .map { it.trim() }
            .filter { it.isNotEmpty() }
    }
}
