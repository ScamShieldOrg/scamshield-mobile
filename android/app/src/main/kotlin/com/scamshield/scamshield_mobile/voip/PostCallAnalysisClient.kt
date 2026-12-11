package com.scamshield.scamshield_mobile.voip

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.media.MediaMetadataRetriever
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
                val processed = AnalyzedCallStore.loadProcessedKeys(appContext)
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

                val measuredDurationSec = readAudioDurationSec(appContext, match.uriString)
                val durationSec = when {
                    trigger != null && trigger.durationSec > 0L -> trigger.durationSec
                    measuredDurationSec > 0L -> measuredDurationSec
                    else -> 0L
                }
                val endedAtMs = trigger?.callEndMs
                    ?: match.lastModifiedMs.takeIf { it > 0L }
                    ?: System.currentTimeMillis()
                val answeredAtMs = trigger?.callStartMs
                    ?: maxOf(0L, endedAtMs - durationSec * 1000L)
                val callNumber = trigger?.callNumber?.takeIf { it.isNotBlank() && it != "Unknown" }
                    ?: RecordingFolderScanner.extractPhoneFromFilename(match.displayName)
                    ?: "Unknown"
                val direction = trigger?.direction ?: AnalyzedCallRecord.DIRECTION_INCOMING
                val recordId = match.dedupKey()

                val analyzingRecord = AnalyzedCallRecord(
                    id = recordId,
                    callNumber = callNumber,
                    direction = direction,
                    answeredAtMs = answeredAtMs,
                    endedAtMs = endedAtMs,
                    durationSec = durationSec,
                    filename = match.displayName,
                    audioUri = match.uriString,
                    status = AnalyzedCallRecord.STATUS_ANALYZING,
                    updatedAtMs = System.currentTimeMillis(),
                )
                AnalyzedCallStore.markProcessed(appContext, recordId)
                AnalyzedCallStore.upsert(appContext, analyzingRecord)

                analyzeExistingRecord(
                    appContext = appContext,
                    config = config,
                    record = analyzingRecord,
                    sourceMode = sourceMode,
                    scanStartElapsed = scanStartElapsed,
                    relativePath = match.relativePath,
                )
            } catch (error: Exception) {
                val msg = "Lỗi quét ghi âm: ${error.message}"
                PostCallConfigStore.updateLastStatus(appContext, msg)
                Log.e(TAG, "ERROR: ${error.message}", error)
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
        executor.execute {
            try {
                val existing = AnalyzedCallStore.findById(appContext, recordId) ?: return@execute
                val config = PostCallConfigStore.load(appContext)
                val retrying = existing.copy(
                    status = AnalyzedCallRecord.STATUS_ANALYZING,
                    errorMessage = "",
                    updatedAtMs = System.currentTimeMillis(),
                )
                AnalyzedCallStore.upsert(appContext, retrying)
                analyzeExistingRecord(
                    appContext = appContext,
                    config = config,
                    record = retrying,
                    sourceMode = "RETRY",
                    scanStartElapsed = SystemClock.elapsedRealtime(),
                    relativePath = "",
                )
            } catch (error: Exception) {
                Log.e(TAG, "RETRY_ERROR: ${error.message}", error)
            } finally {
                onComplete?.invoke()
            }
        }
    }

    private fun analyzeExistingRecord(
        appContext: Context,
        config: PostCallConfig,
        record: AnalyzedCallRecord,
        sourceMode: String,
        scanStartElapsed: Long,
        relativePath: String,
    ) {
        try {
            val resolvedUri = resolveReadableUri(appContext, record.audioUri, record.filename)
                ?: throw IllegalStateException("Không tìm thấy file ghi âm gốc trên máy.")
            val bytes = readRecordingBytes(appContext, resolvedUri)
            val prepLatencyMs = maxOf(0L, SystemClock.elapsedRealtime() - scanStartElapsed)
            val normalizedBaseUrl = PostCallConfigStore.normalizeBaseUrl(config.apiBaseUrl)
            Log.i(
                TAG,
                "UPLOAD_START source=$sourceMode url=$normalizedBaseUrl file=${record.filename} path=$relativePath bytes=${bytes.size} scan_latency_ms=$prepLatencyMs",
            )
            PostCallConfigStore.updateLastStatus(
                appContext,
                "Đang phân tích ${record.filename} ($sourceMode)...",
            )

            val response = uploadToPipeline(
                apiBaseUrl = normalizedBaseUrl,
                audioBytes = bytes,
                filename = record.filename,
                callNumber = record.callNumber,
                durationSec = record.durationSec,
            )

            val evidenceArray = response.optJSONArray("evidence")
            val evidence = ArrayList<String>()
            if (evidenceArray != null) {
                for (i in 0 until evidenceArray.length()) {
                    val item = evidenceArray.optString(i, "").trim()
                    if (item.isNotEmpty()) evidence.add(item)
                }
            }

            val completed = record.copy(
                callNumber = response.optString("call_number", record.callNumber).ifBlank { record.callNumber },
                filename = response.optString("filename", record.filename).ifBlank { record.filename },
                audioUri = resolvedUri,
                durationSec = response.optLong("duration_sec", record.durationSec).takeIf { it > 0L } ?: record.durationSec,
                status = AnalyzedCallRecord.STATUS_COMPLETED,
                verdict = response.optString("verdict", "UNKNOWN"),
                riskScore = response.optDouble("risk_score", 0.0),
                tierExecuted = response.optInt("tier_executed", 1),
                scamType = response.optString("scam_type", ""),
                summary = response.optString("summary", ""),
                transcript = response.optString("transcript", ""),
                evidence = evidence,
                sttLatencyMs = response.optDouble("stt_latency_ms", 0.0),
                aiLatencyMs = response.optDouble("ai_latency_ms", 0.0),
                errorMessage = "",
                updatedAtMs = System.currentTimeMillis(),
            )
            AnalyzedCallStore.upsert(appContext, completed)

            val statusMsg = "Đã phân tích ${completed.filename}: ${completed.verdict} (Tier ${completed.tierExecuted}, STT ${completed.sttLatencyMs.toInt()}ms, AI ${completed.aiLatencyMs.toInt()}ms)"
            PostCallConfigStore.updateLastStatus(appContext, statusMsg)
            Log.i(
                TAG,
                "ANALYZED file=${completed.filename} verdict=${completed.verdict} tier=${completed.tierExecuted} stt_ms=${completed.sttLatencyMs} ai_ms=${completed.aiLatencyMs} scan_latency_ms=$prepLatencyMs",
            )

            if (completed.verdict.equals("SCAM_RISK", ignoreCase = true)) {
                showPostCallAlertNotification(appContext, completed)
            }
        } catch (error: Exception) {
            val message = error.message?.take(220) ?: "Không thể kết nối máy chủ phân tích."
            val failed = record.copy(
                status = AnalyzedCallRecord.STATUS_FAILED,
                errorMessage = message,
                updatedAtMs = System.currentTimeMillis(),
            )
            AnalyzedCallStore.upsert(appContext, failed)
            PostCallConfigStore.updateLastStatus(appContext, "Lỗi phân tích ${record.filename}: $message")
            Log.e(TAG, "ERROR: $message", error)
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

    private fun readAudioDurationSec(context: Context, uriString: String): Long {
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
            setRequestProperty("ngrok-skip-browser-warning", "true")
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

    private fun showPostCallAlertNotification(context: Context, entry: AnalyzedCallRecord) {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "ScamShield Cảnh báo cuộc gọi lừa đảo",
                NotificationManager.IMPORTANCE_HIGH,
            ).apply {
                description = "Cảnh báo phát hiện dấu hiệu lừa đảo từ bản ghi âm cuộc gọi"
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
            .setContentText(entry.summary.ifBlank { "Phát hiện dấu hiệu lừa đảo trong cuộc gọi." })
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
