package com.scamshield.scamshield_mobile.voip

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.SystemClock
import android.util.Log
import androidx.core.app.NotificationCompat
import com.scamshield.scamshield_mobile.MainActivity
import org.json.JSONObject
import java.io.BufferedReader
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.InputStreamReader
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors

object PostCallAnalysisClient {
    private const val TAG = "ScamShieldPostCall"
    private const val CHANNEL_ID = "scamshield_postcall_alerts"
    private const val MAX_UPLOAD_BYTES = 15 * 1024 * 1024
    private val executor = Executors.newSingleThreadExecutor()

    fun scanAndAnalyzeAsync(
        context: Context,
        trigger: EndedCallTrigger?,
        delayBeforeScanMs: Long = 3_000L,
        onComplete: (() -> Unit)? = null,
    ) {
        val appContext = context.applicationContext
        executor.execute {
            try {
                val config = PostCallConfigStore.load(appContext)
                if (trigger != null && !config.autoSyncEnabled) {
                    Log.i(TAG, "SKIP_AUTO_SYNC disabled")
                    return@execute
                }
                if (delayBeforeScanMs > 0L) {
                    Thread.sleep(delayBeforeScanMs)
                }

                val scanStartElapsed = SystemClock.elapsedRealtime()
                val (sourceMode, candidates) = RecordingFolderScanner.resolveCandidates(
                    appContext,
                    config.recordingTreeUri,
                )
                val processed = CallTranscriptStore.loadProcessedKeys(appContext)
                val match = RecordingFolderScanner.selectMatchingRecording(
                    candidates = candidates,
                    processedKeys = processed,
                    callStartMs = trigger?.callStartMs,
                    callEndMs = trigger?.callEndMs,
                    callNumber = trigger?.callNumber,
                    requireCallPath = (sourceMode == "MEDIA_STORE"),
                )
                val scanLatencyMs = maxOf(0L, SystemClock.elapsedRealtime() - scanStartElapsed)

                if (match == null) {
                    val msg = "Không tìm thấy file ghi âm mới (nguồn $sourceMode, ${candidates.size} audio, scan=${scanLatencyMs}ms)."
                    PostCallConfigStore.updateLastStatus(appContext, msg)
                    Log.i(TAG, "NO_NEW_RECORDING source=$sourceMode candidates=${candidates.size} scan_latency_ms=$scanLatencyMs")
                    return@execute
                }

                val bytes = readRecordingBytes(appContext, match.uriString)
                val prepLatencyMs = maxOf(0L, SystemClock.elapsedRealtime() - scanStartElapsed)
                Log.i(
                    TAG,
                    "UPLOAD_START source=$sourceMode file=${match.displayName} path=${match.relativePath} bytes=${bytes.size} scan_latency_ms=$prepLatencyMs",
                )
                PostCallConfigStore.updateLastStatus(appContext, "Đang dịch & phân tích ${match.displayName} (nguồn $sourceMode)...")

                val callNumber = trigger?.callNumber?.takeIf { it.isNotBlank() && it != "Unknown" }
                    ?: RecordingFolderScanner.extractPhoneFromFilename(match.displayName)
                    ?: "Unknown"
                val durationSec = trigger?.durationSec ?: 0L
                val response = uploadToPipeline(
                    apiBaseUrl = config.apiBaseUrl,
                    audioBytes = bytes,
                    filename = match.displayName,
                    callNumber = callNumber,
                    durationSec = durationSec,
                )

                val evidenceArray = response.optJSONArray("evidence")
                val evidence = ArrayList<String>()
                if (evidenceArray != null) {
                    for (i in 0 until evidenceArray.length()) {
                        val item = evidenceArray.optString(i, "").trim()
                        if (item.isNotEmpty()) evidence.add(item)
                    }
                }

                val entry = CallTranscriptEntry(
                    timestampMs = System.currentTimeMillis(),
                    callNumber = response.optString("call_number", callNumber),
                    filename = response.optString("filename", match.displayName),
                    audioUri = match.uriString,
                    durationSec = response.optLong("duration_sec", durationSec),
                    transcript = response.optString("transcript", ""),
                    verdict = response.optString("verdict", "UNKNOWN"),
                    riskScore = response.optDouble("risk_score", 0.0),
                    tierExecuted = response.optInt("tier_executed", 1),
                    scamType = response.optString("scam_type", ""),
                    summary = response.optString("summary", ""),
                    evidence = evidence,
                    sttLatencyMs = response.optDouble("stt_latency_ms", 0.0),
                    aiLatencyMs = response.optDouble("ai_latency_ms", 0.0),
                )
                CallTranscriptStore.markProcessed(appContext, match.dedupKey())
                CallTranscriptStore.append(appContext, entry)

                val statusMsg = "Đã phân tích ${entry.filename}: ${entry.verdict} (Tier ${entry.tierExecuted}, STT ${entry.sttLatencyMs.toInt()}ms, AI ${entry.aiLatencyMs.toInt()}ms)"
                PostCallConfigStore.updateLastStatus(appContext, statusMsg)
                Log.i(
                    TAG,
                    "ANALYZED file=${entry.filename} verdict=${entry.verdict} tier=${entry.tierExecuted} stt_ms=${entry.sttLatencyMs} ai_ms=${entry.aiLatencyMs} scan_latency_ms=$prepLatencyMs",
                )

                if (entry.verdict.equals("SCAM_RISK", ignoreCase = true)) {
                    showPostCallAlertNotification(appContext, entry)
                }
            } catch (error: Exception) {
                val msg = "Lỗi phân tích ghi âm: ${error.message}"
                PostCallConfigStore.updateLastStatus(appContext, msg)
                Log.e(TAG, "ERROR: ${error.message}", error)
            } finally {
                onComplete?.invoke()
            }
        }
    }

