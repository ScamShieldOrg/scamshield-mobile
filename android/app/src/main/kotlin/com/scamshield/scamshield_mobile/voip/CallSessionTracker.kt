package com.scamshield.scamshield_mobile.voip

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

data class CallHistoryEntry(
    val timestampMs: Long,
    val number: String,
    val state: String,
    val durationSec: Long,
    val transcriptPreview: String,
    val verdict: String,
) {
    fun toMap(): Map<String, Any?> = mapOf(
        "timestampMs" to timestampMs,
        "number" to number,
        "state" to state,
        "durationSec" to durationSec,
        "transcriptPreview" to transcriptPreview,
        "verdict" to verdict,
    )
}

class CallSessionStateMachine {
    private var currentState: String = "IDLE"
    private var activeNumber: String = "Unknown"
    private var offhookStartMs: Long? = null
    private var sawRinging: Boolean = false

    fun onStateChanged(state: String, incomingNumber: String?, nowMs: Long): CallHistoryEntry? {
        if (!incomingNumber.isNullOrBlank()) {
            activeNumber = incomingNumber.trim()
        }
        return when (state) {
            "RINGING" -> {
                currentState = "RINGING"
                sawRinging = true
                CallHistoryEntry(
                    timestampMs = nowMs,
                    number = activeNumber,
                    state = "RINGING",
                    durationSec = 0L,
                    transcriptPreview = "",
                    verdict = "INCOMING",
                )
            }

            "OFFHOOK" -> {
                currentState = "OFFHOOK"
                if (offhookStartMs == null) {
                    offhookStartMs = nowMs
                }
                CallHistoryEntry(
                    timestampMs = nowMs,
                    number = activeNumber,
                    state = if (sawRinging) "ANSWERED" else "OUTGOING_OR_ACTIVE",
                    durationSec = 0L,
                    transcriptPreview = "",
                    verdict = "ACTIVE",
                )
            }

            "IDLE" -> {
                val start = offhookStartMs
                val duration = if (start != null && nowMs >= start) (nowMs - start) / 1000L else 0L
                val finalState = when {
                    start != null -> "ENDED"
                    sawRinging -> "MISSED_OR_REJECTED"
                    else -> "IDLE"
                }
                val entry = if (currentState != "IDLE") {
                    CallHistoryEntry(
                        timestampMs = nowMs,
                        number = activeNumber,
                        state = finalState,
                        durationSec = duration,
                        transcriptPreview = "",
                        verdict = "LOGGED",
                    )
                } else {
                    null
                }
                currentState = "IDLE"
                activeNumber = "Unknown"
                offhookStartMs = null
                sawRinging = false
                entry
            }

            else -> null
        }
    }
}

object CallHistoryStore {
    private const val PREFS_NAME = "scamshield_voip_history_proto"
    private const val KEY_HISTORY = "call_history"
    private const val MAX_ENTRIES = 60

    val stateMachine = CallSessionStateMachine()

    @Synchronized
    fun append(context: Context, entry: CallHistoryEntry) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val existing = try {
            JSONArray(prefs.getString(KEY_HISTORY, "[]") ?: "[]")
        } catch (_: Exception) {
            JSONArray()
        }
        val updated = JSONArray()
        updated.put(
            JSONObject().apply {
                put("timestampMs", entry.timestampMs)
                put("number", entry.number)
                put("state", entry.state)
                put("durationSec", entry.durationSec)
                put("transcriptPreview", entry.transcriptPreview.take(160))
                put("verdict", entry.verdict)
            },
        )
        val limit = minOf(existing.length(), MAX_ENTRIES - 1)
        for (i in 0 until limit) {
            updated.put(existing.get(i))
        }
        prefs.edit().putString(KEY_HISTORY, updated.toString()).apply()
    }

    @Synchronized
    fun readAll(context: Context): List<Map<String, Any?>> {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val array = try {
            JSONArray(prefs.getString(KEY_HISTORY, "[]") ?: "[]")
        } catch (_: Exception) {
            return emptyList()
        }
        val result = ArrayList<Map<String, Any?>>(array.length())
        for (i in 0 until array.length()) {
            val obj = array.optJSONObject(i) ?: continue
            result.add(
                mapOf(
                    "timestampMs" to obj.optLong("timestampMs"),
                    "number" to obj.optString("number"),
                    "state" to obj.optString("state"),
                    "durationSec" to obj.optLong("durationSec"),
                    "transcriptPreview" to obj.optString("transcriptPreview"),
                    "verdict" to obj.optString("verdict"),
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
}
