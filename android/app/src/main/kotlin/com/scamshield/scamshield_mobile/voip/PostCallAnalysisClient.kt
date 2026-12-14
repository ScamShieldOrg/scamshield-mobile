package com.scamshield.scamshield_mobile.voip

import android.content.Context
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.SystemClock
import android.util.Log
import com.scamshield.scamshield_mobile.call.CallBlockReadiness
import com.scamshield.scamshield_mobile.call.CallNumberMatcher
import com.scamshield.scamshield_mobile.call.CallScreeningRepository
import com.scamshield.scamshield_mobile.network.AnalysisAttemptAbortedException
import com.scamshield.scamshield_mobile.network.AnalysisFailureKind
import com.scamshield.scamshield_mobile.network.AnalysisHttpException
import com.scamshield.scamshield_mobile.network.AnalysisTransportRetry
import com.scamshield.scamshield_mobile.network.LocalAudioAccessException
import com.scamshield.scamshield_mobile.notifications.ScamShieldNotificationPublisher
import org.json.JSONObject
import java.io.BufferedReader
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.io.InputStreamReader
import java.net.HttpURLConnection
import java.net.URL
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

object StagedAnalysisProgress {
    val STAGES_PERCENT = intArrayOf(23, 52, 87, 100)
    const val STAGE_INTERVAL_MS = 1_000L
    const val COMPLETION_HOLD_MS = 350L

    fun percentForElapsedMs(elapsedMs: Long, completed: Boolean): Int {
        if (completed) return 100
        val idx = (maxOf(0L, elapsedMs) / STAGE_INTERVAL_MS).toInt().coerceIn(0, 2)
        return STAGES_PERCENT[idx]
    }
}

data class PostCallNotificationContent(
    val title: String,
    val body: String,
    val accentColorArgb: Int,
    val isAlert: Boolean,
)

object PostCallNotificationFormatter {
    private val SCAM_VERDICTS = setOf("SCAM_RISK", "SCAM", "HIGH")

    fun isScamVerdict(verdict: String): Boolean =
        verdict.trim().uppercase(Locale.ROOT) in SCAM_VERDICTS

    fun format(
        entry: AnalyzedCallRecord,
        autoBlocked: Boolean = false,
        blockReadiness: CallBlockReadiness = CallBlockReadiness.READY,
    ): PostCallNotificationContent {
        val formattedPhone = formatPhoneOrNull(entry.callNumber)
        val suffix = if (formattedPhone != null) ": $formattedPhone" else ""
        return when (entry.verdict.trim().uppercase(Locale.ROOT)) {
            "SCAM_RISK", "SCAM", "HIGH" -> PostCallNotificationContent(
                title = "Cảnh báo cuộc gọi lừa đảo$suffix",
                body = if (autoBlocked) {
                    when (blockReadiness) {
                        CallBlockReadiness.READY ->
                            "Đã tự động chặn số này trong ScamShield. Chạm để xem chi tiết."
                        CallBlockReadiness.MISSING_SCREENING_ROLE ->
                            "Đã thêm vào danh sách chặn. Mở ScamShield để bật quyền Chặn cuộc gọi."
                        CallBlockReadiness.MISSING_CONTACTS_PERMISSION ->
                            "Đã thêm vào danh sách chặn. Cấp quyền Danh bạ trong ScamShield để chặn cả số đã lưu."
                        CallBlockReadiness.UNAVAILABLE ->
                            "Đã thêm vào danh sách chặn. Thiết bị này chưa hỗ trợ tự động chặn cuộc gọi."
                    }
                } else {
                    "Đã phân tích xong cuộc gọi. Phát hiện nguy cơ lừa đảo. Chạm để xem chi tiết."
                },
                accentColorArgb = 0xFFBA1A1A.toInt(),
                isAlert = true,
            )

            "LOW_RISK", "SAFE", "HAM" -> PostCallNotificationContent(
                title = "Cuộc gọi an toàn$suffix",
                body = "Đã phân tích xong cuộc gọi. Không phát hiện dấu hiệu lừa đảo. Chạm để xem chi tiết.",
                accentColorArgb = 0xFF047857.toInt(),
                isAlert = false,
            )

            else -> PostCallNotificationContent(
                title = "Đã phân tích cuộc gọi$suffix",
                body = "Đã phân tích xong cuộc gọi. Chạm để xem chi tiết kết quả.",
                accentColorArgb = 0xFF008CC7.toInt(),
                isAlert = false,
            )
        }
    }

    private fun formatPhoneOrNull(raw: String): String? {
        val trimmed = raw.trim()
        if (trimmed.isEmpty() || trimmed.equals("Unknown", ignoreCase = true)) {
            return null
        }
        val cleaned = trimmed.filter { it.isDigit() || it == '+' }
        if (cleaned.startsWith("+84") && (cleaned.length == 12 || cleaned.length == 13)) {
            return "+84 ${cleaned.substring(3, 6)} ${cleaned.substring(6, 9)} ${cleaned.substring(9)}"
        }
        val onlyDigits = cleaned.filter { it.isDigit() }
        if ((onlyDigits.length == 10 || onlyDigits.length == 11) && onlyDigits.startsWith("0")) {
            return "${onlyDigits.substring(0, 4)} ${onlyDigits.substring(4, 7)} ${onlyDigits.substring(7)}"
        }
        return trimmed
    }
}

data class SelectedRecordingInput(
    val audioUri: String,
    val displayName: String,
    val sizeBytes: Long,
    val lastModifiedMs: Long,
    val relativePath: String = "",
    val sourceMode: String = "MEDIA_STORE",
    val callNumber: String,
    val direction: String = AnalyzedCallRecord.DIRECTION_INCOMING,
    val answeredAtMs: Long = 0L,
    val endedAtMs: Long = 0L,
    val durationSec: Long = 0L,
)

