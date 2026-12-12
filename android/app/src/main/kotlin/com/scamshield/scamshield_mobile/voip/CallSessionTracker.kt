package com.scamshield.scamshield_mobile.voip

import android.content.Context
import android.content.pm.ApplicationInfo
import org.json.JSONArray
import org.json.JSONObject
import java.net.URI
import java.util.Locale
import java.util.UUID
import java.util.concurrent.CopyOnWriteArrayList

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
    val direction: String,
    val callStartMs: Long,
    val callEndMs: Long,
    val durationSec: Long,
)

sealed class CallStateTransition {
    data class Append(val entry: CallHistoryEntry, val endedTrigger: EndedCallTrigger? = null) : CallStateTransition()
    data class UpdateLatestNumber(val state: String, val number: String) : CallStateTransition()
    data object Ignore : CallStateTransition()
}

data class AnalyzedCallRecord(
    val id: String,
    val clientRecordingId: String = UUID.randomUUID().toString(),
    val serverRecordingId: String = "",
    val callNumber: String,
    val direction: String,
    val answeredAtMs: Long,
    val endedAtMs: Long,
    val durationSec: Long,
    val filename: String,
    val audioUri: String,
    val status: String,
    val uploadProgress: Double = 0.0,
    val verdict: String = "",
    val riskScore: Double = 0.0,
    val tierExecuted: Int = 0,
    val scamType: String = "",
    val summary: String = "",
    val transcript: String = "",
    val evidence: List<String> = emptyList(),
    val sttLatencyMs: Double = 0.0,
    val aiLatencyMs: Double = 0.0,
    val errorMessage: String = "",
    val updatedAtMs: Long = System.currentTimeMillis(),
) {
    fun toMap(): Map<String, Any?> = mapOf(
        "id" to id,
        "clientRecordingId" to clientRecordingId,
        "serverRecordingId" to serverRecordingId,
        "callNumber" to callNumber,
        "direction" to direction,
        "answeredAtMs" to answeredAtMs,
        "endedAtMs" to endedAtMs,
        "durationSec" to durationSec,
        "filename" to filename,
        "audioUri" to audioUri,
        "status" to status,
        "uploadProgress" to uploadProgress,
        "verdict" to verdict,
        "riskScore" to riskScore,
        "tierExecuted" to tierExecuted,
        "scamType" to scamType,
        "summary" to summary,
        "transcript" to transcript,
        "evidence" to evidence,
        "sttLatencyMs" to sttLatencyMs,
        "aiLatencyMs" to aiLatencyMs,
        "errorMessage" to errorMessage,
        "updatedAtMs" to updatedAtMs,
    )

    fun toJson(): JSONObject = JSONObject().apply {
        put("id", id)
        put("clientRecordingId", clientRecordingId)
        put("serverRecordingId", serverRecordingId)
        put("callNumber", callNumber)
        put("direction", direction)
        put("answeredAtMs", answeredAtMs)
        put("endedAtMs", endedAtMs)
        put("durationSec", durationSec)
        put("filename", filename)
        put("audioUri", audioUri)
        put("status", status)
        put("uploadProgress", uploadProgress)
        put("verdict", verdict)
        put("riskScore", riskScore)
        put("tierExecuted", tierExecuted)
        put("scamType", scamType)
        put("summary", summary)
        put("transcript", transcript)
        put("evidence", JSONArray(evidence))
        put("sttLatencyMs", sttLatencyMs)
        put("aiLatencyMs", aiLatencyMs)
        put("errorMessage", errorMessage)
        put("updatedAtMs", updatedAtMs)
    }

    companion object {
        const val STATUS_ANALYZING = "ANALYZING"
        const val STATUS_COMPLETED = "COMPLETED"
        const val STATUS_FAILED = "FAILED"

        const val DIRECTION_INCOMING = "INCOMING"
        const val DIRECTION_OUTGOING = "OUTGOING"

        fun fromJson(obj: JSONObject): AnalyzedCallRecord {
            val evArray = obj.optJSONArray("evidence")
            val evidence = ArrayList<String>()
            if (evArray != null) {
                for (j in 0 until evArray.length()) {
                    val item = evArray.optString(j, "").trim()
                    if (item.isNotEmpty()) evidence.add(item)
                }
            }
            val rawId = obj.optString("id")
            val rawClientId = obj.optString("clientRecordingId", "").trim()
            return AnalyzedCallRecord(
                id = rawId,
                clientRecordingId = rawClientId.ifEmpty {
                    UUID.nameUUIDFromBytes(rawId.toByteArray()).toString()
                },
                serverRecordingId = obj.optString("serverRecordingId", ""),
                callNumber = obj.optString("callNumber", "Unknown"),
                direction = obj.optString("direction", DIRECTION_INCOMING),
                answeredAtMs = obj.optLong("answeredAtMs", 0L),
                endedAtMs = obj.optLong("endedAtMs", 0L),
                durationSec = obj.optLong("durationSec", 0L),
                filename = obj.optString("filename", ""),
                audioUri = obj.optString("audioUri", ""),
                status = obj.optString("status", STATUS_COMPLETED),
                uploadProgress = obj.optDouble("uploadProgress", 1.0),
                verdict = obj.optString("verdict", ""),
                riskScore = obj.optDouble("riskScore", 0.0),
                tierExecuted = obj.optInt("tierExecuted", 0),
                scamType = obj.optString("scamType", ""),
                summary = obj.optString("summary", ""),
                transcript = obj.optString("transcript", ""),
                evidence = evidence,
                sttLatencyMs = obj.optDouble("sttLatencyMs", 0.0),
                aiLatencyMs = obj.optDouble("aiLatencyMs", 0.0),
                errorMessage = obj.optString("errorMessage", ""),
                updatedAtMs = obj.optLong("updatedAtMs", 0L),
            )
        }
    }
}

