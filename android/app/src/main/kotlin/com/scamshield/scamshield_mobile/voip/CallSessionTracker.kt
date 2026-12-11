package com.scamshield.scamshield_mobile.voip

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

data class CallHistoryEntry(
    val timestampMs: Long,
    val number: String,
    val state: String,
    val durationSec: Long,
) {
    fun toMap(): Map<String, Any?> = mapOf(
        "timestampMs" to timestampMs,
        "number" to number,
        "state" to state,
        "durationSec" to durationSec,
    )
}

data class EndedCallTrigger(
    val callNumber: String,
    val callStartMs: Long,
    val callEndMs: Long,
    val durationSec: Long,
)

sealed class CallStateTransition {
    data class Append(val entry: CallHistoryEntry, val endedTrigger: EndedCallTrigger? = null) : CallStateTransition()
    data class UpdateLatestNumber(val state: String, val number: String) : CallStateTransition()
    data object Ignore : CallStateTransition()
}

data class CallTranscriptEntry(
    val timestampMs: Long,
    val callNumber: String,
    val filename: String,
    val audioUri: String = "",
    val durationSec: Long,
    val transcript: String,
    val verdict: String,
    val riskScore: Double,
    val tierExecuted: Int,
    val scamType: String,
    val summary: String,
    val evidence: List<String>,
    val sttLatencyMs: Double,
    val aiLatencyMs: Double,
) {
    fun toMap(): Map<String, Any?> = mapOf(
        "timestampMs" to timestampMs,
        "callNumber" to callNumber,
        "filename" to filename,
        "audioUri" to audioUri,
        "durationSec" to durationSec,
        "transcript" to transcript,
        "verdict" to verdict,
        "riskScore" to riskScore,
        "tierExecuted" to tierExecuted,
        "scamType" to scamType,
        "summary" to summary,
        "evidence" to evidence,
        "sttLatencyMs" to sttLatencyMs,
        "aiLatencyMs" to aiLatencyMs,
    )
}

/**
 * Deduplicates Android's repeated PHONE_STATE broadcasts so each real phone call logs
 * at most 1 RINGING, 1 ANSWERED (or OUTGOING), and 1 ENDED (or MISSED_OR_REJECTED).
 */
class CallSessionStateMachine {
    private var currentState: String = "IDLE"
    private var activeNumber: String = "Unknown"
    private var ringingStartMs: Long? = null
    private var offhookStartMs: Long? = null
    private var sawRinging: Boolean = false

    @Synchronized
    fun onStateChanged(state: String, incomingNumber: String?, nowMs: Long): CallStateTransition {
        val cleanedNumber = incomingNumber?.trim().orEmpty()
        val hadUnknownNumber = activeNumber == "Unknown"
        if (cleanedNumber.isNotEmpty()) {
            activeNumber = cleanedNumber
        }

        return when (state) {
            "RINGING" -> {
                if (currentState == "RINGING") {
                    if (hadUnknownNumber && cleanedNumber.isNotEmpty()) {
                        CallStateTransition.UpdateLatestNumber("RINGING", cleanedNumber)
                    } else {
                        CallStateTransition.Ignore
                    }
                } else {
                    currentState = "RINGING"
                    sawRinging = true
                    ringingStartMs = nowMs
                    CallStateTransition.Append(
                        CallHistoryEntry(
                            timestampMs = nowMs,
                            number = activeNumber,
                            state = "RINGING",
                            durationSec = 0L,
                        ),
                    )
                }
            }

            "OFFHOOK" -> {
                if (currentState == "OFFHOOK") {
                    if (hadUnknownNumber && cleanedNumber.isNotEmpty()) {
                        CallStateTransition.UpdateLatestNumber(
                            if (sawRinging) "ANSWERED" else "OUTGOING",
                            cleanedNumber,
                        )
                    } else {
                        CallStateTransition.Ignore
                    }
                } else {
                    currentState = "OFFHOOK"
                    offhookStartMs = nowMs
                    val label = if (sawRinging) "ANSWERED" else "OUTGOING"
                    CallStateTransition.Append(
                        CallHistoryEntry(
                            timestampMs = nowMs,
                            number = activeNumber,
                            state = label,
                            durationSec = 0L,
                        ),
                    )
                }
            }

            "IDLE" -> {
                if (currentState == "IDLE") {
                    CallStateTransition.Ignore
                } else {
                    val start = offhookStartMs
                    val durationSec = if (start != null && nowMs >= start) (nowMs - start) / 1000L else 0L
                    val finalState = when {
                        start != null -> "ENDED"
                        sawRinging -> "MISSED_OR_REJECTED"
                        else -> "ENDED"
                    }
                    val numberForRecord = activeNumber
                    val trigger = if (start != null && durationSec >= 1L) {
                        EndedCallTrigger(
                            callNumber = numberForRecord,
                            callStartMs = start,
                            callEndMs = nowMs,
                            durationSec = durationSec,
                        )
                    } else {
                        null
                    }
                    currentState = "IDLE"
                    activeNumber = "Unknown"
                    ringingStartMs = null
                    offhookStartMs = null
                    sawRinging = false
                    CallStateTransition.Append(
                        entry = CallHistoryEntry(
                            timestampMs = nowMs,
                            number = numberForRecord,
                            state = finalState,
                            durationSec = durationSec,
                        ),
                        endedTrigger = trigger,
                    )
                }
            }

            else -> CallStateTransition.Ignore
        }
    }
}