    private fun readRecordingBytes(context: Context, uriString: String): ByteArray {
        val uri = Uri.parse(uriString)
        val inputStream = if (uri.scheme == "file") {
            File(uri.path ?: "").inputStream()
        } else {
            context.contentResolver.openInputStream(uri)
                ?: throw IllegalStateException("Không mở được file ghi âm")
        }
        return inputStream.use { input ->
            val output = ByteArrayOutputStream()
            val buffer = ByteArray(16 * 1024)
            while (true) {
                val read = input.read(buffer)
                if (read < 0) break
                if (output.size() + read > MAX_UPLOAD_BYTES) {
                    throw IllegalStateException("File ghi âm vượt quá 15 MB")
                }
                output.write(buffer, 0, read)
            }
            output.toByteArray()
        }
    }

    private fun uploadToPipeline(
        apiBaseUrl: String,
        audioBytes: ByteArray,
        filename: String,
        callNumber: String,
        durationSec: Long,
    ): JSONObject {
        val url = "${apiBaseUrl.trimEnd('/')}/api/voice/analyze-recording"
        val connection = (URL(url).openConnection() as HttpURLConnection).apply {
            requestMethod = "POST"
            connectTimeout = 10_000
            readTimeout = 90_000
            doOutput = true
            setRequestProperty("Content-Type", "application/octet-stream")
            setRequestProperty("Accept", "application/json")
            setRequestProperty("X-Filename", filename)
            setRequestProperty("X-Call-Number", callNumber)
            setRequestProperty("X-Duration-Sec", durationSec.toString())
        }
        try {
            connection.outputStream.use { out ->
                out.write(audioBytes)
            }
            val code = connection.responseCode
            val stream = if (code in 200..299) connection.inputStream else connection.errorStream
            val body = stream?.let {
                BufferedReader(InputStreamReader(it, Charsets.UTF_8)).use { reader -> reader.readText() }
            } ?: ""
            if (code !in 200..299) {
                throw IllegalStateException("HTTP $code: $body")
            }
            return JSONObject(body)
        } finally {
            connection.disconnect()
        }
    }

    private fun showPostCallAlertNotification(context: Context, entry: CallTranscriptEntry) {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "ScamShield Canh bao sau cuoc goi",
                NotificationManager.IMPORTANCE_HIGH,
            ).apply {
                description = "Canh bao phat hien lua dao tu ban ghi am cuoc goi"
            }
            manager.createNotificationChannel(channel)
        }

        val launchIntent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pendingIntent = PendingIntent.getActivity(
            context,
            4107,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val preview = entry.transcript.take(140)
        val notification = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.stat_sys_warning)
            .setContentTitle("Cảnh báo cuộc gọi lừa đảo: ${entry.callNumber}")
            .setContentText("${entry.verdict} (Tier ${entry.tierExecuted}): ${entry.summary}")
            .setStyle(
                NotificationCompat.BigTextStyle()
                    .bigText("${entry.summary}\nDấu hiệu: ${entry.evidence.joinToString(", ")}\nLời thoại: \"$preview\""),
            )
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .setContentIntent(pendingIntent)
            .build()

        manager.notify((System.currentTimeMillis() % Int.MAX_VALUE).toInt(), notification)
    }
}
