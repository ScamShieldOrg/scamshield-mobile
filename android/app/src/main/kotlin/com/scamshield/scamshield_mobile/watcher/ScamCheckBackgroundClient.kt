package com.scamshield.scamshield_mobile.watcher

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.os.Build
import android.os.SystemClock
import android.util.Log
import androidx.core.app.NotificationCompat
import com.scamshield.scamshield_mobile.MainActivity
import com.scamshield.scamshield_mobile.R
import org.json.JSONObject
import java.io.BufferedReader
import java.io.InputStreamReader
import java.io.OutputStreamWriter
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
    private const val CHANNEL_ID = "scamshield_watcher_alerts"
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
                        showAlertNotification(appContext, message, result.verdict, result.summary)
                    }
                }
            }
        } catch (error: Exception) {
            val localLatencyMs = maxOf(0L, SystemClock.elapsedRealtime() - receivedElapsedMs)
            Log.e(TAG, "ERROR source=${message.source} sender=${message.sender}: ${error.message}", error)
            WatcherStore.appendLog(
                appContext,
                WatcherLogEntry(
                    timestampMs = message.receivedAtMs,
                    source = message.source.name,
                    sender = message.sender,
                    bodyPreview = message.body,
                    action = "ERROR",
                    verdict = "ERROR",
                    detail = error.message ?: "Network error",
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
            throw IllegalStateException("Release builds require HTTPS for watcher API requests.")
        }

        val payload = JSONObject().apply {
            put("inputType", "MESSAGE")
            put("content", "[${message.source.name} - ${message.sender}] ${message.body}")
        }
        val response = executeWithGuestSessionRetry(
            readStoredToken = { WatcherStore.readGuestToken(context) },
            writeStoredToken = { WatcherStore.writeGuestToken(context, it) },
            restoreSession = { restoreGuestSession(base) },
            sendWithToken = { token -> postJson("$base/scam-checks", payload, token, timeoutMs = 90_000) },
        )
        val data = response.optJSONObject("data")
            ?: throw IllegalStateException("Missing data in /scam-checks response")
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
        val response = postJson("$base/guest/sessions", payload, token = null, timeoutMs = 15_000)
        val token = response.optJSONObject("data")?.optString("sessionToken")
        if (token.isNullOrBlank()) {
            throw IllegalStateException("Guest session token missing")
        }
        return token
    }

    private fun postJson(
        urlString: String,
        body: JSONObject,
        token: String?,
        timeoutMs: Int,
    ): JSONObject {
        val connection = (URL(urlString).openConnection() as HttpURLConnection).apply {
            requestMethod = "POST"
            connectTimeout = 10_000
            readTimeout = timeoutMs
            doOutput = true
            setRequestProperty("Accept", "application/json")
            setRequestProperty("Content-Type", "application/json")
            if (!token.isNullOrBlank()) {
                setRequestProperty("X-Guest-Session", token)
            }
        }
        try {
            OutputStreamWriter(connection.outputStream, Charsets.UTF_8).use { writer ->
                writer.write(body.toString())
            }
            val code = connection.responseCode
            val stream = if (code in 200..299) connection.inputStream else connection.errorStream
            val text = stream?.let {
                BufferedReader(InputStreamReader(it, Charsets.UTF_8)).use { reader -> reader.readText() }
            } ?: ""
            if (code !in 200..299) {
                throw HttpStatusException(code, "HTTP $code: $text")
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

    private fun showAlertNotification(
        context: Context,
        message: IncomingMessage,
        verdict: String,
        summary: String,
    ) {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "ScamShield Canh bao tin nhan",
                NotificationManager.IMPORTANCE_HIGH,
            ).apply {
                description = "Canh bao SMS va Zalo nghi ngo lua dao"
            }
            manager.createNotificationChannel(channel)
        }

        val launchIntent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pendingIntent = PendingIntent.getActivity(
            context,
            0,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val notification = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_scamshield)
            .setColor(0xFFBA1A1A.toInt())
            .setContentTitle("Cảnh báo ${message.source.name}: $verdict")
            .setContentText("${message.sender}: $summary")
            .setStyle(NotificationCompat.BigTextStyle().bigText("${message.sender}\n$summary\n\nNội dung: ${message.body}"))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .setContentIntent(pendingIntent)
            .build()

        manager.notify((System.currentTimeMillis() % Int.MAX_VALUE).toInt(), notification)
    }
}
