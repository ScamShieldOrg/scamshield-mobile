package com.scamshield.scamshield_mobile.voip

import android.content.Context
import androidx.work.Data
import androidx.work.OneTimeWorkRequest
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.Worker
import androidx.work.WorkerParameters
import java.util.concurrent.TimeUnit

class PostCallScanWorker(
    appContext: Context,
    params: WorkerParameters,
) : Worker(appContext, params) {

    override fun doWork(): Result {
        val callNumber = inputData.getString(KEY_CALL_NUMBER) ?: "Unknown"
        val direction = inputData.getString(KEY_DIRECTION) ?: AnalyzedCallRecord.DIRECTION_INCOMING
        val callStartMs = inputData.getLong(KEY_CALL_START_MS, 0L)
        val callEndMs = inputData.getLong(KEY_CALL_END_MS, 0L)
        val durationSec = inputData.getLong(KEY_DURATION_SEC, 0L)
        val delayMs = inputData.getLong(KEY_DELAY_BEFORE_SCAN_MS, 0L)

        val trigger = if (callEndMs > 0L) {
            EndedCallTrigger(
                callNumber = callNumber,
                direction = direction,
                callStartMs = callStartMs,
                callEndMs = callEndMs,
                durationSec = durationSec,
            )
        } else {
            null
        }

        PostCallAnalysisClient.scanAndAnalyzeBlocking(
            appContext = applicationContext,
            trigger = trigger,
            delayBeforeScanMs = delayMs,
        )
        return Result.success()
    }

    companion object {
        private const val KEY_CALL_NUMBER = "call_number"
        private const val KEY_DIRECTION = "direction"
        private const val KEY_CALL_START_MS = "call_start_ms"
        private const val KEY_CALL_END_MS = "call_end_ms"
        private const val KEY_DURATION_SEC = "duration_sec"
        private const val KEY_DELAY_BEFORE_SCAN_MS = "delay_before_scan_ms"

        fun buildRequest(
            trigger: EndedCallTrigger,
            initialDelayMs: Long = 2_000L,
        ): OneTimeWorkRequest {
            val input = Data.Builder()
                .putString(KEY_CALL_NUMBER, trigger.callNumber)
                .putString(KEY_DIRECTION, trigger.direction)
                .putLong(KEY_CALL_START_MS, trigger.callStartMs)
                .putLong(KEY_CALL_END_MS, trigger.callEndMs)
                .putLong(KEY_DURATION_SEC, trigger.durationSec)
                .putLong(KEY_DELAY_BEFORE_SCAN_MS, 0L)
                .build()
            return OneTimeWorkRequestBuilder<PostCallScanWorker>()
                .setInputData(input)
                .setInitialDelay(maxOf(0L, initialDelayMs), TimeUnit.MILLISECONDS)
                .addTag("scamshield_postcall_scan")
                .build()
        }
    }
}
