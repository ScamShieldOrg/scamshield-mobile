package com.scamshield.scamshield_mobile.watcher

import android.content.Context
import android.content.pm.ApplicationInfo
import android.os.SystemClock
import android.util.Log
import com.scamshield.scamshield_mobile.network.AnalysisFailureKind
import com.scamshield.scamshield_mobile.network.AnalysisHttpException
import com.scamshield.scamshield_mobile.network.AnalysisTransportRetry
import com.scamshield.scamshield_mobile.network.ClassifiedAnalysisError
import com.scamshield.scamshield_mobile.network.ClassifiedAnalysisException
import com.scamshield.scamshield_mobile.notifications.ScamShieldNotificationPublisher
import com.scamshield.scamshield_mobile.watcher.db.AnalyzedSmsEntity
import org.json.JSONObject
import java.io.BufferedReader
import java.io.InputStreamReader
import java.net.HttpURLConnection
import java.net.URL
import java.util.Locale
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors

internal class HttpStatusException(
    val statusCode: Int,
    message: String,
) : IllegalStateException(message)

object ScamCheckBackgroundClient {
    private const val TAG = "ScamShieldWatcher"
    private const val SCAM_CHECK_TIMEOUT_MS = 90_000
    private val executor = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "scamshield-watcher-bg").apply { isDaemon = true }
    }
    private val activeRecordIds = ConcurrentHashMap.newKeySet<String>()

    fun activeRecordIdsSnapshot(): Set<String> = activeRecordIds.toSet()

    fun processIncoming(
        context: Context,
        message: IncomingMessage,
        isGroupSummary: Boolean,
        receivedElapsedMs: Long,
        onComplete: (() -> Unit)? = null,
    ) {
        val appContext = context.applicationContext
        executor.execute {
            try {
                processIncomingBlocking(
                    appContext = appContext,
                    message = message,
                    isGroupSummary = isGroupSummary,
                    receivedElapsedMs = receivedElapsedMs,
                )
            } finally {
                onComplete?.invoke()
            }
        }
    }

    fun retryAnalysisAsync(
        context: Context,
        recordId: String,
        onComplete: (() -> Unit)? = null,
    ) {
        val appContext = context.applicationContext
        val trimmedId = recordId.trim()
        if (trimmedId.isEmpty()) {
            onComplete?.invoke()
            return
        }
        executor.execute {
            try {
                retryAnalysisBlocking(appContext, trimmedId)
            } finally {
                onComplete?.invoke()
            }
        }
    }

    internal fun retryAnalysisBlocking(
        appContext: Context,
        recordId: String,
    ) {
        val repository = SmsAnalysisRepository.getInstance(appContext)
        val activeAccountKey = repository.getActiveAccountKey() ?: return
        val existing = repository.getMessageById(recordId, activeAccountKey) ?: return
        if (existing.body.isBlank()) return
        val analyzing = existing.copy(
            status = AnalyzedSmsEntity.STATUS_ANALYZING,
            errorType = "",
            errorMessage = "",
            updatedAtMs = System.currentTimeMillis(),
        )
        if (!repository.updateMessageIfPresent(analyzing)) return
        activeRecordIds.add(analyzing.id)
        try {
            analyzeAndPersistSmsEntity(appContext, repository, analyzing)
        } finally {
            activeRecordIds.remove(analyzing.id)
        }
    }

    fun processIncomingBlocking(
        appContext: Context,
        message: IncomingMessage,
        isGroupSummary: Boolean,
        receivedElapsedMs: Long,
    ) {
        when (message.source) {
            MessageChannelSource.SMS -> processIncomingSmsBlocking(
                appContext = appContext,
                message = message,
                receivedElapsedMs = receivedElapsedMs,
            )

            MessageChannelSource.ZALO -> processIncomingZaloBlocking(
                appContext = appContext,
                message = message,
                isGroupSummary = isGroupSummary,
                receivedElapsedMs = receivedElapsedMs,
            )
        }
    }

    private fun processIncomingSmsBlocking(
        appContext: Context,
        message: IncomingMessage,
        receivedElapsedMs: Long,
    ) {
        val localLatencyMs = maxOf(0L, SystemClock.elapsedRealtime() - receivedElapsedMs)
        val body = message.body.trim()
        if (body.isEmpty()) {
            logSkip(appContext, message, "empty_body", localLatencyMs)
            return
        }

        val repository = SmsAnalysisRepository.getInstance(appContext)
        val activeAccountKey = repository.getActiveAccountKey()
        if (activeAccountKey == null) {
            logSkip(appContext, message, "no_active_account", localLatencyMs)
            return
        }

        val settings = repository.loadSettings(activeAccountKey)
        if (!settings.smsEnabled) {
            logSkip(appContext, message, "sms_watcher_disabled", localLatencyMs)
            return
        }

        val watched = repository.isWatchedSmsSender(message.sender, activeAccountKey)
        if (watched == null) {
            logSkip(appContext, message, "sender_not_watched", localLatencyMs)
            return
        }

        val dedupKey = "SMS|${watched.canonicalSender}|${MessageFilter.normalizeBody(body)}"
        if (WatcherStore.dedupCache.checkAndMark(dedupKey, message.receivedAtMs)) {
            logSkip(appContext, message, "duplicate_within_5s", localLatencyMs)
            return
        }

        val nowMs = System.currentTimeMillis()
        val rawSender = message.sender.trim().ifEmpty { watched.displaySender }
        val initialEntity = AnalyzedSmsEntity(
            accountKey = activeAccountKey,
            id = UUID.randomUUID().toString(),
            canonicalSender = watched.canonicalSender,
            rawSender = rawSender,
            source = AnalyzedSmsEntity.SOURCE_SMS,
            body = body,
            receivedAtMs = message.receivedAtMs,
            status = AnalyzedSmsEntity.STATUS_ANALYZING,
            localLatencyMs = localLatencyMs,
            updatedAtMs = nowMs,
        )
        if (!repository.upsertAnalyzedSms(initialEntity)) {
            WatcherStore.dedupCache.remove(dedupKey)
            return
        }
        activeRecordIds.add(initialEntity.id)
        try {
            Log.i(
                TAG,
                "DISPATCH source=SMS sender=$rawSender id=${initialEntity.id} local_latency_ms=$localLatencyMs",
            )
            analyzeAndPersistSmsEntity(appContext, repository, initialEntity)
        } finally {
            activeRecordIds.remove(initialEntity.id)
        }
    }

    private fun analyzeAndPersistSmsEntity(
        appContext: Context,
        repository: SmsAnalysisRepository,
        entity: AnalyzedSmsEntity,
    ) {
        try {
            val token = resolveAuthToken(appContext, entity.accountKey)
            if (token.isNullOrBlank()) {
                val failed = entity.copy(
                    status = AnalyzedSmsEntity.STATUS_FAILED,
                    errorType = AnalyzedSmsEntity.ERROR_TYPE_ANALYSIS,
                    errorMessage = "Phiên đăng nhập chưa sẵn sàng hoặc đã hết hạn. Vui lòng đăng nhập lại rồi thử lại.",
                    updatedAtMs = System.currentTimeMillis(),
                )
                repository.updateMessageIfPresent(failed)
                WatcherStore.appendLog(
                    appContext,
                    WatcherLogEntry(
                        timestampMs = entity.receivedAtMs,
                        source = entity.source,
                        sender = entity.rawSender,
                        bodyPreview = entity.body,
                        action = "ERROR",
                        verdict = "ERROR",
                        detail = "Lỗi phân tích: ${failed.errorMessage}",
                        localLatencyMs = entity.localLatencyMs,
                    ),
                )
                return
            }

            val sourceTag = if (entity.source == AnalyzedSmsEntity.SOURCE_ZALO) {
                MessageChannelSource.ZALO.name
            } else {
                MessageChannelSource.SMS.name
            }
            val data = callAuthenticatedScamCheckApi(
                context = appContext,
                accessToken = token,
                content = "[$sourceTag - ${entity.rawSender}] ${entity.body}",
            )
            val completed = applyScamCheckResponse(
                entity = entity,
                data = data,
                nowMs = System.currentTimeMillis(),
            )
            val updated = repository.updateMessageIfPresent(completed)
            if (!updated) {
                if (repository.getMessageById(entity.id, entity.accountKey) != null) {
                    repository.updateMessageIfPresent(
                        entity.copy(
                            status = AnalyzedSmsEntity.STATUS_FAILED,
                            errorType = AnalyzedSmsEntity.ERROR_TYPE_ANALYSIS,
                            errorMessage = "Không thể lưu kết quả phân tích. Vui lòng thử lại.",
                            updatedAtMs = System.currentTimeMillis(),
                        ),
                    )
                }
                return
            }
            WatcherStore.appendLog(
                appContext,
                WatcherLogEntry(
                    timestampMs = completed.receivedAtMs,
                    source = completed.source,
                    sender = completed.rawSender,
                    bodyPreview = completed.body,
                    action = "ANALYZED",
                    verdict = completed.verdict,
                    detail = completed.summary.ifBlank { "Đã kiểm tra tin nhắn." },
                    localLatencyMs = completed.localLatencyMs,
                ),
            )
            Log.i(
                TAG,
                "VERDICT source=$sourceTag sender=${completed.rawSender} id=${completed.id} verdict=${completed.verdict} local_latency_ms=${completed.localLatencyMs}",
            )
            val settings = repository.loadSettings(completed.accountKey)
            val isScam = MessageFilter.isHighRiskVerdict(completed.verdict)
            val isSafe = MessageFilter.isSafeVerdict(completed.verdict)
            var autoUnwatched = false
            if (completed.source == AnalyzedSmsEntity.SOURCE_SMS && isScam && settings.autoUnwatchOnScam) {
                autoUnwatched = repository.removeWatchedSender(completed.canonicalSender, completed.accountKey)
                val maskedSender = if (completed.canonicalSender.length <= 3) {
                    "***"
                } else {
                    "***${completed.canonicalSender.takeLast(3)}"
                }
                Log.i(TAG, "AUTO_UNWATCHED sender=$maskedSender removed=$autoUnwatched")
            }
            val stillWatched = completed.source == AnalyzedSmsEntity.SOURCE_SMS &&
                !autoUnwatched &&
                repository.isWatchedSmsSender(completed.canonicalSender, completed.accountKey) != null
            val interval = SmsNotificationInterval.fromMinutes(settings.notificationIntervalMinutes)
            if (
                !interval.isDigest &&
                repository.getActiveAccountKey() == completed.accountKey &&
                (isScam || isSafe)
            ) {
                val fallbackSummary = if (isSafe) {
                    "Chưa phát hiện dấu hiệu lừa đảo."
                } else {
                    "Phát hiện tin nhắn có dấu hiệu lừa đảo."
                }
                ScamShieldNotificationPublisher.postWatcherAlert(
                    context = appContext,
                    sourceName = sourceTag,
                    sender = completed.rawSender,
                    verdict = completed.verdict,
                    summary = completed.summary.ifBlank { fallbackSummary },
                    body = completed.body,
                    recordId = completed.id,
                    canonicalSender = if (stillWatched) completed.canonicalSender else null,
                    autoUnwatched = autoUnwatched,
                    accountKey = completed.accountKey,
                )
            }
        } catch (error: Exception) {
            val sourceTag = if (entity.source == AnalyzedSmsEntity.SOURCE_ZALO) {
                MessageChannelSource.ZALO.name
            } else {
                MessageChannelSource.SMS.name
            }
            val classified = AnalysisTransportRetry.classify(error)
            val failed = entity.copy(
                status = AnalyzedSmsEntity.STATUS_FAILED,
                errorType = classified.kind.wireValue,
                errorMessage = classified.userMessage,
                updatedAtMs = System.currentTimeMillis(),
            )
            repository.updateMessageIfPresent(failed)
            val detail = formatFailureDetail(classified)
            Log.e(
                TAG,
                "ERROR source=$sourceTag sender=${entity.rawSender} id=${entity.id} kind=${classified.kind.wireValue}: ${error.message}",
                error,
            )
            WatcherStore.appendLog(
                appContext,
                WatcherLogEntry(
                    timestampMs = entity.receivedAtMs,
                    source = entity.source,
                    sender = entity.rawSender,
                    bodyPreview = entity.body,
                    action = "ERROR",
                    verdict = "ERROR",
                    detail = detail,
                    localLatencyMs = entity.localLatencyMs,
                ),
            )
        }
    }

    private fun processIncomingZaloBlocking(
        appContext: Context,
        message: IncomingMessage,
        isGroupSummary: Boolean,
        receivedElapsedMs: Long,
    ) {
        var repository: SmsAnalysisRepository? = null
        var persistedEntity: AnalyzedSmsEntity? = null
        try {
            val localLatencyMs = maxOf(0L, SystemClock.elapsedRealtime() - receivedElapsedMs)
            val repo = SmsAnalysisRepository.getInstance(appContext)
            repository = repo
            val activeAccountKey = repo.getActiveAccountKey()
            if (activeAccountKey == null) {
                logSkip(appContext, message, "no_active_account", localLatencyMs)
                return
            }

            val settings = repo.loadSettings(activeAccountKey)
            val zaloConfig = WatcherConfig(
                enabled = settings.zaloEnabled,
                apiBaseUrl = WatcherStore.resolveApiBaseUrl(appContext),
                smsPrefixes = emptyList(),
                zaloWhitelist = settings.zaloWhitelist,
            )
            val decision = MessageFilter.evaluate(
                message = message,
                config = zaloConfig,
                dedupCache = WatcherStore.dedupCache,
                isGroupSummary = isGroupSummary,
                nowMs = message.receivedAtMs,
            )

            when (decision) {
                is FilterDecision.Skip -> {
                    logSkip(appContext, message, decision.reason, localLatencyMs)
                }

                is FilterDecision.Accept -> {
                    val nowMs = System.currentTimeMillis()
                    val rawSender = message.sender.trim().ifEmpty { "Zalo" }
                    val normalizedSender = MessageFilter.normalizeSender(rawSender)
                        .ifEmpty { "ZALO" }
                    val dedupKey = "${MessageChannelSource.ZALO.name}|${message.sender.trim().lowercase(Locale.ROOT)}|${MessageFilter.normalizeBody(message.body)}"
                    val initialEntity = AnalyzedSmsEntity(
                        accountKey = activeAccountKey,
                        id = UUID.randomUUID().toString(),
                        canonicalSender = "ZALO:$normalizedSender",
                        rawSender = rawSender,
                        source = AnalyzedSmsEntity.SOURCE_ZALO,
                        body = message.body.trim(),
                        receivedAtMs = message.receivedAtMs,
                        status = AnalyzedSmsEntity.STATUS_ANALYZING,
                        localLatencyMs = localLatencyMs,
                        updatedAtMs = nowMs,
                    )
                    if (!repo.upsertAnalyzedSms(initialEntity)) {
                        WatcherStore.dedupCache.remove(dedupKey)
                        return
                    }
                    persistedEntity = initialEntity
                    activeRecordIds.add(initialEntity.id)
                    Log.i(
                        TAG,
                        "DISPATCH source=ZALO sender=$rawSender id=${initialEntity.id} reason=${decision.reason} local_latency_ms=$localLatencyMs",
                    )
                    val token = resolveAuthToken(appContext, activeAccountKey)
                    if (token.isNullOrBlank()) {
                        val failed = initialEntity.copy(
                            status = AnalyzedSmsEntity.STATUS_FAILED,
                            errorType = AnalyzedSmsEntity.ERROR_TYPE_ANALYSIS,
                            errorMessage = "Phiên đăng nhập chưa sẵn sàng hoặc đã hết hạn. Vui lòng đăng nhập lại rồi thử lại.",
                            updatedAtMs = System.currentTimeMillis(),
                        )
                        repo.updateMessageIfPresent(failed)
                        WatcherStore.appendLog(
                            appContext,
                            WatcherLogEntry(
                                timestampMs = initialEntity.receivedAtMs,
                                source = initialEntity.source,
                                sender = initialEntity.rawSender,
                                bodyPreview = initialEntity.body,
                                action = "ERROR",
                                verdict = "ERROR",
                                detail = "Lỗi phân tích: ${failed.errorMessage}",
                                localLatencyMs = initialEntity.localLatencyMs,
                            ),
                        )
                        return
                    }
                    val data = callAuthenticatedScamCheckApi(
                        context = appContext,
                        accessToken = token,
                        content = "[ZALO - ${message.sender}] ${message.body}",
                    )
                    val completed = applyScamCheckResponse(
                        entity = initialEntity,
                        data = data,
                        nowMs = System.currentTimeMillis(),
                    )
                    val updated = repo.updateMessageIfPresent(completed)
                    if (!updated) {
                        if (repo.getMessageById(initialEntity.id, initialEntity.accountKey) != null) {
                            repo.updateMessageIfPresent(
                                initialEntity.copy(
                                    status = AnalyzedSmsEntity.STATUS_FAILED,
                                    errorType = AnalyzedSmsEntity.ERROR_TYPE_ANALYSIS,
                                    errorMessage = "Không thể lưu kết quả phân tích. Vui lòng thử lại.",
                                    updatedAtMs = System.currentTimeMillis(),
                                ),
                            )
                        }
                        return
                    }
                    WatcherStore.appendLog(
                        appContext,
                        WatcherLogEntry(
                            timestampMs = completed.receivedAtMs,
                            source = completed.source,
                            sender = completed.rawSender,
                            bodyPreview = completed.body,
                            action = "ANALYZED",
                            verdict = completed.verdict,
                            detail = completed.summary.ifBlank { "Đã kiểm tra tin nhắn." },
                            localLatencyMs = completed.localLatencyMs,
                        ),
                    )
                    Log.i(
                        TAG,
                        "VERDICT source=ZALO sender=${completed.rawSender} id=${completed.id} verdict=${completed.verdict} local_latency_ms=${completed.localLatencyMs}",
                    )
                    val latestSettings = repo.loadSettings(completed.accountKey)
                    val interval = SmsNotificationInterval.fromMinutes(latestSettings.notificationIntervalMinutes)
                    if (
                        !interval.isDigest &&
                        repo.getActiveAccountKey() == completed.accountKey &&
                        (MessageFilter.isHighRiskVerdict(completed.verdict) ||
                            MessageFilter.isSafeVerdict(completed.verdict))
                    ) {
                        val fallbackSummary = if (MessageFilter.isSafeVerdict(completed.verdict)) {
                            "Chưa phát hiện dấu hiệu lừa đảo."
                        } else {
                            "Phát hiện tin nhắn có dấu hiệu lừa đảo."
                        }
                        ScamShieldNotificationPublisher.postWatcherAlert(
                            context = appContext,
                            sourceName = MessageChannelSource.ZALO.name,
                            sender = completed.rawSender,
                            verdict = completed.verdict,
                            summary = completed.summary.ifBlank { fallbackSummary },
                            body = completed.body,
                            recordId = completed.id,
                            canonicalSender = completed.canonicalSender,
                            autoUnwatched = false,
                            accountKey = completed.accountKey,
                        )
                    }
                }
            }
        } catch (error: Exception) {
            val localLatencyMs = maxOf(0L, SystemClock.elapsedRealtime() - receivedElapsedMs)
            val classified = AnalysisTransportRetry.classify(error)
            val entity = persistedEntity
            val repo = repository
            if (entity != null && repo != null) {
                val failed = entity.copy(
                    status = AnalyzedSmsEntity.STATUS_FAILED,
                    errorType = classified.kind.wireValue,
                    errorMessage = classified.userMessage,
                    updatedAtMs = System.currentTimeMillis(),
                )
                repo.updateMessageIfPresent(failed)
            }
            val detail = formatFailureDetail(classified)
            Log.e(
                TAG,
                "ERROR source=${message.source} sender=${message.sender} kind=${classified.kind.wireValue}: ${error.message}",
                error,
            )
            WatcherStore.appendLog(
                appContext,
                WatcherLogEntry(
                    timestampMs = message.receivedAtMs,
                    source = message.source.name,
                    sender = message.sender,
                    bodyPreview = message.body,
                    action = "ERROR",
                    verdict = "ERROR",
                    detail = detail,
                    localLatencyMs = localLatencyMs,
                ),
            )
        } finally {
            persistedEntity?.let { activeRecordIds.remove(it.id) }
        }
    }

    private fun logSkip(
        appContext: Context,
        message: IncomingMessage,
        reason: String,
        localLatencyMs: Long,
    ) {
        Log.i(
            TAG,
            "SKIP source=${message.source} sender=${message.sender} reason=$reason local_latency_ms=$localLatencyMs",
        )
        WatcherStore.appendLog(
            appContext,
            WatcherLogEntry(
                timestampMs = message.receivedAtMs,
                source = message.source.name,
                sender = message.sender,
                bodyPreview = message.body,
                action = "SKIPPED",
                verdict = null,
                detail = reason,
                localLatencyMs = localLatencyMs,
            ),
        )
    }

    internal fun resolveAuthToken(context: Context, expectedAccountKey: String?): String? {
        return WatcherStore.readAuthTokenForAccount(context, expectedAccountKey)
    }

    internal fun applyScamCheckResponse(
        entity: AnalyzedSmsEntity,
        data: JSONObject,
        nowMs: Long = System.currentTimeMillis(),
    ): AnalyzedSmsEntity {
        val aiDetails = if (data.has("aiDetails") && !data.isNull("aiDetails")) data.optJSONObject("aiDetails") else null
        val aiVerdict = aiDetails?.let {
            if (it.has("verdict") && !it.isNull("verdict")) it.optJSONObject("verdict") else null
        }
        val decidedByStage = data.optNonNullString("decidedByStage")
        val verdict = resolveVerdict(data, aiVerdict, decidedByStage)
        val scamType = aiVerdict?.optNonNullString("scamType").orEmpty()
            .ifBlank { data.optNonNullString("categoryCode") }
        val riskScore = resolveRiskScore(data, aiVerdict, verdict)
        val summary = aiVerdict?.optNonNullString("summary").orEmpty()
            .ifBlank { data.optNonNullString("explanation") }
        val safetyGuidance = data.optNonNullString("safetyGuidance")
        val checkId = if (data.has("checkId") && !data.isNull("checkId")) {
            data.opt("checkId")?.toString()?.trim().orEmpty()
        } else {
            ""
        }
        val reasonsJson = if (data.has("reasons") && !data.isNull("reasons")) {
            data.optJSONArray("reasons")?.toString().orEmpty()
        } else {
            ""
        }
        val aiDetailsJson = aiDetails?.toString().orEmpty()
        val tierFromAi = if (aiDetails != null && aiDetails.has("tierExecuted") && !aiDetails.isNull("tierExecuted")) {
            aiDetails.optInt("tierExecuted", 0)
        } else {
            0
        }
        val tierExecuted = if (tierFromAi > 0) tierFromAi else inferTierFromStage(decidedByStage)

        return entity.copy(
            status = AnalyzedSmsEntity.STATUS_COMPLETED,
            verdict = verdict,
            riskScore = riskScore,
            tierExecuted = tierExecuted,
            scamType = scamType,
            summary = summary,
            safetyGuidance = safetyGuidance,
            decidedByStage = decidedByStage,
            checkId = checkId,
            reasonsJson = reasonsJson,
            aiDetailsJson = aiDetailsJson,
            errorType = "",
            errorMessage = "",
            updatedAtMs = nowMs,
        )
    }

    private fun resolveVerdict(
        data: JSONObject,
        aiVerdict: JSONObject?,
        decidedByStage: String,
    ): String {
        val deterministicStage = decidedByStage.equals("BLACKLIST", ignoreCase = true) ||
            decidedByStage.equals("WHITELIST", ignoreCase = true)
        return if (deterministicStage) {
            data.optNonNullString("verdict")
                .ifBlank { aiVerdict?.optNonNullString("riskLevel").orEmpty() }
                .ifBlank { "UNKNOWN" }
        } else {
            aiVerdict?.optNonNullString("riskLevel").orEmpty()
                .ifBlank { data.optNonNullString("verdict") }
                .ifBlank { "UNKNOWN" }
        }
    }

    private fun resolveRiskScore(
        data: JSONObject,
        aiVerdict: JSONObject?,
        verdict: String,
    ): Double {
        if (verdict.equals("UNKNOWN", ignoreCase = true)) {
            return 0.0
        }
        val aiRiskScore = aiVerdict?.optNonNullDoubleOrNull("riskScore")
        if (aiRiskScore != null) return aiRiskScore
        val topRiskScore = data.optNonNullDoubleOrNull("riskScore")
        if (topRiskScore != null) return topRiskScore
        val confidence = aiVerdict?.optNonNullDoubleOrNull("confidence")
            ?: data.optNonNullDoubleOrNull("confidence")
        if (confidence != null) {
            return if (confidence in 0.0..1.0) confidence * 100.0 else confidence
        }
        return 0.0
    }

    private fun inferTierFromStage(stage: String): Int {
        val upper = stage.trim().uppercase(Locale.ROOT)
        return when {
            upper.contains("TIER_2") || upper.contains("TIER2") || upper.contains("COUNCIL") -> 2
            upper.contains("TIER_1") || upper.contains("TIER1") || upper.startsWith("AI") -> 1
            else -> 0
        }
    }

    private fun callAuthenticatedScamCheckApi(
        context: Context,
        accessToken: String,
        content: String,
    ): JSONObject {
        val base = WatcherStore.resolveApiBaseUrl(context).trim().trimEnd('/')
        if (!isDebuggable(context) && !base.lowercase(Locale.ROOT).startsWith("https://")) {
            throw IllegalStateException("Phiên bản phát hành yêu cầu kết nối HTTPS an toàn.")
        }

        val payload = JSONObject().apply {
            put("inputType", "MESSAGE")
            put("mobileAnalysis", true)
            put("content", content)
        }
        val response = postAuthenticatedScamCheckJson(
            urlString = "$base/scam-checks",
            body = payload,
            bearerToken = accessToken,
            timeoutMs = SCAM_CHECK_TIMEOUT_MS,
        )
        return response.optJSONObject("data")
            ?: throw IllegalStateException("Máy chủ trả về dữ liệu phân tích không hợp lệ.")
    }

    internal fun executeWithGuestSessionRetry(
        readStoredToken: () -> String?,
        writeStoredToken: (String) -> Unit,
        restoreSession: () -> String,
        sendWithToken: (String) -> JSONObject,
    ): JSONObject {
        val stored = readStoredToken()?.trim().orEmpty()
        val hadStoredToken = stored.isNotEmpty()
        var token = if (hadStoredToken) {
            stored
        } else {
            val restored = restoreSession()
            writeStoredToken(restored)
            restored
        }

        return try {
            sendWithToken(token)
        } catch (error: HttpStatusException) {
            if (error.statusCode != 401 || !hadStoredToken) {
                throw error
            }
            val refreshed = restoreSession()
            writeStoredToken(refreshed)
            token = refreshed
            sendWithToken(token)
        }
    }

    private fun isDebuggable(context: Context): Boolean {
        return try {
            (context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
        } catch (_: Exception) {
            false
        }
    }

    internal fun formatFailureDetail(error: Throwable): String {
        return formatFailureDetail(AnalysisTransportRetry.classify(error))
    }

    private fun formatFailureDetail(classified: ClassifiedAnalysisError): String {
        val prefix = if (classified.kind == AnalysisFailureKind.NETWORK) {
            "Lỗi đường truyền"
        } else {
            "Lỗi phân tích"
        }
        return "$prefix: ${classified.userMessage}"
    }

    internal fun postAuthenticatedScamCheckJson(
        urlString: String,
        body: JSONObject,
        bearerToken: String,
        timeoutMs: Int,
    ): JSONObject {
        return try {
            postJson(
                urlString = urlString,
                body = body,
                token = null,
                authorizationBearer = bearerToken,
                timeoutMs = timeoutMs,
                attemptIndex = 0,
            )
        } catch (error: Throwable) {
            if (error is InterruptedException) {
                Thread.currentThread().interrupt()
                throw error
            }
            val classified = AnalysisTransportRetry.classify(error, retried = false)
            throw ClassifiedAnalysisException(classified, error)
        }
    }

    internal fun postScamCheckJson(
        urlString: String,
        body: JSONObject,
        token: String?,
        timeoutMs: Int,
    ): JSONObject {
        return try {
            postJson(
                urlString = urlString,
                body = body,
                token = token,
                authorizationBearer = null,
                timeoutMs = timeoutMs,
                attemptIndex = 0,
            )
        } catch (error: Throwable) {
            if (error is InterruptedException) {
                Thread.currentThread().interrupt()
                throw error
            }
            val classified = AnalysisTransportRetry.classify(error, retried = false)
            val httpCause = error as? AnalysisHttpException
            if (httpCause?.statusCode == 401) {
                throw HttpStatusException(401, classified.userMessage)
            }
            throw ClassifiedAnalysisException(classified, error)
        }
    }

    internal fun postJsonWithTransportRetry(
        urlString: String,
        body: JSONObject,
        token: String?,
        timeoutMs: Int,
        retryDelayMs: Long = AnalysisTransportRetry.DEFAULT_RETRY_DELAY_MS,
        onRetryScheduled: (nextAttemptIndex: Int, classified: ClassifiedAnalysisError, cause: Throwable) -> Unit = { _, _, _ -> },
    ): JSONObject {
        return try {
            AnalysisTransportRetry.executeWithSingleRetry(
                retryDelayMs = retryDelayMs,
                onRetryScheduled = onRetryScheduled,
            ) { attemptIndex ->
                postJson(
                    urlString = urlString,
                    body = body,
                    token = token,
                    authorizationBearer = null,
                    timeoutMs = timeoutMs,
                    attemptIndex = attemptIndex,
                )
            }
        } catch (error: ClassifiedAnalysisException) {
            val httpCause = error.cause as? AnalysisHttpException
            if (httpCause?.statusCode == 401) {
                throw HttpStatusException(401, error.classified.userMessage)
            }
            throw error
        }
    }

    private fun postJson(
        urlString: String,
        body: JSONObject,
        token: String?,
        authorizationBearer: String? = null,
        timeoutMs: Int,
        attemptIndex: Int = 0,
    ): JSONObject {
        val payloadBytes = body.toString().toByteArray(Charsets.UTF_8)
        val connection = (URL(urlString).openConnection() as HttpURLConnection).apply {
            requestMethod = "POST"
            connectTimeout = 10_000
            readTimeout = timeoutMs
            doOutput = true
            setFixedLengthStreamingMode(payloadBytes.size)
            setRequestProperty("Accept", "application/json")
            setRequestProperty("Content-Type", "application/json")
            setRequestProperty("ngrok-skip-browser-warning", "true")
            if (!authorizationBearer.isNullOrBlank()) {
                setRequestProperty("Authorization", "Bearer $authorizationBearer")
            } else if (!token.isNullOrBlank()) {
                setRequestProperty("X-Guest-Session", token)
            }
            if (attemptIndex > 0) {
                setRequestProperty("Connection", "close")
            }
        }
        try {
            connection.outputStream.use { out ->
                out.write(payloadBytes)
                out.flush()
            }
            val code = connection.responseCode
            val stream = if (code in 200..299) connection.inputStream else connection.errorStream
            val text = stream?.let {
                BufferedReader(InputStreamReader(it, Charsets.UTF_8)).use { reader -> reader.readText() }
            } ?: ""
            if (code !in 200..299) {
                val (isBackendJsonError, serverMessage) = AnalysisTransportRetry.parseBackendJsonError(text)
                throw AnalysisHttpException(
                    statusCode = code,
                    serverMessage = serverMessage,
                    isBackendJsonError = isBackendJsonError,
                )
            }
            return JSONObject(text)
        } finally {
            connection.disconnect()
        }
    }

    private fun JSONObject.optNonNullString(key: String, fallback: String = ""): String {
        return if (!has(key) || isNull(key)) fallback else optString(key, fallback).trim()
    }

    private fun JSONObject.optNonNullDoubleOrNull(key: String): Double? {
        if (!has(key) || isNull(key)) return null
        val value = optDouble(key, Double.NaN)
        return if (value.isFinite()) value else null
    }
}
