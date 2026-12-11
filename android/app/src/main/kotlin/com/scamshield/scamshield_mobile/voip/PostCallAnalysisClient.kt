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
import java.io.InputStream
import java.io.InputStreamReader
import java.net.HttpURLConnection
import java.net.URL
import java.time.Instant
import java.util.UUID
import java.util.concurrent.Executors

object PostCallAnalysisClient {
    private const val TAG = "ScamShieldPostCall"
    private const val CHANNEL_ID = "scamshield_postcall_alerts"
    private const val MAX_UPLOAD_BYTES = 100_000_000L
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

                // Fresh stable clientRecordingId per call; retained across retries for backend idempotency.
                val analyzingRecord = AnalyzedCallRecord(
                    id = recordId,
                    clientRecordingId = UUID.randomUUID().toString(),
                    callNumber = callNumber,
                    direction = direction,
                    answeredAtMs = answeredAtMs,
                    endedAtMs = endedAtMs,
                    durationSec = durationSec,
                    filename = match.displayName,
                    audioUri = match.uriString,
                    status = AnalyzedCallRecord.STATUS_ANALYZING,
                    uploadProgress = 0.05,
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
                    existingTranscript = null,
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
                // Retain exact same clientRecordingId on retry to prevent duplicate S3/PostgreSQL rows.
                val retrying = existing.copy(
                    status = AnalyzedCallRecord.STATUS_ANALYZING,
                    uploadProgress = 0.05,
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
                val existing = AnalyzedCallStore.findById(appContext, recordId) ?: return@execute
                val config = PostCallConfigStore.load(appContext)
                val uploading = existing.copy(
                    status = AnalyzedCallRecord.STATUS_ANALYZING,
                    uploadProgress = 0.05,
                    errorMessage = "",
                    updatedAtMs = System.currentTimeMillis(),
                )
                AnalyzedCallStore.upsert(appContext, uploading)
                analyzeExistingRecord(
                    appContext = appContext,
                    config = config,
                    record = uploading,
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
        config: PostCallConfig,
        record: AnalyzedCallRecord,
        sourceMode: String,
        scanStartElapsed: Long,
        relativePath: String,
        existingTranscript: String?,
    ) {
        try {
            if (config.accessToken.isBlank()) {
                throw IllegalStateException("Cần đăng nhập tài khoản ScamShield để tải lên và phân tích cuộc gọi.")
            }
            val resolvedUri = resolveReadableUri(appContext, record.audioUri, record.filename)
                ?: throw IllegalStateException("Không tìm thấy file ghi âm gốc trên máy.")
            val endpoint = if (existingTranscript != null) {
                PostCallConfigStore.resolveAudioEndpoint(config.apiBaseUrl, "/api/audio/recordings")
            } else {
                PostCallConfigStore.resolveAudioEndpoint(config.apiBaseUrl, "/api/audio/recordings/analyze")
            }
            val prepLatencyMs = maxOf(0L, SystemClock.elapsedRealtime() - scanStartElapsed)
            Log.i(
                TAG,
                "UPLOAD_START source=$sourceMode endpoint=$endpoint clientRecordingId=${record.clientRecordingId} file=${record.filename} path=$relativePath scan_latency_ms=$prepLatencyMs",
            )
            PostCallConfigStore.updateLastStatus(
                appContext,
                "Đang tải lên & phân tích ${record.filename}...",
            )

            var lastReportedPct = 5
            val responseRoot = uploadMultipartToCore(
                context = appContext,
                endpointUrl = endpoint,
                accessToken = config.accessToken,
                audioUri = resolvedUri,
                record = record,
                existingTranscript = existingTranscript,
            ) { progress ->
                val pct = (progress * 90.0).toInt().coerceIn(5, 95)
                if (pct - lastReportedPct >= 15 || pct == 95) {
                    lastReportedPct = pct
                    AnalyzedCallStore.upsert(
                        appContext,
                        record.copy(
                            status = AnalyzedCallRecord.STATUS_ANALYZING,
                            uploadProgress = pct / 100.0,
                            updatedAtMs = System.currentTimeMillis(),
                        ),
                    )
                }
            }

            val data = responseRoot.optJSONObject("data") ?: responseRoot
            val completed = applyCoreResponse(record, data, resolvedUri, existingTranscript)
            AnalyzedCallStore.upsert(appContext, completed)

            val statusMsg = "Đã lưu & phân tích ${completed.filename}: ${completed.verdict} (recordingId=${completed.serverRecordingId})"
            PostCallConfigStore.updateLastStatus(appContext, statusMsg)
            Log.i(
                TAG,
                "ANALYZED recordingId=${completed.serverRecordingId} verdict=${completed.verdict} tier=${completed.tierExecuted} stt_ms=${completed.sttLatencyMs} ai_ms=${completed.aiLatencyMs}",
            )

            if (completed.verdict.equals("SCAM_RISK", ignoreCase = true)) {
                showPostCallAlertNotification(appContext, completed)
            }
        } catch (error: Exception) {
            val message = error.message?.take(220) ?: "Không thể kết nối máy chủ ScamShield."
            val failed = record.copy(
                status = AnalyzedCallRecord.STATUS_FAILED,
                uploadProgress = 0.0,
                errorMessage = message,
                updatedAtMs = System.currentTimeMillis(),
            )
            AnalyzedCallStore.upsert(appContext, failed)
            PostCallConfigStore.updateLastStatus(appContext, "Lỗi phân tích ${record.filename}: $message")
            Log.e(TAG, "ERROR: $message", error)
        }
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
            sttLatencyMs = data.optNonNullDouble("sttLatencyMs", 0.0),
            aiLatencyMs = data.optNonNullDouble("aiLatencyMs", 0.0),
            errorMessage = "",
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
        onProgress: (Double) -> Unit,
    ): JSONObject {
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
                put("callStartedAt", Instant.ofEpochMilli(record.answeredAtMs).toString())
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

        val audioSize = queryAudioSize(context, audioUri)
        if (audioSize > MAX_UPLOAD_BYTES) {
            throw IllegalStateException("File ghi âm vượt quá giới hạn 100 MB (100,000,000 bytes)")
        }

        val connection = (URL(endpointUrl).openConnection() as HttpURLConnection).apply {
            requestMethod = "POST"
            connectTimeout = 15_000
            readTimeout = 120_000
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
        }

        try {
            connection.outputStream.use { out ->
                out.write(preamble)
                openRecordingStream(context, audioUri).use { input ->
                    val buffer = ByteArray(16 * 1024)
                    var uploaded = 0L
                    while (true) {
                        val read = input.read(buffer)
                        if (read < 0) break
                        uploaded += read
                        if (uploaded > MAX_UPLOAD_BYTES) {
                            throw IllegalStateException("File ghi âm vượt quá giới hạn 100 MB (100,000,000 bytes)")
                        }
                        out.write(buffer, 0, read)
                        if (audioSize > 0L) {
                            onProgress(minOf(1.0, uploaded.toDouble() / audioSize.toDouble()))
                        }
                    }
                }
                out.write(closing)
                out.flush()
            }
            onProgress(1.0)

            val code = connection.responseCode
            val stream = if (code in 200..299) connection.inputStream else connection.errorStream
            val body = stream?.let {
                BufferedReader(InputStreamReader(it, Charsets.UTF_8)).use { reader -> reader.readText() }
            } ?: ""

            if (code == 401) {
                throw IllegalStateException("Phiên đăng nhập đã hết hạn. Vui lòng đăng nhập lại.")
            }
            if (code !in 200..299) {
                val serverMessage = try {
                    JSONObject(body).optString("message", "")
                } catch (_: Exception) {
                    ""
                }
                val detail = serverMessage.ifBlank { body.take(180) }
                throw IllegalStateException("HTTP $code: $detail")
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
                ?: throw IllegalStateException("Không mở được file ghi âm")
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