data class PostCallConfig(
    val autoSyncEnabled: Boolean,
    val apiBaseUrl: String,
    val recordingTreeUri: String,
    val lastScanStatus: String,
)

object PostCallConfigStore {
    private const val PREFS_NAME = "scamshield_postcall_config_v2"
    private const val KEY_AUTO_SYNC = "auto_sync_enabled"
    private const val KEY_API_BASE_URL = "api_base_url"
    private const val KEY_TREE_URI = "recording_tree_uri"
    private const val KEY_LAST_STATUS = "last_scan_status"

    private fun defaultApiBaseUrl(): String {
        val fp = android.os.Build.FINGERPRINT.lowercase()
        val model = android.os.Build.MODEL.lowercase()
        val hw = android.os.Build.HARDWARE.lowercase()
        val isEmulator = fp.contains("generic") || fp.contains("emulator") ||
            model.contains("sdk_gphone") || model.contains("emulator") ||
            hw.contains("ranchu") || hw.contains("goldfish")
        return if (isEmulator) "http://10.0.2.2:8090" else "http://127.0.0.1:8090"
    }

    fun load(context: Context): PostCallConfig {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val fallback = defaultApiBaseUrl()
        return PostCallConfig(
            autoSyncEnabled = prefs.getBoolean(KEY_AUTO_SYNC, true),
            apiBaseUrl = prefs.getString(KEY_API_BASE_URL, fallback)
                ?.trim()
                .orEmpty()
                .ifEmpty { fallback },
            recordingTreeUri = prefs.getString(KEY_TREE_URI, "")?.trim().orEmpty(),
            lastScanStatus = prefs.getString(KEY_LAST_STATUS, "Chưa quét bản ghi âm nào.")?.trim().orEmpty(),
        )
    }

    fun save(context: Context, autoSyncEnabled: Boolean, apiBaseUrl: String) {
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putBoolean(KEY_AUTO_SYNC, autoSyncEnabled)
            .putString(KEY_API_BASE_URL, apiBaseUrl.trim().ifEmpty { defaultApiBaseUrl() })
            .apply()
    }

    fun saveRecordingTreeUri(context: Context, uriString: String) {
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_TREE_URI, uriString.trim())
            .apply()
    }

    fun updateLastStatus(context: Context, status: String) {
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_LAST_STATUS, status.trim())
            .apply()
    }
}

object CallHistoryStore {
    private const val PREFS_NAME = "scamshield_call_history_v2"
    private const val KEY_HISTORY = "call_history"
    private const val MAX_ENTRIES = 60

    val stateMachine = CallSessionStateMachine()

    @Synchronized
    fun append(context: Context, entry: CallHistoryEntry) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val existing = readJsonArray(prefs.getString(KEY_HISTORY, "[]"))
        val updated = JSONArray()
        updated.put(
            JSONObject().apply {
                put("timestampMs", entry.timestampMs)
                put("number", entry.number)
                put("state", entry.state)
                put("durationSec", entry.durationSec)
            },
        )
        val limit = minOf(existing.length(), MAX_ENTRIES - 1)
        for (i in 0 until limit) {
            updated.put(existing.get(i))
        }
        prefs.edit().putString(KEY_HISTORY, updated.toString()).apply()
    }

    @Synchronized
    fun updateLatestNumber(context: Context, expectedState: String, number: String) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val existing = readJsonArray(prefs.getString(KEY_HISTORY, "[]"))
        if (existing.length() == 0) return
        val latest = existing.optJSONObject(0) ?: return
        if (latest.optString("state") == expectedState) {
            latest.put("number", number)
            prefs.edit().putString(KEY_HISTORY, existing.toString()).apply()
        }
    }

    @Synchronized
    fun readAll(context: Context): List<Map<String, Any?>> {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val array = readJsonArray(prefs.getString(KEY_HISTORY, "[]"))
        val result = ArrayList<Map<String, Any?>>(array.length())
        for (i in 0 until array.length()) {
            val obj = array.optJSONObject(i) ?: continue
            result.add(
                mapOf(
                    "timestampMs" to obj.optLong("timestampMs"),
                    "number" to obj.optString("number"),
                    "state" to obj.optString("state"),
                    "durationSec" to obj.optLong("durationSec"),
                ),
            )
        }
        return result
    }

    @Synchronized
    fun clear(context: Context) {
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_HISTORY, "[]")
            .apply()
    }

    private fun readJsonArray(raw: String?): JSONArray {
        return try {
            JSONArray(raw ?: "[]")
        } catch (_: Exception) {
            JSONArray()
        }
    }
}

