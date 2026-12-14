package com.scamshield.scamshield_mobile.watcher

import android.content.Context
import androidx.work.Worker
import androidx.work.WorkerParameters
import com.scamshield.scamshield_mobile.notifications.ScamShieldNotificationPublisher

class SmsDigestWorker(
    appContext: Context,
    params: WorkerParameters,
) : Worker(appContext, params) {

    override fun doWork(): Result {
        runDigestBlocking(
            appContext = applicationContext,
            repository = SmsAnalysisRepository.getInstance(applicationContext),
        )
        return Result.success()
    }

    companion object {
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
            val activeAccountKey = repository.getActiveAccountKey() ?: return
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
            val completed = repository.getCompletedMessagesSince(sinceMs, activeAccountKey)
            repository.updateLastDigestAtMs(nowMs, activeAccountKey)
            if (completed.isEmpty()) {
                return
            }
            val scamCount = completed.count { MessageFilter.isHighRiskVerdict(it.verdict) }
            val safeCount = completed.count { MessageFilter.isSafeVerdict(it.verdict) }
            postDigest(appContext, interval, completed.size, scamCount, safeCount)
        }
    }
}
