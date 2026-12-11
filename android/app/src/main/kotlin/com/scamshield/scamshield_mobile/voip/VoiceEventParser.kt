package com.scamshield.scamshield_mobile.voip

import org.json.JSONObject

data class VoiceAlertEvent(
    val type: String,
    val callId: String,
    val verdict: String,
    val scamProb: Double,
    val reason: String,
    val evidence: List<String>,
    val tier1LatencyMs: Double,
    val serverTsMs: Long,
) {
    fun isScamRisk(): Boolean = verdict.equals("SCAM_RISK", ignoreCase = true)

    fun toMap(): Map<String, Any?> = mapOf(
        "type" to type,
        "callId" to callId,
        "verdict" to verdict,
        "scamProb" to scamProb,
        "reason" to reason,
        "evidence" to evidence,
        "tier1LatencyMs" to tier1LatencyMs,
        "serverTsMs" to serverTsMs,
    )
}

object VoiceEventParser {
    fun parse(rawJson: String): VoiceAlertEvent? {
        val trimmed = rawJson.trim()
        if (trimmed.isEmpty()) return null
        return try {
            val obj = JSONObject(trimmed)
            val type = obj.optString("type", "")
            if (type.isEmpty()) return null
            val evidenceArray = obj.optJSONArray("evidence")
            val evidence = ArrayList<String>()
            if (evidenceArray != null) {
                for (i in 0 until evidenceArray.length()) {
                    val item = evidenceArray.optString(i, "").trim()
                    if (item.isNotEmpty()) evidence.add(item)
                }
            }
            VoiceAlertEvent(
                type = type,
                callId = obj.optString("call_id", ""),
                verdict = obj.optString("verdict", "LOW_RISK"),
                scamProb = obj.optDouble("scam_prob", 0.0),
                reason = obj.optString("reason", ""),
                evidence = evidence,
                tier1LatencyMs = obj.optDouble("tier1_latency_ms", 0.0),
                serverTsMs = obj.optLong("server_ts_ms", 0L),
            )
        } catch (_: Exception) {
            null
        }
    }
}
