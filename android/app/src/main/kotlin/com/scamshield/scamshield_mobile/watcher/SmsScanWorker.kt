package com.scamshield.scamshield_mobile.watcher

import android.content.Context
import android.os.SystemClock
import androidx.work.Data
import androidx.work.OneTimeWorkRequest
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.Worker
import androidx.work.WorkerParameters

class SmsScanWorker(
    appContext: Context,
    params: WorkerParameters,
) : Worker(appContext, params) {

    override fun doWork(): Result {
        val sourceName = inputData.getString(KEY_SOURCE) ?: MessageChannelSource.SMS.name
        val source = try {
            MessageChannelSource.valueOf(sourceName)
        } catch (_: IllegalArgumentException) {
            MessageChannelSource.SMS
        }
        val sender = inputData.getString(KEY_SENDER) ?: "UNKNOWN"
        val body = inputData.getString(KEY_BODY) ?: ""
        val receivedAtMs = inputData.getLong(KEY_RECEIVED_AT_MS, System.currentTimeMillis())
        val isGroupSummary = inputData.getBoolean(KEY_IS_GROUP_SUMMARY, false)
        val receivedElapsedMs = inputData.getLong(KEY_RECEIVED_ELAPSED_MS, SystemClock.elapsedRealtime())

        ScamCheckBackgroundClient.processIncomingBlocking(
            appContext = applicationContext,
            message = IncomingMessage(
                source = source,
                sender = sender,
                body = body,
                receivedAtMs = receivedAtMs,
            ),
            isGroupSummary = isGroupSummary,
            receivedElapsedMs = receivedElapsedMs,
        )
        return Result.success()
    }

    companion object {
        private const val KEY_SOURCE = "source"
        private const val KEY_SENDER = "sender"
        private const val KEY_BODY = "body"
        private const val KEY_RECEIVED_AT_MS = "received_at_ms"
        private const val KEY_IS_GROUP_SUMMARY = "is_group_summary"
        private const val KEY_RECEIVED_ELAPSED_MS = "received_elapsed_ms"
        private const val MAX_WORK_DATA_BODY_BYTES = 6_000
        private const val MAX_WORK_DATA_SENDER_BYTES = 256

        internal fun truncateUtf8(value: String, maxBytes: Int): String {
            if (maxBytes <= 0 || value.isEmpty()) return ""
            val rawBytes = value.toByteArray(Charsets.UTF_8)
            if (rawBytes.size <= maxBytes) return value

            val out = StringBuilder()
            var usedBytes = 0
            var index = 0
            while (index < value.length) {
                val cp = value.codePointAt(index)
                val charCount = Character.charCount(cp)
                val cpBytes = when {
                    cp <= 0x7F -> 1
                    cp <= 0x7FF -> 2
                    cp <= 0xFFFF -> 3
                    else -> 4
                }
                if (usedBytes + cpBytes > maxBytes) break
                out.appendCodePoint(cp)
                usedBytes += cpBytes
                index += charCount
            }
            return out.toString()
        }

        fun buildRequest(
            message: IncomingMessage,
            isGroupSummary: Boolean,
            receivedElapsedMs: Long,
        ): OneTimeWorkRequest {
            val input = Data.Builder()
                .putString(KEY_SOURCE, message.source.name)
                .putString(KEY_SENDER, truncateUtf8(message.sender, MAX_WORK_DATA_SENDER_BYTES))
                .putString(KEY_BODY, truncateUtf8(message.body, MAX_WORK_DATA_BODY_BYTES))
                .putLong(KEY_RECEIVED_AT_MS, message.receivedAtMs)
                .putBoolean(KEY_IS_GROUP_SUMMARY, isGroupSummary)
                .putLong(KEY_RECEIVED_ELAPSED_MS, receivedElapsedMs)
                .build()
            return OneTimeWorkRequestBuilder<SmsScanWorker>()
                .setInputData(input)
                .addTag("scamshield_sms_scan")
                .build()
        }
    }
}