data class SelectedAnalysisStartResult(
    val ok: Boolean,
    val alreadyExists: Boolean = false,
    val recordId: String = "",
    val record: Map<String, Any?>? = null,
    val code: String = "",
    val message: String = "",
) {
    fun toMap(): Map<String, Any?> = mapOf(
        "ok" to ok,
        "alreadyExists" to alreadyExists,
        "recordId" to recordId,
        "record" to record,
        "code" to code,
        "message" to message,
    )
}

object PostCallAnalysisClient {
    const val ACTION_OPEN_CALL_DETAIL = "com.scamshield.scamshield_mobile.OPEN_CALL_DETAIL"
    const val EXTRA_OPEN_CALL_RECORD_ID = "open_call_record_id"

    private const val TAG = "ScamShieldPostCall"
    private const val MAX_UPLOAD_BYTES = 100_000_000L
    private val executor = Executors.newSingleThreadExecutor()
    private val progressScheduler = Executors.newSingleThreadScheduledExecutor()

    fun formatUtcIsoTimestamp(epochMs: Long): String {
        val formatter = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US)
        formatter.timeZone = TimeZone.getTimeZone("UTC")
        return formatter.format(Date(epochMs))
    }

    fun scanAndAnalyzeAsync(
        context: Context,
        trigger: EndedCallTrigger?,
        delayBeforeScanMs: Long = 2_000L,
        onComplete: (() -> Unit)? = null,
    ) {
        val appContext = context.applicationContext
        executor.execute {
            try {
                scanAndAnalyzeBlocking(
                    appContext = appContext,
                    trigger = trigger,
                    delayBeforeScanMs = delayBeforeScanMs,
                )
            } finally {
                onComplete?.invoke()
            }
        }
    }

    fun scanAndAnalyzeBlocking(
        appContext: Context,
        trigger: EndedCallTrigger?,
        delayBeforeScanMs: Long = 2_000L,
    ) {
        try {
            val repository = CallScreeningRepository.getInstance(appContext)
            val accountKey = repository.getActiveAccountKey()
            if (accountKey == null) {
                Log.i(TAG, "SKIP_NO_ACTIVE_ACCOUNT")
                return
            }

            val initialConfig = PostCallConfigStore.load(appContext)
            if (trigger != null && !initialConfig.autoSyncEnabled) {
                Log.i(TAG, "SKIP_AUTO_SYNC disabled")
                return
            }
            if (delayBeforeScanMs > 0L) {
                Thread.sleep(delayBeforeScanMs)
            }
            if (repository.getActiveAccountKey() != accountKey) {
                Log.i(TAG, "SKIP_ACCOUNT_CHANGED_BEFORE_SCAN")
                return
            }

            val isAutomatic = trigger != null
            val scanStartElapsed = SystemClock.elapsedRealtime()
            var selection = RecordingFolderScanner.findBestRecording(
                context = appContext,
                safTreeUriOrPath = initialConfig.recordingTreeUri,
                processedKeys = AnalyzedCallStore.loadProcessedKeys(appContext, accountKey),
                callStartMs = trigger?.callStartMs,
                callEndMs = trigger?.callEndMs,
                callNumber = trigger?.callNumber,
                isAutomatic = isAutomatic,
            )
            if (selection.candidate == null && trigger != null) {
                val midConfig = PostCallConfigStore.load(appContext)
                if (!midConfig.autoSyncEnabled) {
                    Log.i(TAG, "SKIP_AUTO_SYNC disabled_before_retry")
                    return
                }
                Thread.sleep(2_000L)
                if (repository.getActiveAccountKey() != accountKey) {
                    Log.i(TAG, "SKIP_ACCOUNT_CHANGED_BEFORE_RETRY")
                    return
                }
                selection = RecordingFolderScanner.findBestRecording(
                    context = appContext,
                    safTreeUriOrPath = midConfig.recordingTreeUri,
                    processedKeys = AnalyzedCallStore.loadProcessedKeys(appContext, accountKey),
                    callStartMs = trigger.callStartMs,
                    callEndMs = trigger.callEndMs,
                    callNumber = trigger.callNumber,
                    isAutomatic = true,
                )
            }
            val scanLatencyMs = maxOf(0L, SystemClock.elapsedRealtime() - scanStartElapsed)
            val resolvedMatch = selection.match

            if (resolvedMatch == null) {
                val msg = if (selection.skippedWithoutPhoneCount > 0) {
                    "Không tìm thấy file ghi âm mới có số điện thoại (bỏ qua ${selection.skippedWithoutPhoneCount} file không có số điện thoại)."
                } else {
                    "Không tìm thấy file ghi âm mới (nguồn ${selection.sourceMode}, ${selection.scannedCount} audio, scan=${scanLatencyMs}ms)."
                }
                PostCallConfigStore.updateLastStatus(appContext, msg)
                Log.i(
                    TAG,
                    "NO_NEW_RECORDING source=${selection.sourceMode} candidates=${selection.scannedCount} skipped_without_phone=${selection.skippedWithoutPhoneCount} scan_latency_ms=$scanLatencyMs",
                )
                return
            }

            if (repository.getActiveAccountKey() != accountKey) {
                Log.i(TAG, "SKIP_ACCOUNT_CHANGED_AT_ADMISSION")
                return
            }

            val admissionConfig = PostCallConfigStore.load(appContext)
            if (trigger != null && !admissionConfig.autoSyncEnabled) {
                Log.i(TAG, "SKIP_AUTO_SYNC disabled_at_admission")
                return
            }

            val match = resolvedMatch.candidate
            val measuredDurationSec = readAudioDurationSec(appContext, match.uriString)
            val durationSec = when {
                trigger != null && trigger.durationSec > 0L -> trigger.durationSec
                (resolvedMatch.durationSec ?: 0L) > 0L -> resolvedMatch.durationSec!!
                measuredDurationSec > 0L -> measuredDurationSec
                else -> 0L
            }
            val endedAtMs = trigger?.callEndMs?.takeIf { it > 0L }
                ?: resolvedMatch.callEndMs?.takeIf { it > 0L }
                ?: match.lastModifiedMs.takeIf { it > 0L }
                ?: System.currentTimeMillis()
            val answeredAtMs = trigger?.callStartMs?.takeIf { it > 0L }
                ?: resolvedMatch.callStartMs?.takeIf { it > 0L }
                ?: maxOf(0L, endedAtMs - durationSec * 1000L)
            val callNumber = resolvedMatch.callNumber
            val direction = trigger?.direction?.takeIf { it.isNotBlank() }
                ?: resolvedMatch.direction?.takeIf { it.isNotBlank() }
                ?: AnalyzedCallRecord.DIRECTION_INCOMING
            val recordId = match.dedupKey()

            val analyzingRecord = AnalyzedCallRecord(
                id = recordId,
                clientRecordingId = "mobile-" + UUID.randomUUID(),
                callNumber = callNumber,
                direction = direction,
                answeredAtMs = answeredAtMs,
                endedAtMs = endedAtMs,
                durationSec = durationSec,
                filename = match.displayName,
                audioUri = match.uriString,
                status = AnalyzedCallRecord.STATUS_ANALYZING,
                uploadProgress = StagedAnalysisProgress.STAGES_PERCENT[0] / 100.0,
                updatedAtMs = System.currentTimeMillis(),
            )
            val attemptId = UUID.randomUUID().toString()
            val admitted = AnalyzedCallStore.admitForAnalysis(
                context = appContext,
                accountKey = accountKey,
                record = analyzingRecord,
                processedKey = recordId,
                attemptId = attemptId,
            )
            if (!admitted) {
                val msg = "Bỏ qua bản ghi cũ hơn danh sách hiện tại (${match.displayName})."
                PostCallConfigStore.updateLastStatus(appContext, msg)
                Log.i(TAG, "SKIP_STORE_EVICTED file=${match.displayName}")
                return
            }

            analyzeExistingRecord(
                appContext = appContext,
                accountKey = accountKey,
                config = admissionConfig,
                record = analyzingRecord,
                attemptId = attemptId,
                sourceMode = selection.sourceMode,
                scanStartElapsed = scanStartElapsed,
                relativePath = match.relativePath,
                existingTranscript = null,
            )
        } catch (error: InterruptedException) {
            Thread.currentThread().interrupt()
            Log.w(TAG, "SCAN_INTERRUPTED: ${error.message}")
        } catch (error: Exception) {
            val classified = AnalysisTransportRetry.classify(error)
            PostCallConfigStore.updateLastStatus(appContext, "Lỗi quét ghi âm: ${classified.userMessage}")
            Log.e(TAG, "ERROR: ${error.message}", error)
        }
    }

    fun admitAndAnalyzeSelectedRecording(
        appContext: Context,
        selection: SelectedRecordingInput,
    ): SelectedAnalysisStartResult {
        return admitAndAnalyzeSelectedRecording(
            appContext = appContext,
            selection = selection,
            nowMs = System.currentTimeMillis(),
            durationResolver = { uri -> readAudioDurationSec(appContext, uri) },
            dispatch = { runnable -> executor.execute(runnable) },
        )
    }

    internal fun admitAndAnalyzeSelectedRecording(
        appContext: Context,
        selection: SelectedRecordingInput,
        nowMs: Long,
        durationResolver: (String) -> Long,
        dispatch: (Runnable) -> Unit,
    ): SelectedAnalysisStartResult {
        AudioPlaybackPlayer.stop()

        val repository = AnalyzedCallStore.resolveRepository(appContext)
        val accountKey = repository.getActiveAccountKey()
            ?: return SelectedAnalysisStartResult(
                ok = false,
                code = "no_account",
                message = "Vui lòng đăng nhập để phân tích cuộc gọi.",
            )

        val sanitizedNumber = CallNumberMatcher.sanitizePhoneNumber(selection.callNumber)
            ?: return SelectedAnalysisStartResult(
                ok = false,
                code = "invalid_phone",
                message = "Bản ghi âm không có số điện thoại hợp lệ.",
            )

        val recordId = "${selection.displayName}|${selection.sizeBytes}|${selection.lastModifiedMs}"
        val existing = AnalyzedCallStore.findById(appContext, accountKey, recordId)
        if (existing != null) {
            return SelectedAnalysisStartResult(
                ok = true,
                alreadyExists = true,
                recordId = existing.id,
                record = existing.toMap(),
            )
        }

        val durationSec = if (selection.durationSec > 0L) {
            selection.durationSec
        } else {
            durationResolver(selection.audioUri).coerceAtLeast(0L)
        }
        val endedAtMs = selection.endedAtMs.takeIf { it > 0L }
            ?: selection.lastModifiedMs.takeIf { it > 0L }
            ?: nowMs
        val answeredAtMs = selection.answeredAtMs.takeIf { it > 0L }
            ?: maxOf(0L, endedAtMs - durationSec * 1000L)
        val direction = when (selection.direction.trim().uppercase(Locale.ROOT)) {
            AnalyzedCallRecord.DIRECTION_OUTGOING -> AnalyzedCallRecord.DIRECTION_OUTGOING
            else -> AnalyzedCallRecord.DIRECTION_INCOMING
        }

        val analyzingRecord = AnalyzedCallRecord(
            id = recordId,
            clientRecordingId = "mobile-" + UUID.randomUUID(),
            callNumber = sanitizedNumber,
            direction = direction,
            answeredAtMs = answeredAtMs,
            endedAtMs = endedAtMs,
            durationSec = durationSec,
            filename = selection.displayName,
            audioUri = selection.audioUri,
            status = AnalyzedCallRecord.STATUS_ANALYZING,
            uploadProgress = StagedAnalysisProgress.STAGES_PERCENT[0] / 100.0,
            errorMessage = "",
            errorType = "",
            retryAttempt = 0,
            updatedAtMs = nowMs,
        )
        val attemptId = UUID.randomUUID().toString()
        val admitted = AnalyzedCallStore.admitForAnalysis(
            context = appContext,
            accountKey = accountKey,
            record = analyzingRecord,
            processedKey = recordId,
            attemptId = attemptId,
        )
        if (!admitted) {
            return SelectedAnalysisStartResult(
                ok = false,
                code = "store_evicted",
                message = "Bản ghi âm này cũ hơn 60 cuộc gọi đang lưu trong lịch sử nên không thể thêm vào danh sách.",
            )
        }

        val startElapsed = SystemClock.elapsedRealtime()
        val sourceMode = selection.sourceMode.ifBlank { "MANUAL_PICKER" }
        dispatch(
            Runnable {
                val config = PostCallConfigStore.load(appContext)
                analyzeExistingRecord(
                    appContext = appContext,
                    accountKey = accountKey,
                    config = config,
                    record = analyzingRecord,
                    attemptId = attemptId,
                    sourceMode = sourceMode,
                    scanStartElapsed = startElapsed,
                    relativePath = selection.relativePath,
                    existingTranscript = null,
                )
            },
        )
        return SelectedAnalysisStartResult(
            ok = true,
            alreadyExists = false,
            recordId = analyzingRecord.id,
            record = analyzingRecord.toMap(),
        )
    }

    fun retryAnalysisAsync(
        context: Context,
        recordId: String,
        onComplete: (() -> Unit)? = null,
    ) {
        val appContext = context.applicationContext
        executor.execute {
            try {
                val accountKey = CallScreeningRepository.getInstance(appContext).getActiveAccountKey()
                    ?: return@execute
                val existing = AnalyzedCallStore.findById(appContext, accountKey, recordId)
                    ?: return@execute
                val config = PostCallConfigStore.load(appContext)
                val retrying = existing.copy(
                    status = AnalyzedCallRecord.STATUS_ANALYZING,
                    uploadProgress = StagedAnalysisProgress.STAGES_PERCENT[0] / 100.0,
                    errorMessage = "",
                    errorType = "",
                    retryAttempt = 0,
                    updatedAtMs = System.currentTimeMillis(),
                )
                val attemptId = UUID.randomUUID().toString()
                if (!AnalyzedCallStore.startAttemptForExisting(appContext, accountKey, retrying, attemptId)) {
                    return@execute
                }
                analyzeExistingRecord(
                    appContext = appContext,
                    accountKey = accountKey,
                    config = config,
                    record = retrying,
                    attemptId = attemptId,
                    sourceMode = "RETRY",
                    scanStartElapsed = SystemClock.elapsedRealtime(),
                    relativePath = "",
                    existingTranscript = null,
                )
            } catch (error: Exception) {
                Log.e(TAG, "RETRY_ERROR: ${error.message}", error)
            } finally {
                onComplete?.invoke()
            }
        }
    }

    fun uploadWithTranscriptAsync(
        context: Context,
        recordId: String,
        transcript: String,
        onComplete: (() -> Unit)? = null,
    ) {
        val appContext = context.applicationContext
        executor.execute {
            try {
                val accountKey = CallScreeningRepository.getInstance(appContext).getActiveAccountKey()
                    ?: return@execute
                val existing = AnalyzedCallStore.findById(appContext, accountKey, recordId)
                    ?: return@execute
                val config = PostCallConfigStore.load(appContext)
                val uploading = existing.copy(
                    status = AnalyzedCallRecord.STATUS_ANALYZING,
                    uploadProgress = StagedAnalysisProgress.STAGES_PERCENT[0] / 100.0,
                    errorMessage = "",
                    errorType = "",
                    retryAttempt = 0,
                    updatedAtMs = System.currentTimeMillis(),
                )
                val attemptId = UUID.randomUUID().toString()
                if (!AnalyzedCallStore.startAttemptForExisting(appContext, accountKey, uploading, attemptId)) {
                    return@execute
                }
                analyzeExistingRecord(
                    appContext = appContext,
                    accountKey = accountKey,
                    config = config,
                    record = uploading,
                    attemptId = attemptId,
                    sourceMode = "UPLOAD_WITH_TRANSCRIPT",
                    scanStartElapsed = SystemClock.elapsedRealtime(),
                    relativePath = "",
                    existingTranscript = transcript,
                )
            } catch (error: Exception) {
                Log.e(TAG, "UPLOAD_TRANSCRIPT_ERROR: ${error.message}", error)
            } finally {
                onComplete?.invoke()
            }
        }
    }

    private fun analyzeExistingRecord(
        appContext: Context,
        accountKey: String,
        config: PostCallConfig,
        record: AnalyzedCallRecord,
        attemptId: String,
        sourceMode: String,
        scanStartElapsed: Long,
        relativePath: String,
        existingTranscript: String?,
    ) {
        val currentRetryAttempt = AtomicInteger(0)
        try {
            if (!AnalyzedCallStore.isAttemptOwned(accountKey, record.id, attemptId)) {
                return
            }
            if (config.accessToken.isBlank()) {
                throw IllegalStateException("Cần đăng nhập tài khoản ScamShield để tải lên và phân tích cuộc gọi.")
            }
            val resolvedUri = resolveReadableUri(appContext, record.audioUri, record.filename)
                ?: throw LocalAudioAccessException("Không tìm thấy file ghi âm gốc trên máy.")
            val rawEndpoint = if (existingTranscript != null) {
                PostCallConfigStore.resolveAudioEndpoint(config.apiBaseUrl, "/api/audio/recordings")
            } else {
                PostCallConfigStore.resolveAudioEndpoint(config.apiBaseUrl, "/api/audio/recordings/analyze")
            }
            val endpoint = PostCallConfigStore.validateAuthenticatedUploadUrl(
                endpointUrl = rawEndpoint,
                trustedSyncedBaseUrl = config.syncedDefaultApiBaseUrl,
                allowDebugHttpAndOverrides = PostCallConfigStore.isDebuggable(appContext),
            )
            val prepLatencyMs = maxOf(0L, SystemClock.elapsedRealtime() - scanStartElapsed)
            Log.i(
                TAG,
                "UPLOAD_START source=$sourceMode endpoint=$endpoint clientRecordingId=${record.clientRecordingId} file=${record.filename} path=$relativePath scan_latency_ms=$prepLatencyMs",
            )
            PostCallConfigStore.updateLastStatus(
                appContext,
                "Đang tải lên & phân tích ${record.filename}...",
            )

            val progressLock = Any()
            val finished = AtomicBoolean(false)
            val scheduledTicks = ArrayList<ScheduledFuture<*>>()

            fun cancelScheduledTicksLocked() {
                for (tick in scheduledTicks) {
                    tick.cancel(false)
                }
                scheduledTicks.clear()
            }

            fun publishStage(percent: Int, expectedAttempt: Int = currentRetryAttempt.get()): Boolean {
                synchronized(progressLock) {
                    if (finished.get() || currentRetryAttempt.get() != expectedAttempt) {
                        return false
                    }
                    return AnalyzedCallStore.updateIfOwned(
                        context = appContext,
                        accountKey = accountKey,
                        record = record.copy(
                            status = AnalyzedCallRecord.STATUS_ANALYZING,
                            uploadProgress = percent / 100.0,
                            errorMessage = "",
                            errorType = "",
                            retryAttempt = currentRetryAttempt.get(),
                            updatedAtMs = System.currentTimeMillis(),
                        ),
                        attemptId = attemptId,
                    )
                }
            }

            fun scheduleProgressTicks(attempt: Int) {
                synchronized(progressLock) {
                    cancelScheduledTicksLocked()
                    if (finished.get()) return
                    scheduledTicks.add(
                        progressScheduler.schedule(
                            { publishStage(StagedAnalysisProgress.STAGES_PERCENT[1], attempt) },
                            StagedAnalysisProgress.STAGE_INTERVAL_MS,
                            TimeUnit.MILLISECONDS,
                        ),
                    )
                    scheduledTicks.add(
                        progressScheduler.schedule(
                            { publishStage(StagedAnalysisProgress.STAGES_PERCENT[2], attempt) },
                            StagedAnalysisProgress.STAGE_INTERVAL_MS * 2L,
                            TimeUnit.MILLISECONDS,
                        ),
                    )
                }
            }

            if (!publishStage(StagedAnalysisProgress.STAGES_PERCENT[0], 0)) {
                return
            }
            scheduleProgressTicks(0)

            val responseRoot = try {
                AnalysisTransportRetry.executeWithSingleRetry(
                    shouldContinue = { AnalyzedCallStore.isAttemptOwned(accountKey, record.id, attemptId) },
                    onRetryScheduled = { nextAttempt, classified, cause ->
                        Log.w(
                            TAG,
                            "UPLOAD_RETRY_SCHEDULED attempt=${nextAttempt + 1} id=${record.id} clientRecordingId=${record.clientRecordingId} kind=${classified.kind.wireValue} cause=${cause.javaClass.simpleName}: ${cause.message}",
                        )
                        synchronized(progressLock) {
                            currentRetryAttempt.set(nextAttempt)
                            cancelScheduledTicksLocked()
                        }
                        publishStage(StagedAnalysisProgress.STAGES_PERCENT[0], nextAttempt)
                        PostCallConfigStore.updateLastStatus(
                            appContext,
                            "Mất kết nối tạm thời khi phân tích ${record.filename}. Đang tự động thử kết nối lại...",
                        )
                    },
                ) { attemptIndex ->
                    if (attemptIndex > 0) {
                        scheduleProgressTicks(attemptIndex)
                    }
                    uploadMultipartToCore(
                        context = appContext,
                        endpointUrl = endpoint,
                        accessToken = config.accessToken,
                        audioUri = resolvedUri,
                        record = record,
                        existingTranscript = existingTranscript,
                        attemptIndex = attemptIndex,
                    )
                }
            } finally {
                synchronized(progressLock) {
                    finished.set(true)
                    cancelScheduledTicksLocked()
                }
            }

            if (
                AnalyzedCallStore.updateIfOwned(
                    context = appContext,
                    accountKey = accountKey,
                    record = record.copy(
                        status = AnalyzedCallRecord.STATUS_ANALYZING,
                        uploadProgress = StagedAnalysisProgress.STAGES_PERCENT[3] / 100.0,
                        errorMessage = "",
                        errorType = "",
                        retryAttempt = currentRetryAttempt.get(),
                        updatedAtMs = System.currentTimeMillis(),
                    ),
                    attemptId = attemptId,
                )
            ) {
                try {
                    Thread.sleep(StagedAnalysisProgress.COMPLETION_HOLD_MS)
                } catch (_: InterruptedException) {
                    Thread.currentThread().interrupt()
                }
            } else {
                Log.i(TAG, "SKIP_DELETED_RECORD_COMPLETE id=${record.id}")
                return
            }

            val data = responseRoot.optJSONObject("data") ?: responseRoot
            val completed = applyCoreResponse(record, data, resolvedUri, existingTranscript)
            val persisted = AnalyzedCallStore.completeIfOwned(appContext, accountKey, completed, attemptId)
            if (!persisted) {
                Log.i(TAG, "SKIP_DELETED_RECORD_NOTIFICATION id=${record.id}")
                return
            }

            val statusMsg = "Đã lưu & phân tích ${completed.filename}: ${completed.verdict} (recordingId=${completed.serverRecordingId})"
            PostCallConfigStore.updateLastStatus(appContext, statusMsg)
            Log.i(
                TAG,
                "ANALYZED recordingId=${completed.serverRecordingId} verdict=${completed.verdict} tier=${completed.tierExecuted} stt_ms=${completed.sttLatencyMs} ai_ms=${completed.aiLatencyMs}",
            )

            if (completed.status == AnalyzedCallRecord.STATUS_COMPLETED) {
                handleCompletedCallNotificationAndAutoBlock(
                    appContext = appContext,
                    accountKey = accountKey,
                    completed = completed,
                )
            }
        } catch (_: AnalysisAttemptAbortedException) {
            Log.i(TAG, "UPLOAD_ABORTED id=${record.id}")
        } catch (error: InterruptedException) {
            Thread.currentThread().interrupt()
            val interrupted = record.copy(
                status = AnalyzedCallRecord.STATUS_FAILED,
                uploadProgress = 0.0,
                errorMessage = "Quá trình phân tích bị gián đoạn. Chạm Thử lại để tiếp tục.",
                errorType = AnalyzedCallRecord.ERROR_TYPE_ANALYSIS,
                retryAttempt = currentRetryAttempt.get(),
                updatedAtMs = System.currentTimeMillis(),
            )
            AnalyzedCallStore.completeIfOwned(appContext, accountKey, interrupted, attemptId)
            Log.w(TAG, "UPLOAD_INTERRUPTED id=${record.id}: ${error.message}")
        } catch (error: Exception) {
            val classified = AnalysisTransportRetry.classify(error)
            val failed = record.copy(
                status = AnalyzedCallRecord.STATUS_FAILED,
                uploadProgress = 0.0,
                errorMessage = classified.userMessage,
                errorType = classified.kind.wireValue,
                retryAttempt = currentRetryAttempt.get(),
                updatedAtMs = System.currentTimeMillis(),
            )
            val persisted = AnalyzedCallStore.completeIfOwned(appContext, accountKey, failed, attemptId)
            if (persisted) {
                val statusPrefix = if (classified.kind == AnalysisFailureKind.NETWORK) {
                    "Lỗi đường truyền"
                } else {
                    "Lỗi phân tích"
                }
                PostCallConfigStore.updateLastStatus(
                    appContext,
                    "$statusPrefix ${record.filename}: ${classified.userMessage}",
                )
            }
            Log.e(
                TAG,
                "ERROR id=${record.id} kind=${classified.kind.wireValue} retryAttempt=${currentRetryAttempt.get()}: ${error.message}",
                error,
            )
        } finally {
            AnalyzedCallStore.clearAttemptIfMatches(accountKey, record.id, attemptId)
        }
    }

    internal fun handleCompletedCallNotificationAndAutoBlock(
        appContext: Context,
        accountKey: String,
        completed: AnalyzedCallRecord,
        repository: CallScreeningRepository = CallScreeningRepository.getInstance(appContext),
        readinessProvider: (Context) -> CallBlockReadiness = CallBlockReadiness::check,
    ) {
        if (repository.getActiveAccountKey() != accountKey) return
        val isScam = PostCallNotificationFormatter.isScamVerdict(completed.verdict)
        val validPhone = CallNumberMatcher.sanitizePhoneNumber(completed.callNumber)
        var alreadyBlocked = validPhone != null && repository.isNumberBlocked(validPhone, accountKey)
        var autoBlocked = false
        var blockReadiness = CallBlockReadiness.READY
        if (isScam && validPhone != null && !alreadyBlocked && repository.isAutoBlockOnScamEnabled(accountKey)) {
            autoBlocked = repository.setNumberBlocked(
                rawNumber = validPhone,
                blocked = true,
                enableScreening = true,
                accountKey = accountKey,
            ) == true
            if (autoBlocked) {
                alreadyBlocked = true
                blockReadiness = readinessProvider(appContext)
                val maskedPhone = if (validPhone.length <= 3) "***" else "***${validPhone.takeLast(3)}"
                Log.i(TAG, "AUTO_BLOCKED number=$maskedPhone readiness=$blockReadiness")
            }
        }
        if (repository.getActiveAccountKey() != accountKey) return
        ScamShieldNotificationPublisher.postPostCallResult(
            context = appContext,
            recordId = completed.id,
            content = PostCallNotificationFormatter.format(
                entry = completed,
                autoBlocked = autoBlocked,
                blockReadiness = blockReadiness,
            ),
            callNumber = validPhone,
            alreadyBlocked = alreadyBlocked,
            accountKey = accountKey,
        )
    }

    internal fun applyCoreResponse(
        record: AnalyzedCallRecord,
        data: JSONObject,
        resolvedUri: String,
        existingTranscript: String?,
        nowMs: Long = System.currentTimeMillis(),
    ): AnalyzedCallRecord {
        val evidenceArray = if (data.isNull("evidence")) null else data.optJSONArray("evidence")
        val evidence = ArrayList<String>()
        if (evidenceArray != null) {
            for (i in 0 until evidenceArray.length()) {
                if (evidenceArray.isNull(i)) continue
                val item = evidenceArray.optString(i, "").trim()
                if (item.isNotEmpty()) evidence.add(item)
            }
        }
        val aiDetailsObj = if (data.isNull("aiDetails")) null else data.optJSONObject("aiDetails")
        val aiDetailsJson = aiDetailsObj?.toString() ?: record.aiDetailsJson
        return record.copy(
            serverRecordingId = data.optNonNullString("recordingId", record.serverRecordingId),
            callNumber = data.optNonNullString("callerNumber", record.callNumber).ifBlank { record.callNumber },
            filename = data.optNonNullString("originalFilename", record.filename).ifBlank { record.filename },
            audioUri = resolvedUri,
            durationSec = data.optNonNullLong("durationSeconds", record.durationSec)
                .takeIf { it > 0L } ?: record.durationSec,
            status = AnalyzedCallRecord.STATUS_COMPLETED,
            uploadProgress = 1.0,
            verdict = data.optNonNullString("verdict", record.verdict).ifBlank { "UNKNOWN" },
            riskScore = data.optNonNullDouble("riskScore", record.riskScore),
            tierExecuted = data.optNonNullInt("tierExecuted", record.tierExecuted),
            scamType = data.optNonNullString("scamType", record.scamType),
            summary = data.optNonNullString("summary", record.summary),
            transcript = data.optNonNullString("transcript", existingTranscript ?: record.transcript),
            evidence = evidence,
            aiDetailsJson = aiDetailsJson,
            sttLatencyMs = data.optNonNullDouble("sttLatencyMs", 0.0),
            aiLatencyMs = data.optNonNullDouble("aiLatencyMs", 0.0),
            errorMessage = "",
            errorType = "",
            retryAttempt = 0,
            updatedAtMs = nowMs,
        )
    }

    private fun JSONObject.optNonNullString(key: String, fallback: String = ""): String {
        return if (!has(key) || isNull(key)) fallback else optString(key, fallback)
    }

    private fun JSONObject.optNonNullDouble(key: String, fallback: Double = 0.0): Double {
        return if (!has(key) || isNull(key)) fallback else optDouble(key, fallback)
    }

    private fun JSONObject.optNonNullInt(key: String, fallback: Int = 0): Int {
        return if (!has(key) || isNull(key)) fallback else optInt(key, fallback)
    }

    private fun JSONObject.optNonNullLong(key: String, fallback: Long = 0L): Long {
        return if (!has(key) || isNull(key)) fallback else optLong(key, fallback)
    }

    private fun uploadMultipartToCore(
        context: Context,
        endpointUrl: String,
        accessToken: String,
        audioUri: String,
        record: AnalyzedCallRecord,
        existingTranscript: String?,
        attemptIndex: Int = 0,
    ): JSONObject {
        val audioSize = queryAudioSize(context, audioUri)
        return uploadMultipartStream(
            endpointUrl = endpointUrl,
            accessToken = accessToken,
            record = record,
            existingTranscript = existingTranscript,
            audioSize = audioSize,
            attemptIndex = attemptIndex,
            openAudioStream = { openRecordingStream(context, audioUri) },
        )
    }

    internal fun uploadMultipartStream(
        endpointUrl: String,
        accessToken: String,
        record: AnalyzedCallRecord,
        existingTranscript: String?,
        audioSize: Long,
        attemptIndex: Int = 0,
        openAudioStream: () -> InputStream,
        connectTimeoutMs: Int = 15_000,
        readTimeoutMs: Int = 120_000,
    ): JSONObject {
        if (audioSize > MAX_UPLOAD_BYTES) {
            throw IllegalStateException("File ghi âm vượt quá giới hạn 100 MB (100,000,000 bytes)")
        }

        val boundary = "----ScamShieldAudio${UUID.randomUUID().toString().replace("-", "")}"
        val crlf = "\r\n"

        val metadataJson = JSONObject().apply {
            put("clientRecordingId", record.clientRecordingId)
            if (record.callNumber.isNotBlank() && !record.callNumber.equals("Unknown", ignoreCase = true)) {
                put("callerNumber", record.callNumber)
            }
            if (record.direction.isNotBlank()) {
                put("callDirection", record.direction)
            }
            if (record.answeredAtMs > 0L) {
                put("callStartedAt", formatUtcIsoTimestamp(record.answeredAtMs))
            }
        }.toString()

        val safeFilename = record.filename.replace("\"", "_").ifBlank { "recording.m4a" }
        val mimeType = guessAudioMime(safeFilename)

        val preamble = ByteArrayOutputStream().apply {
            write("--$boundary$crlf".toByteArray(Charsets.UTF_8))
            write("Content-Disposition: form-data; name=\"metadata\"$crlf".toByteArray(Charsets.UTF_8))
            write("Content-Type: application/json; charset=UTF-8$crlf$crlf".toByteArray(Charsets.UTF_8))
            write(metadataJson.toByteArray(Charsets.UTF_8))
            write(crlf.toByteArray(Charsets.UTF_8))

            if (existingTranscript != null) {
                write("--$boundary$crlf".toByteArray(Charsets.UTF_8))
                write("Content-Disposition: form-data; name=\"transcript\"$crlf".toByteArray(Charsets.UTF_8))
                write("Content-Type: text/plain; charset=UTF-8$crlf$crlf".toByteArray(Charsets.UTF_8))
                write(existingTranscript.toByteArray(Charsets.UTF_8))
                write(crlf.toByteArray(Charsets.UTF_8))
            }

            write("--$boundary$crlf".toByteArray(Charsets.UTF_8))
            write("Content-Disposition: form-data; name=\"audio\"; filename=\"$safeFilename\"$crlf".toByteArray(Charsets.UTF_8))
            write("Content-Type: $mimeType$crlf$crlf".toByteArray(Charsets.UTF_8))
        }.toByteArray()
        val closing = "$crlf--$boundary--$crlf".toByteArray(Charsets.UTF_8)

        val audioInput = try {
            openAudioStream()
        } catch (ex: LocalAudioAccessException) {
            throw ex
        } catch (ex: IOException) {
            throw LocalAudioAccessException("Không đọc được file ghi âm gốc trên máy.", ex)
        } catch (ex: SecurityException) {
            throw LocalAudioAccessException("Không có quyền đọc file ghi âm gốc trên máy.", ex)
        }

        val connection = (URL(endpointUrl).openConnection() as HttpURLConnection).apply {
            requestMethod = "POST"
            connectTimeout = connectTimeoutMs
            readTimeout = readTimeoutMs
            doOutput = true
            if (audioSize > 0L) {
                setFixedLengthStreamingMode(preamble.size.toLong() + audioSize + closing.size.toLong())
            } else {
                setChunkedStreamingMode(64 * 1024)
            }
            setRequestProperty("Content-Type", "multipart/form-data; boundary=$boundary")
            setRequestProperty("Accept", "application/json")
            setRequestProperty("Authorization", "Bearer $accessToken")
            setRequestProperty("ngrok-skip-browser-warning", "true")
            if (attemptIndex > 0) {
                setRequestProperty("Connection", "close")
            }
        }

        try {
            try {
                connection.outputStream.use { out ->
                    out.write(preamble)
                    val buffer = ByteArray(16 * 1024)
                    var uploaded = 0L
                    while (true) {
                        val read = try {
                            audioInput.read(buffer)
                        } catch (ex: IOException) {
                            throw LocalAudioAccessException("Không đọc được file ghi âm gốc trên máy.", ex)
                        }
                        if (read < 0) break
                        uploaded += read
                        if (uploaded > MAX_UPLOAD_BYTES) {
                            throw IllegalStateException("File ghi âm vượt quá giới hạn 100 MB (100,000,000 bytes)")
                        }
                        out.write(buffer, 0, read)
                    }
                    out.write(closing)
                    out.flush()
                }
            } finally {
                try {
                    audioInput.close()
                } catch (_: IOException) {
                }
            }

            val code = connection.responseCode
            val stream = if (code in 200..299) connection.inputStream else connection.errorStream
            val body = stream?.let {
                BufferedReader(InputStreamReader(it, Charsets.UTF_8)).use { reader -> reader.readText() }
            } ?: ""

            if (code !in 200..299) {
                val (isBackendJsonError, serverMessage) = AnalysisTransportRetry.parseBackendJsonError(body)
                throw AnalysisHttpException(
                    statusCode = code,
                    serverMessage = serverMessage,
                    isBackendJsonError = isBackendJsonError,
                )
            }
            return JSONObject(body)
        } finally {
            connection.disconnect()
        }
    }

    private fun openRecordingStream(context: Context, uriString: String): InputStream {
        val uri = Uri.parse(uriString)
        return if (uri.scheme == "file") {
            File(uri.path ?: "").inputStream()
        } else {
            context.contentResolver.openInputStream(uri)
                ?: throw LocalAudioAccessException("Không đọc được file ghi âm gốc trên máy.")
        }
    }

    private fun queryAudioSize(context: Context, uriString: String): Long {
        val uri = Uri.parse(uriString)
        if (uri.scheme == "file") {
            return File(uri.path ?: "").length()
        }
        return try {
            context.contentResolver.openAssetFileDescriptor(uri, "r")?.use { it.length } ?: -1L
        } catch (_: Exception) {
            -1L
        }
    }

    private fun guessAudioMime(filename: String): String {
        val lower = filename.lowercase()
        return when {
            lower.endsWith(".mp3") -> "audio/mpeg"
            lower.endsWith(".wav") -> "audio/wav"
            else -> "audio/mp4"
        }
    }

    private fun resolveReadableUri(context: Context, uriString: String, filename: String): String? {
        if (uriString.isNotBlank()) return uriString
        val trimmed = filename.trim()
        if (trimmed.isEmpty()) return null
        return RecordingFolderScanner.scanMediaStore(context)
            .firstOrNull { it.displayName.equals(trimmed, ignoreCase = true) }
            ?.uriString
    }

    internal fun readAudioDurationSec(context: Context, uriString: String): Long {
        val retriever = MediaMetadataRetriever()
        return try {
            val uri = Uri.parse(uriString)
            if (uri.scheme == "file") {
                retriever.setDataSource(File(uri.path ?: "").absolutePath)
            } else {
                retriever.setDataSource(context, uri)
            }
            val ms = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L
            if (ms > 0L) maxOf(1L, (ms + 500L) / 1000L) else 0L
        } catch (_: Exception) {
            0L
        } finally {
            try {
                retriever.release()
            } catch (_: Exception) {
            }
        }
    }
}
