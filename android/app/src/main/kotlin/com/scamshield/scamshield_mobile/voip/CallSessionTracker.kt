package com.scamshield.scamshield_mobile.voip

import android.content.Context
import android.content.pm.ApplicationInfo
import com.scamshield.scamshield_mobile.call.CallScreeningRepository
import com.scamshield.scamshield_mobile.call.db.CallScreeningSettingsEntity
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
    val aiDetailsJson: String = "",
    val sttLatencyMs: Double = 0.0,
    val aiLatencyMs: Double = 0.0,
    val errorMessage: String = "",
    val errorType: String = "",
    val retryAttempt: Int = 0,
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
        "aiDetailsJson" to aiDetailsJson,
        "sttLatencyMs" to sttLatencyMs,
        "aiLatencyMs" to aiLatencyMs,
        "errorMessage" to errorMessage,
        "errorType" to errorType,
        "retryAttempt" to retryAttempt,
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
        put("aiDetailsJson", aiDetailsJson)
        put("sttLatencyMs", sttLatencyMs)
        put("aiLatencyMs", aiLatencyMs)
        put("errorMessage", errorMessage)
        put("errorType", errorType)
        put("retryAttempt", retryAttempt)
        put("updatedAtMs", updatedAtMs)
    }

    companion object {
        const val STATUS_ANALYZING = "ANALYZING"
        const val STATUS_COMPLETED = "COMPLETED"
        const val STATUS_FAILED = "FAILED"

        const val DIRECTION_INCOMING = "INCOMING"
        const val DIRECTION_OUTGOING = "OUTGOING"

        const val ERROR_TYPE_NETWORK = "NETWORK"
        const val ERROR_TYPE_ANALYSIS = "ANALYSIS"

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
                aiDetailsJson = obj.optString("aiDetailsJson", ""),
                sttLatencyMs = obj.optDouble("sttLatencyMs", 0.0),
                aiLatencyMs = obj.optDouble("aiLatencyMs", 0.0),
                errorMessage = obj.optString("errorMessage", ""),
                errorType = if (obj.isNull("errorType")) "" else obj.optString("errorType", ""),
                retryAttempt = obj.optInt("retryAttempt", 0),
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
    const val ACCOUNT_SWITCH_ABORT_MESSAGE =
        "Quá trình phân tích đã dừng do đổi tài khoản hoặc đăng xuất. Chạm Thử lại để tiếp tục."
    private const val MAX_ENTRIES = CallScreeningRepository.MAX_ANALYZED_CALLS

    private data class AttemptKey(
        val accountKey: String,
        val recordId: String,
    )

    private val listeners = CopyOnWriteArrayList<() -> Unit>()
    private val stateLock = Any()
    private val activeAttempts = HashMap<AttemptKey, String>()
    private val recoveredAccounts = HashSet<String>()

    @Volatile
    private var repositoryOverride: CallScreeningRepository? = null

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

    internal fun setRepositoryForTesting(repository: CallScreeningRepository?) {
        synchronized(stateLock) {
            repositoryOverride = repository
            activeAttempts.clear()
            recoveredAccounts.clear()
        }
    }

    internal fun resolveRepository(context: Context): CallScreeningRepository {
        return repositoryOverride ?: CallScreeningRepository.getInstance(context)
    }

    internal fun sortTimestampMs(record: AnalyzedCallRecord): Long =
        if (record.answeredAtMs > 0L) record.answeredAtMs else record.updatedAtMs

    internal fun retentionTimestampMs(record: AnalyzedCallRecord): Long =
        when {
            record.updatedAtMs > 0L -> record.updatedAtMs
            record.endedAtMs > 0L -> record.endedAtMs
            else -> record.answeredAtMs
        }

    fun upsertRecordList(
        existing: List<AnalyzedCallRecord>,
        incoming: AnalyzedCallRecord,
        maxEntries: Int = MAX_ENTRIES,
    ): List<AnalyzedCallRecord> {
        val mutable = existing.filterNot { it.id == incoming.id }.toMutableList()
        mutable.add(incoming)
        mutable.sortByDescending { sortTimestampMs(it) }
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
                    errorType = rec.errorType.ifBlank { AnalyzedCallRecord.ERROR_TYPE_ANALYSIS },
                    retryAttempt = 0,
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

    fun pruneExpiredRecords(
        existing: List<AnalyzedCallRecord>,
        ttlDays: Int,
        activeRecordIds: Set<String> = emptySet(),
        nowMs: Long = System.currentTimeMillis(),
    ): List<AnalyzedCallRecord> {
        val clamped = CallScreeningSettingsEntity.clampHistoryTtlDays(ttlDays)
        val cutoffMs = nowMs - clamped.toLong() * CallScreeningRepository.MILLIS_PER_DAY
        return existing.filter { rec ->
            rec.status == AnalyzedCallRecord.STATUS_ANALYZING ||
                rec.id in activeRecordIds ||
                retentionTimestampMs(rec) >= cutoffMs
        }
    }

    internal fun <T> withStateLock(block: () -> T): T = synchronized(stateLock) {
        block()
    }

    internal fun activeRecordIdsForAccount(accountKey: String): Set<String> {
        val key = CallScreeningRepository.normalizeAccountKey(accountKey) ?: return emptySet()
        return synchronized(stateLock) {
            activeRecordIdsForAccountLocked(key)
        }
    }

    internal fun revokeActiveAttemptsForAccount(accountKey: String?) {
        synchronized(stateLock) {
            revokeActiveAttemptsForAccountLocked(accountKey)
        }
    }

    internal fun revokeActiveAttemptsForAccountLocked(accountKey: String?) {
        val key = CallScreeningRepository.normalizeAccountKey(accountKey) ?: return
        activeAttempts.keys.removeAll { it.accountKey == key }
    }

    fun onActiveAccountChanged(
        context: Context,
        previousAccountKey: String?,
        newAccountKey: String?,
        repository: CallScreeningRepository? = null,
        nowMs: Long = System.currentTimeMillis(),
    ) {
        val prev = CallScreeningRepository.normalizeAccountKey(previousAccountKey)
        val next = CallScreeningRepository.normalizeAccountKey(newAccountKey)
        if (prev == null || prev == next) return
        val repo = synchronized(stateLock) {
            activeAttempts.keys.removeAll { it.accountKey == prev }
            repository ?: resolveRepository(context)
        }
        repo.recoverInterruptedAnalyzedCalls(
            accountKey = prev,
            activeRecordIds = emptySet(),
            errorMessage = ACCOUNT_SWITCH_ABORT_MESSAGE,
            nowMs = nowMs,
        )
    }

    fun admitForAnalysis(
        context: Context,
        accountKey: String,
        record: AnalyzedCallRecord,
        processedKey: String,
        attemptId: String,
    ): Boolean {
        val key = CallScreeningRepository.normalizeAccountKey(accountKey) ?: return false
        val admitted = synchronized(stateLock) {
            val repo = resolveRepository(context)
            if (repo.getActiveAccountKey() != key) return false
            ensureAccountRecoveredLocked(repo, key)
            val stored = repo.admitAnalyzedCall(
                accountKey = key,
                record = record,
                processedKey = processedKey,
                activeRecordIds = activeRecordIdsForAccountLocked(key),
            )
            if (!stored) return false
            activeAttempts[AttemptKey(key, record.id)] = attemptId
            true
        }
        if (admitted) {
            notifyListeners()
        }
        return admitted
    }

    fun startAttemptForExisting(
        context: Context,
        accountKey: String,
        record: AnalyzedCallRecord,
        attemptId: String,
    ): Boolean {
        val key = CallScreeningRepository.normalizeAccountKey(accountKey) ?: return false
        val started = synchronized(stateLock) {
            val repo = resolveRepository(context)
            if (repo.getActiveAccountKey() != key) return false
            ensureAccountRecoveredLocked(repo, key)
            val updated = repo.updateAnalyzedCallIfPresent(key, record)
            if (!updated) return false
            activeAttempts[AttemptKey(key, record.id)] = attemptId
            true
        }
        if (started) {
            notifyListeners()
        }
        return started
    }

    fun updateIfOwned(
        context: Context,
        accountKey: String,
        record: AnalyzedCallRecord,
        attemptId: String,
    ): Boolean {
        val key = CallScreeningRepository.normalizeAccountKey(accountKey) ?: return false
        val updated = synchronized(stateLock) {
            val attemptKey = AttemptKey(key, record.id)
            if (activeAttempts[attemptKey] != attemptId) return false
            val repo = resolveRepository(context)
            val ok = repo.updateAnalyzedCallIfPresent(key, record)
            if (!ok) {
                activeAttempts.remove(attemptKey)
                return false
            }
            true
        }
        if (updated) {
            notifyListeners()
        }
        return updated
    }

    fun completeIfOwned(
        context: Context,
        accountKey: String,
        record: AnalyzedCallRecord,
        attemptId: String,
    ): Boolean {
        val key = CallScreeningRepository.normalizeAccountKey(accountKey) ?: return false
        val updated = synchronized(stateLock) {
            val attemptKey = AttemptKey(key, record.id)
            if (activeAttempts[attemptKey] != attemptId) return false
            activeAttempts.remove(attemptKey)
            val repo = resolveRepository(context)
            repo.updateAnalyzedCallIfPresent(key, record)
        }
        if (updated) {
            notifyListeners()
        }
        return updated
    }

    fun clearAttemptIfMatches(accountKey: String, recordId: String, attemptId: String) {
        val key = CallScreeningRepository.normalizeAccountKey(accountKey) ?: return
        synchronized(stateLock) {
            val attemptKey = AttemptKey(key, recordId)
            if (activeAttempts[attemptKey] == attemptId) {
                activeAttempts.remove(attemptKey)
            }
        }
    }

    fun isAttemptOwned(accountKey: String, recordId: String, attemptId: String): Boolean {
        val key = CallScreeningRepository.normalizeAccountKey(accountKey) ?: return false
        return synchronized(stateLock) {
            activeAttempts[AttemptKey(key, recordId)] == attemptId
        }
    }

    fun upsert(context: Context, accountKey: String, record: AnalyzedCallRecord) {
        val key = CallScreeningRepository.normalizeAccountKey(accountKey) ?: return
        synchronized(stateLock) {
            val repo = resolveRepository(context)
            ensureAccountRecoveredLocked(repo, key)
            repo.upsertAnalyzedCall(key, record)
        }
        notifyListeners()
    }

    fun findById(context: Context, accountKey: String, id: String): AnalyzedCallRecord? {
        val key = CallScreeningRepository.normalizeAccountKey(accountKey) ?: return null
        return synchronized(stateLock) {
            val repo = resolveRepository(context)
            ensureAccountRecoveredLocked(repo, key)
            repo.findAnalyzedCallById(key, id, activeRecordIdsForAccountLocked(key))
        }
    }

    fun readAllRecords(context: Context, accountKey: String?): List<AnalyzedCallRecord> {
        val key = CallScreeningRepository.normalizeAccountKey(accountKey) ?: return emptyList()
        return synchronized(stateLock) {
            val repo = resolveRepository(context)
            ensureAccountRecoveredLocked(repo, key)
            repo.readAnalyzedCalls(key, activeRecordIdsForAccountLocked(key))
        }
    }

    fun readAll(context: Context, accountKey: String?): List<Map<String, Any?>> {
        return readAllRecords(context, accountKey).map { it.toMap() }
    }

    fun readAll(context: Context): List<Map<String, Any?>> {
        val repo = resolveRepository(context)
        return readAll(context, repo.getActiveAccountKey())
    }

    fun deleteById(context: Context, id: String): Boolean {
        val deleted = synchronized(stateLock) {
            val repo = resolveRepository(context)
            val key = repo.getActiveAccountKey() ?: return false
            ensureAccountRecoveredLocked(repo, key)
            activeAttempts.remove(AttemptKey(key, id))
            repo.deleteAnalyzedCallById(key, id)
        }
        if (deleted) {
            notifyListeners()
        }
        return deleted
    }

    fun loadProcessedKeys(context: Context, accountKey: String): Set<String> {
        val key = CallScreeningRepository.normalizeAccountKey(accountKey) ?: return emptySet()
        return synchronized(stateLock) {
            val repo = resolveRepository(context)
            ensureAccountRecoveredLocked(repo, key)
            repo.loadProcessedRecordingKeys(key)
        }
    }

    fun clear(context: Context): Boolean {
        val cleared = synchronized(stateLock) {
            val repo = resolveRepository(context)
            val key = repo.getActiveAccountKey() ?: return false
            activeAttempts.keys.removeAll { it.accountKey == key }
            recoveredAccounts.add(key)
            repo.clearAnalyzedCalls(key)
        }
        if (cleared) {
            notifyListeners()
        }
        return cleared
    }

    internal fun activeRecordIdsForAccountLocked(key: String): Set<String> {
        return activeAttempts.keys
            .asSequence()
            .filter { it.accountKey == key }
            .map { it.recordId }
            .toSet()
    }

    private fun ensureAccountRecoveredLocked(repo: CallScreeningRepository, accountKey: String) {
        if (recoveredAccounts.add(accountKey)) {
            repo.recoverInterruptedAnalyzedCalls(accountKey, activeRecordIdsForAccountLocked(accountKey))
        }
    }
}