object CallTranscriptStore {
    private const val PREFS_NAME = "scamshield_call_transcripts_v2"
    private const val KEY_TRANSCRIPTS = "transcripts"
    private const val KEY_PROCESSED = "processed_keys"
    private const val MAX_ENTRIES = 40

    @Synchronized
    fun append(context: Context, entry: CallTranscriptEntry) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val existing = try {
            JSONArray(prefs.getString(KEY_TRANSCRIPTS, "[]") ?: "[]")
        } catch (_: Exception) {
            JSONArray()
        }
        val updated = JSONArray()
        updated.put(
            JSONObject().apply {
                put("timestampMs", entry.timestampMs)
                put("callNumber", entry.callNumber)
                put("filename", entry.filename)
                put("audioUri", entry.audioUri)
                put("durationSec", entry.durationSec)
                put("transcript", entry.transcript)
                put("verdict", entry.verdict)
                put("riskScore", entry.riskScore)
                put("tierExecuted", entry.tierExecuted)
                put("scamType", entry.scamType)
                put("summary", entry.summary)
                put("evidence", JSONArray(entry.evidence))
                put("sttLatencyMs", entry.sttLatencyMs)
                put("aiLatencyMs", entry.aiLatencyMs)
            },
        )
        val limit = minOf(existing.length(), MAX_ENTRIES - 1)
        for (i in 0 until limit) {
            updated.put(existing.get(i))
        }
        prefs.edit().putString(KEY_TRANSCRIPTS, updated.toString()).apply()
    }

    @Synchronized
    fun readAll(context: Context): List<Map<String, Any?>> {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val array = try {
            JSONArray(prefs.getString(KEY_TRANSCRIPTS, "[]") ?: "[]")
        } catch (_: Exception) {
            return emptyList()
        }
        val result = ArrayList<Map<String, Any?>>(array.length())
        for (i in 0 until array.length()) {
            val obj = array.optJSONObject(i) ?: continue
            val evArray = obj.optJSONArray("evidence")
            val evidence = ArrayList<String>()
            if (evArray != null) {
                for (j in 0 until evArray.length()) {
                    val item = evArray.optString(j, "")
                    if (item.isNotEmpty()) evidence.add(item)
                }
            }
            result.add(
                mapOf(
                    "timestampMs" to obj.optLong("timestampMs"),
                    "callNumber" to obj.optString("callNumber"),
                    "filename" to obj.optString("filename"),
                    "audioUri" to obj.optString("audioUri", ""),
                    "durationSec" to obj.optLong("durationSec"),
                    "transcript" to obj.optString("transcript"),
                    "verdict" to obj.optString("verdict"),
                    "riskScore" to obj.optDouble("riskScore", 0.0),
                    "tierExecuted" to obj.optInt("tierExecuted", 0),
                    "scamType" to obj.optString("scamType"),
                    "summary" to obj.optString("summary"),
                    "evidence" to evidence,
                    "sttLatencyMs" to obj.optDouble("sttLatencyMs", 0.0),
                    "aiLatencyMs" to obj.optDouble("aiLatencyMs", 0.0),
                ),
            )
        }
        return result
    }

    @Synchronized
    fun loadProcessedKeys(context: Context): Set<String> {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        return prefs.getStringSet(KEY_PROCESSED, emptySet())?.toSet() ?: emptySet()
    }

    @Synchronized
    fun markProcessed(context: Context, key: String) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val updated = LinkedHashSet(prefs.getStringSet(KEY_PROCESSED, emptySet()) ?: emptySet())
        updated.add(key)
        prefs.edit().putStringSet(KEY_PROCESSED, updated).apply()
    }

    @Synchronized
    fun clear(context: Context) {
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_TRANSCRIPTS, "[]")
            .putStringSet(KEY_PROCESSED, emptySet())
            .apply()
    }
}
