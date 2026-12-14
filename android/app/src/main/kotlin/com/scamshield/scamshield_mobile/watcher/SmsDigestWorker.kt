package com.scamshield.scamshield_mobile.watcher

import android.content.Context
import android.util.Log
import androidx.work.Worker
import androidx.work.WorkerParameters
import com.scamshield.scamshield_mobile.notifications.ScamShieldNotificationPublisher

class SmsDigestWorker(
    appContext: Context,
    params: WorkerParameters,
) : Worker(appContext, params) {

    override fun doWork(): Result {
        return try {
            runDigestBlocking(
                appContext = applicationContext,
                repository = SmsAnalysisRepository.getInstance(applicationContext),
            )
            Result.success()
        } catch (error: Exception) {
            Log.w(TAG, "SMS_DIGEST_WORK_FAILED: ${error.message}")
            if (runAttemptCount < MAX_RETRY_ATTEMPTS) {
                Result.retry()
            } else {
                Result.failure()
            }
        }
    }

    companion object {
        private const val TAG = "ScamShieldSmsDigest"
        private const val MAX_RETRY_ATTEMPTS = 3

        internal fun runDigestBlocking(
            appContext: Context,
            repository: SmsAnalysisRepository,
            nowMs: Long = System.currentTimeMillis(),
            cancelSchedule: (Context) -> Unit = { ctx ->
                SmsDigestScheduler.syncSchedule(ctx, SmsNotificationInterval.ALL.minutes)
            },
            postDigest: (Context, SmsNotificationInterval, Int, Int, Int) -> Unit =
                ScamShieldNotificationPublisher::postSmsDigest,
        ) {
            val activeAccountKey = repository.getActiveAccountKey()
            if (activeAccountKey == null) {
                cancelSchedule(appContext)
                return
            }
            val settings = repository.loadSettings(activeAccountKey)
            val interval = SmsNotificationInterval.fromMinutes(settings.notificationIntervalMinutes)
            if (!interval.isDigest) {
                cancelSchedule(appContext)
                return
            }
            val sinceMs = if (settings.lastDigestAtMs > 0L) {
                settings.lastDigestAtMs
            } else {
                nowMs - interval.minutes.toLong() * 60_000L
            }
            val completed = repository.claimCompletedMessagesForDigest(
                sinceMs = sinceMs,
                untilMs = nowMs,
                accountKey = activeAccountKey,
            ) ?: return
            val notifiable = completed.filter {
                MessageFilter.isHighRiskVerdict(it.verdict) || MessageFilter.isSafeVerdict(it.verdict)
            }
            if (notifiable.isEmpty()) {
                return
            }
            if (repository.getActiveAccountKey() != activeAccountKey) {
                return
            }
            val scamCount = notifiable.count { MessageFilter.isHighRiskVerdict(it.verdict) }
            val safeCount = notifiable.count { MessageFilter.isSafeVerdict(it.verdict) }
            postDigest(appContext, interval, notifiable.size, scamCount, safeCount)
        }
    }
}
