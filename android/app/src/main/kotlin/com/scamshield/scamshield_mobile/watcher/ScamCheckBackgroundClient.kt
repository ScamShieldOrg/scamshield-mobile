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
import org.json.JSONObject
import java.io.BufferedReader
import java.io.InputStreamReader
import java.net.HttpURLConnection
import java.net.URL
import java.util.Locale
import java.util.concurrent.Executors

internal class HttpStatusException(
    val statusCode: Int,
    message: String,
) : IllegalStateException(message)

object ScamCheckBackgroundClient {
    private const val TAG = "ScamShieldWatcher"
    private val executor = Executors.newSingleThreadExecutor()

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

    fun processIncomingBlocking(
        appContext: Context,
        message: IncomingMessage,
        isGroupSummary: Boolean,
        receivedElapsedMs: Long,
    ) {
        try {
            val config = WatcherStore.loadConfig(appContext)
            val decision = MessageFilter.evaluate(
                message = message,
                config = config,
                dedupCache = WatcherStore.dedupCache,
                isGroupSummary = isGroupSummary,
                nowMs = message.receivedAtMs,
            )
            val localLatencyMs = maxOf(0L, SystemClock.elapsedRealtime() - receivedElapsedMs)

            when (decision) {
                is FilterDecision.Skip -> {
                    Log.i(
                        TAG,
                        "SKIP source=${message.source} sender=${message.sender} reason=${decision.reason} local_latency_ms=$localLatencyMs",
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
                            detail = decision.reason,
                            localLatencyMs = localLatencyMs,
                        ),
                    )
                }

                is FilterDecision.Accept -> {
                    Log.i(
                        TAG,
                        "DISPATCH source=${message.source} sender=${message.sender} reason=${decision.reason} local_latency_ms=$localLatencyMs",
                    )
                    val result = callScamCheckApi(appContext, config.apiBaseUrl, message)
                    WatcherStore.appendLog(
                        appContext,
                        WatcherLogEntry(
                            timestampMs = message.receivedAtMs,
                            source = message.source.name,
                            sender = message.sender,
                            bodyPreview = message.body,
                            action = "ANALYZED",
                            verdict = result.verdict,
                            detail = result.summary,
                            localLatencyMs = localLatencyMs,
                        ),
                    )
                    Log.i(
                        TAG,
                        "VERDICT source=${message.source} sender=${message.sender} verdict=${result.verdict} local_latency_ms=$localLatencyMs",
                    )
                    if (isHighRisk(result.verdict)) {
                        ScamShieldNotificationPublisher.postWatcherAlert(
                            context = appContext,
                            sourceName = message.source.name,
                            sender = message.sender,
                            verdict = result.verdict,
                            summary = result.summary,
                            body = message.body,
                        )
                    }
                }
            }
        } catch (error: Exception) {
            val localLatencyMs = maxOf(0L, SystemClock.elapsedRealtime() - receivedElapsedMs)
            val classified = AnalysisTransportRetry.classify(error)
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
        }
    }

    private data class ApiVerdict(val verdict: String, val summary: String)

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

    private fun callScamCheckApi(
        context: Context,
        apiBaseUrl: String,
        message: IncomingMessage,
    ): ApiVerdict {
        val base = apiBaseUrl.trim().trimEnd('/')
        if (!isDebuggable(context) && !base.lowercase(Locale.ROOT).startsWith("https://")) {
            throw IllegalStateException("Phiên bản phát hành yêu cầu kết nối HTTPS an toàn.")
        }

        val payload = JSONObject().apply {
            put("inputType", "MESSAGE")
            put("content", "[${message.source.name} - ${message.sender}] ${message.body}")
        }
        val response = executeWithGuestSessionRetry(
            readStoredToken = { WatcherStore.readGuestToken(context) },
            writeStoredToken = { WatcherStore.writeGuestToken(context, it) },
            restoreSession = { restoreGuestSession(base) },
            sendWithToken = { token ->
                postScamCheckJson(
                    urlString = "$base/scam-checks",
                    body = payload,
                    token = token,
                    timeoutMs = 90_000,
                )
            },
        )
        val data = response.optJSONObject("data")
            ?: throw IllegalStateException("Máy chủ trả về dữ liệu phân tích không hợp lệ.")
        val aiDetails = data.optJSONObject("aiDetails")
        val aiVerdict = aiDetails?.optJSONObject("verdict")
        val verdict = aiVerdict?.optString("riskLevel")?.takeIf { it.isNotBlank() }
            ?: data.optString("verdict").takeIf { it.isNotBlank() }
            ?: "UNKNOWN"
        val summary = aiVerdict?.optString("summary")?.takeIf { it.isNotBlank() }
            ?: data.optString("explanation").takeIf { it.isNotBlank() }
            ?: "Da kiem tra tin nhan."
        return ApiVerdict(verdict = verdict, summary = summary)
    }

    private fun restoreGuestSession(base: String): String {
        val payload = JSONObject().apply { put("sessionToken", JSONObject.NULL) }
        val response = postJsonWithTransportRetry(
            urlString = "$base/guest/sessions",
            body = payload,
            token = null,
            timeoutMs = 15_000,
            onRetryScheduled = { nextAttempt, classified, cause ->
                Log.w(
                    TAG,
                    "RETRY_SCHEDULED attempt=${nextAttempt + 1} path=/guest/sessions kind=${classified.kind.wireValue} cause=${cause.javaClass.simpleName}: ${cause.message}",
                )
            },
        )
        val token = response.optJSONObject("data")?.optString("sessionToken")
        if (token.isNullOrBlank()) {
            throw IllegalStateException("Không thể khởi tạo phiên phân tích khách trên máy chủ.")
        }
        return token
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
            if (!token.isNullOrBlank()) {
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

    private fun isHighRisk(verdict: String): Boolean {
        val normalized = verdict.uppercase()
        return normalized == "SCAM_RISK" || normalized == "HIGH" || normalized == "SCAM" || normalized == "SUSPICIOUS"
    }
}