class CallSessionStateMachine {
    private var currentState: String = "IDLE"
    private var activeNumber: String = "Unknown"
    private var ringingStartMs: Long? = null
    private var offhookStartMs: Long? = null
    private var sawRinging: Boolean = false

    @Synchronized
    fun onStateChanged(state: String, incomingNumber: String?, nowMs: Long): CallStateTransition {
        if (state !in setOf("RINGING", "OFFHOOK", "IDLE")) {
            return CallStateTransition.Ignore
        }
        if (state == "IDLE" && currentState == "IDLE") {
            return CallStateTransition.Ignore
        }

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
                    val direction = if (sawRinging) {
                        AnalyzedCallRecord.DIRECTION_INCOMING
                    } else {
                        AnalyzedCallRecord.DIRECTION_OUTGOING
                    }
                    val trigger = if (start != null && durationSec >= 1L) {
                        EndedCallTrigger(
                            callNumber = numberForRecord,
                            direction = direction,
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
    val syncedDefaultApiBaseUrl: String,
    val recordingTreeUri: String,
    val lastScanStatus: String,
    val accessToken: String,
)

object PostCallConfigStore {
    private const val PREFS_NAME = "scamshield_postcall_config_v3"
    private const val KEY_AUTO_SYNC = "auto_sync_enabled"
    private const val KEY_API_BASE_URL = "api_base_url"
    private const val KEY_DEFAULT_API_BASE_URL = "default_api_base_url"
    private const val KEY_TREE_URI = "recording_tree_uri"
    private const val KEY_LAST_STATUS = "last_scan_status"
    private const val KEY_ACCESS_TOKEN = "access_token"

    private fun defaultApiBaseUrl(): String {
        val fp = android.os.Build.FINGERPRINT.lowercase()
        val model = android.os.Build.MODEL.lowercase()
        val hw = android.os.Build.HARDWARE.lowercase()
        val isEmulator = fp.contains("generic") || fp.contains("emulator") ||
            model.contains("sdk_gphone") || model.contains("emulator") ||
            hw.contains("ranchu") || hw.contains("goldfish")
        return if (isEmulator) "http://10.0.2.2:8080" else "http://127.0.0.1:8080"
    }

    fun normalizeBaseUrl(raw: String): String {
        val cleaned = raw.trim().trimEnd('/')
        if (cleaned.isEmpty()) return defaultApiBaseUrl()
        if (cleaned.startsWith("http://", ignoreCase = true) ||
            cleaned.startsWith("https://", ignoreCase = true)
        ) {
            return cleaned
        }
        val isLocal = cleaned.startsWith("10.") ||
            cleaned.startsWith("127.") ||
            cleaned.startsWith("192.168.") ||
            cleaned.startsWith("172.") ||
            cleaned.startsWith("localhost", ignoreCase = true)
        return if (isLocal) "http://$cleaned" else "https://$cleaned"
    }

    fun stripApiSuffix(raw: String): String {
        val normalized = normalizeBaseUrl(raw).trimEnd('/')
        return if (normalized.endsWith("/api", ignoreCase = true)) {
            normalized.substring(0, normalized.length - 4)
        } else {
            normalized
        }
    }

    fun resolveAudioEndpoint(baseUrl: String, suffix: String): String {
        val root = stripApiSuffix(baseUrl)
        val cleanSuffix = if (suffix.startsWith("/")) suffix else "/$suffix"
        return "$root$cleanSuffix"
    }

    fun isDebuggable(context: Context): Boolean {
        return try {
            (context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
        } catch (_: Exception) {
            false
        }
    }

    fun originKey(rawUrl: String): String? {
        val parsed = try {
            URI(rawUrl.trim())
        } catch (_: Exception) {
            return null
        }
        val scheme = parsed.scheme?.lowercase(Locale.ROOT) ?: return null
        val host = parsed.host?.lowercase(Locale.ROOT) ?: return null
        if (host.isEmpty()) return null
        val effectivePort = when {
            parsed.port > 0 -> parsed.port
            scheme == "https" -> 443
            scheme == "http" -> 80
            else -> return null
        }
        return "$scheme://$host:$effectivePort"
    }

    fun validateAuthenticatedUploadUrl(
        endpointUrl: String,
        trustedSyncedBaseUrl: String?,
        allowDebugHttpAndOverrides: Boolean,
    ): String {
        val trimmed = endpointUrl.trim()
        val parsed = try {
            URI(trimmed)
        } catch (_: Exception) {
            throw IllegalStateException("URL máy chủ phân tích cuộc gọi không hợp lệ.")
        }
        val scheme = parsed.scheme?.lowercase(Locale.ROOT).orEmpty()
        val host = parsed.host?.lowercase(Locale.ROOT).orEmpty()
        if (host.isEmpty() || (scheme != "https" && scheme != "http")) {
            throw IllegalStateException("URL máy chủ phân tích cuộc gọi không hợp lệ.")
        }
        if (allowDebugHttpAndOverrides) {
            return trimmed
        }
        if (scheme != "https") {
            throw IllegalStateException("Chỉ cho phép tải bản ghi âm có xác thực qua HTTPS.")
        }
        val trusted = trustedSyncedBaseUrl?.trim().orEmpty()
        if (trusted.isEmpty()) {
            throw IllegalStateException("Chưa đồng bộ máy chủ HTTPS tin cậy của ứng dụng.")
        }
        val expectedOrigin = originKey(stripApiSuffix(trusted))
        val actualOrigin = originKey(trimmed)
        if (expectedOrigin == null || actualOrigin == null || !actualOrigin.equals(expectedOrigin, ignoreCase = true)) {
            throw IllegalStateException("Địa chỉ tải bản ghi âm không khớp nguồn HTTPS tin cậy của ứng dụng.")
        }
        return trimmed
    }

    fun resolveEffectiveBaseUrl(
        overrideUrl: String?,
        syncedDefaultUrl: String?,
        fallbackUrl: String,
        allowOverride: Boolean = true,
    ): String {
        val explicit = overrideUrl?.trim().orEmpty()
        if (allowOverride && explicit.isNotEmpty()) return stripApiSuffix(explicit)
        val synced = syncedDefaultUrl?.trim().orEmpty()
        if (synced.isNotEmpty()) return stripApiSuffix(synced)
        return stripApiSuffix(fallbackUrl)
    }

    fun load(context: Context): PostCallConfig {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val fallback = defaultApiBaseUrl()
        val syncedDefault = prefs.getString(KEY_DEFAULT_API_BASE_URL, null)?.trim().orEmpty()
        val debuggable = isDebuggable(context)
        val effectiveUrl = resolveEffectiveBaseUrl(
            overrideUrl = prefs.getString(KEY_API_BASE_URL, null),
            syncedDefaultUrl = syncedDefault,
            fallbackUrl = fallback,
            allowOverride = debuggable,
        )
        return PostCallConfig(
            autoSyncEnabled = prefs.getBoolean(KEY_AUTO_SYNC, true),
            apiBaseUrl = effectiveUrl,
            syncedDefaultApiBaseUrl = syncedDefault,
            recordingTreeUri = prefs.getString(KEY_TREE_URI, "")?.trim().orEmpty(),
            lastScanStatus = prefs.getString(KEY_LAST_STATUS, "Chưa quét bản ghi âm nào.")?.trim().orEmpty(),
            accessToken = prefs.getString(KEY_ACCESS_TOKEN, "")?.trim().orEmpty(),
        )
    }

    fun save(context: Context, autoSyncEnabled: Boolean, apiBaseUrl: String) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val cleaned = apiBaseUrl.trim()
        val syncedDefault = prefs.getString(KEY_DEFAULT_API_BASE_URL, "")?.trim().orEmpty()
        val editor = prefs.edit().putBoolean(KEY_AUTO_SYNC, autoSyncEnabled)
        if (!isDebuggable(context)) {
            editor.remove(KEY_API_BASE_URL)
        } else if (cleaned.isEmpty()) {
            editor.remove(KEY_API_BASE_URL)
        } else {
            val normalized = stripApiSuffix(cleaned)
            if (syncedDefault.isNotEmpty() && normalized.equals(stripApiSuffix(syncedDefault), ignoreCase = true)) {
                editor.remove(KEY_API_BASE_URL)
            } else {
                editor.putString(KEY_API_BASE_URL, normalized)
            }
        }
        editor.apply()
    }

    fun saveDefaultApiBaseUrl(context: Context, apiBaseUrl: String?) {
        val cleaned = apiBaseUrl?.trim().orEmpty()
        if (cleaned.isEmpty()) return
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_DEFAULT_API_BASE_URL, stripApiSuffix(cleaned))
            .apply()
    }

    fun saveAuthToken(context: Context, token: String?) {
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_ACCESS_TOKEN, token?.trim().orEmpty())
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
    val stateMachine = CallSessionStateMachine()
}

object AnalyzedCallStore {
    private const val PREFS_NAME = "scamshield_analyzed_calls_v3"
    private const val LEGACY_PREFS_NAME = "scamshield_call_transcripts_v2"
    private const val KEY_RECORDS = "records"
    private const val KEY_PROCESSED = "processed_keys"
    private const val KEY_MIGRATED = "migrated_from_v2"
    private const val MAX_ENTRIES = 60

    private val listeners = CopyOnWriteArrayList<() -> Unit>()
    private val activeAttempts = HashMap<String, String>()
    private var startupRecovered = false

    fun addListener(listener: () -> Unit) {
        listeners.addIfAbsent(listener)
    }

    fun removeListener(listener: () -> Unit) {
        listeners.remove(listener)
    }

    internal fun notifyListeners() {
        for (listener in listeners) {
            listener.invoke()
        }
    }

    fun upsertRecordList(existing: List<AnalyzedCallRecord>, incoming: AnalyzedCallRecord, maxEntries: Int = MAX_ENTRIES): List<AnalyzedCallRecord> {
        val mutable = existing.filterNot { it.id == incoming.id }.toMutableList()
        mutable.add(incoming)
        mutable.sortByDescending { if (it.answeredAtMs > 0L) it.answeredAtMs else it.updatedAtMs }
        return if (mutable.size > maxEntries) mutable.take(maxEntries) else mutable
    }

    fun admitRecordToList(
        existing: List<AnalyzedCallRecord>,
        incoming: AnalyzedCallRecord,
        maxEntries: Int = MAX_ENTRIES,
    ): Pair<List<AnalyzedCallRecord>, Boolean> {
        val updated = upsertRecordList(existing, incoming, maxEntries)
        val retained = updated.any { it.id == incoming.id }
        return if (retained) updated to true else existing to false
    }

    fun updateRecordInListIfPresent(
        existing: List<AnalyzedCallRecord>,
        incoming: AnalyzedCallRecord,
        maxEntries: Int = MAX_ENTRIES,
    ): Pair<List<AnalyzedCallRecord>, Boolean> {
        if (existing.none { it.id == incoming.id }) {
            return existing to false
        }
        val updated = upsertRecordList(existing, incoming, maxEntries)
        return updated to true
    }

    fun recoverInterruptedRecords(
        existing: List<AnalyzedCallRecord>,
        activeRecordIds: Set<String>,
        nowMs: Long = System.currentTimeMillis(),
    ): Pair<List<AnalyzedCallRecord>, Boolean> {
        var changed = false
        val recovered = existing.map { rec ->
            if (rec.status == AnalyzedCallRecord.STATUS_ANALYZING && rec.id !in activeRecordIds) {
                changed = true
                rec.copy(
                    status = AnalyzedCallRecord.STATUS_FAILED,
                    uploadProgress = 0.0,
                    errorMessage = rec.errorMessage.ifBlank {
                        "Quá trình phân tích bị gián đoạn khi ứng dụng dừng. Chạm Thử lại để tiếp tục."
                    },
                    updatedAtMs = nowMs,
                )
            } else {
                rec
            }
        }
        return recovered to changed
    }

    fun deleteRecordFromList(existing: List<AnalyzedCallRecord>, id: String): List<AnalyzedCallRecord> {
        return existing.filterNot { it.id == id }
    }

    @Synchronized
    fun admitForAnalysis(
        context: Context,
        record: AnalyzedCallRecord,
        processedKey: String,
        attemptId: String,
    ): Boolean {
        ensureInitialized(context)
        val current = loadRecordsInternal(context)
        val (updated, retained) = admitRecordToList(current, record)
        if (!retained) {
            return false
        }
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val processed = LinkedHashSet(prefs.getStringSet(KEY_PROCESSED, emptySet()) ?: emptySet())
        processed.add(processedKey)
        val arr = JSONArray()
        for (rec in updated.take(MAX_ENTRIES)) {
            arr.put(rec.toJson())
        }
        prefs.edit()
            .putString(KEY_RECORDS, arr.toString())
            .putStringSet(KEY_PROCESSED, processed)
            .apply()
        activeAttempts[record.id] = attemptId
        notifyListeners()
        return true
    }

    @Synchronized
    fun startAttemptForExisting(
        context: Context,
        record: AnalyzedCallRecord,
        attemptId: String,
    ): Boolean {
        ensureInitialized(context)
        val current = loadRecordsInternal(context)
        val (updated, present) = updateRecordInListIfPresent(current, record)
        if (!present) {
            return false
        }
        saveRecordsInternal(context, updated)
        activeAttempts[record.id] = attemptId
        notifyListeners()
        return true
    }

    @Synchronized
    fun updateIfOwned(
        context: Context,
        record: AnalyzedCallRecord,
        attemptId: String,
    ): Boolean {
        ensureInitialized(context)
        if (activeAttempts[record.id] != attemptId) {
            return false
        }
        val current = loadRecordsInternal(context)
        val (updated, present) = updateRecordInListIfPresent(current, record)
        if (!present) {
            activeAttempts.remove(record.id)
            return false
        }
        saveRecordsInternal(context, updated)
        notifyListeners()
        return true
    }

    @Synchronized
    fun completeIfOwned(
        context: Context,
        record: AnalyzedCallRecord,
        attemptId: String,
    ): Boolean {
        ensureInitialized(context)
        if (activeAttempts[record.id] != attemptId) {
            return false
        }
        activeAttempts.remove(record.id)
        val current = loadRecordsInternal(context)
        val (updated, present) = updateRecordInListIfPresent(current, record)
        if (!present) {
            return false
        }
        saveRecordsInternal(context, updated)
        notifyListeners()
        return true
    }

    @Synchronized
    fun clearAttemptIfMatches(recordId: String, attemptId: String) {
        if (activeAttempts[recordId] == attemptId) {
            activeAttempts.remove(recordId)
        }
    }

    @Synchronized
    fun isAttemptOwned(recordId: String, attemptId: String): Boolean {
        return activeAttempts[recordId] == attemptId
    }

    @Synchronized
    fun upsert(context: Context, record: AnalyzedCallRecord) {
        ensureInitialized(context)
        val current = loadRecordsInternal(context)
        val updated = upsertRecordList(current, record)
        saveRecordsInternal(context, updated)
        notifyListeners()
    }

    @Synchronized
    fun findById(context: Context, id: String): AnalyzedCallRecord? {
        ensureInitialized(context)
        return loadRecordsInternal(context).firstOrNull { it.id == id }
    }

    @Synchronized
    fun readAll(context: Context): List<Map<String, Any?>> {
        ensureInitialized(context)
        return loadRecordsInternal(context).map { it.toMap() }
    }

    @Synchronized
    fun deleteById(context: Context, id: String): Boolean {
        ensureInitialized(context)
        activeAttempts.remove(id)
        val current = loadRecordsInternal(context)
        val updated = deleteRecordFromList(current, id)
        if (updated.size == current.size) return false
        saveRecordsInternal(context, updated)
        notifyListeners()
        return true
    }

    @Synchronized
    fun loadProcessedKeys(context: Context): Set<String> {
        ensureInitialized(context)
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        return prefs.getStringSet(KEY_PROCESSED, emptySet())?.toSet() ?: emptySet()
    }

    @Synchronized
    fun markProcessed(context: Context, key: String) {
        ensureInitialized(context)
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val updated = LinkedHashSet(prefs.getStringSet(KEY_PROCESSED, emptySet()) ?: emptySet())
        updated.add(key)
        prefs.edit().putStringSet(KEY_PROCESSED, updated).apply()
    }

    @Synchronized
    fun clear(context: Context) {
        activeAttempts.clear()
        startupRecovered = true
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_RECORDS, "[]")
            .putStringSet(KEY_PROCESSED, emptySet())
            .putBoolean(KEY_MIGRATED, true)
            .apply()
        notifyListeners()
    }

    private fun ensureInitialized(context: Context) {
        ensureMigrated(context)
        if (!startupRecovered) {
            startupRecovered = true
            val current = loadRecordsInternal(context)
            val (recovered, changed) = recoverInterruptedRecords(current, activeAttempts.keys)
            if (changed) {
                saveRecordsInternal(context, recovered)
            }
        }
    }

    private fun ensureMigrated(context: Context) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        if (prefs.getBoolean(KEY_MIGRATED, false)) return

        val legacyPrefs = context.getSharedPreferences(LEGACY_PREFS_NAME, Context.MODE_PRIVATE)
        val legacyRaw = legacyPrefs.getString("transcripts", "[]") ?: "[]"
        val legacyProcessed = legacyPrefs.getStringSet("processed_keys", emptySet())?.toSet() ?: emptySet()
        val migrated = ArrayList<AnalyzedCallRecord>()
        try {
            val arr = JSONArray(legacyRaw)
            for (i in 0 until arr.length()) {
                val obj = arr.optJSONObject(i) ?: continue
                val ts = obj.optLong("timestampMs", System.currentTimeMillis())
                val dur = obj.optLong("durationSec", 0L)
                val fname = obj.optString("filename", "recording_$i.m4a")
                val evArray = obj.optJSONArray("evidence")
                val evidence = ArrayList<String>()
                if (evArray != null) {
                    for (j in 0 until evArray.length()) {
                        val item = evArray.optString(j, "").trim()
                        if (item.isNotEmpty()) evidence.add(item)
                    }
                }
                val answeredAt = if (dur > 0L && ts > dur * 1000L) ts - dur * 1000L else ts
                migrated.add(
                    AnalyzedCallRecord(
                        id = "legacy|$fname|$ts",
                        clientRecordingId = UUID.randomUUID().toString(),
                        callNumber = obj.optString("callNumber", "Unknown"),
                        direction = AnalyzedCallRecord.DIRECTION_INCOMING,
                        answeredAtMs = answeredAt,
                        endedAtMs = ts,
                        durationSec = dur,
                        filename = fname,
                        audioUri = obj.optString("audioUri", ""),
                        status = AnalyzedCallRecord.STATUS_COMPLETED,
                        uploadProgress = 1.0,
                        verdict = obj.optString("verdict", "UNKNOWN"),
                        riskScore = obj.optDouble("riskScore", 0.0),
                        tierExecuted = obj.optInt("tierExecuted", 1),
                        scamType = obj.optString("scamType", ""),
                        summary = obj.optString("summary", ""),
                        transcript = obj.optString("transcript", ""),
                        evidence = evidence,
                        sttLatencyMs = obj.optDouble("sttLatencyMs", 0.0),
                        aiLatencyMs = obj.optDouble("aiLatencyMs", 0.0),
                        updatedAtMs = ts,
                    ),
                )
            }
        } catch (_: Exception) {
        }

        val arrOut = JSONArray()
        for (rec in migrated.take(MAX_ENTRIES)) {
            arrOut.put(rec.toJson())
        }
        prefs.edit()
            .putString(KEY_RECORDS, arrOut.toString())
            .putStringSet(KEY_PROCESSED, legacyProcessed)
            .putBoolean(KEY_MIGRATED, true)
            .apply()
    }

    private fun loadRecordsInternal(context: Context): List<AnalyzedCallRecord> {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val array = try {
            JSONArray(prefs.getString(KEY_RECORDS, "[]") ?: "[]")
        } catch (_: Exception) {
            return emptyList()
        }
        val out = ArrayList<AnalyzedCallRecord>(array.length())
        for (i in 0 until array.length()) {
            val obj = array.optJSONObject(i) ?: continue
            out.add(AnalyzedCallRecord.fromJson(obj))
        }
        return out
    }

    private fun saveRecordsInternal(context: Context, records: List<AnalyzedCallRecord>) {
        val arr = JSONArray()
        for (rec in records.take(MAX_ENTRIES)) {
            arr.put(rec.toJson())
        }
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_RECORDS, arr.toString())
            .apply()
    }
}
