package com.scamshield.scamshield_mobile.watcher

import android.content.Context
import android.util.Log
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import java.util.concurrent.TimeUnit

object SmsDigestScheduler {
    private const val TAG = "ScamShieldSmsDigest"
    const val WORK_NAME = "scamshield_sms_digest"

    fun syncSchedule(
        context: Context,
        intervalMinutes: Int,
        forceReset: Boolean = false,
    ) {
        val interval = SmsNotificationInterval.fromMinutes(intervalMinutes)
        val workManager = try {
            WorkManager.getInstance(context.applicationContext)
        } catch (error: IllegalStateException) {
            Log.w(TAG, "WORK_MANAGER_UNAVAILABLE: ${error.message}")
            return
        }
        if (!interval.isDigest) {
            workManager.cancelUniqueWork(WORK_NAME)
            return
        }
        val request = PeriodicWorkRequestBuilder<SmsDigestWorker>(
            interval.minutes.toLong(),
            TimeUnit.MINUTES,
        )
            .setInitialDelay(interval.minutes.toLong(), TimeUnit.MINUTES)
            .addTag(WORK_NAME)
            .build()
        val policy = if (forceReset) {
            ExistingPeriodicWorkPolicy.CANCEL_AND_REENQUEUE
        } else {
            ExistingPeriodicWorkPolicy.KEEP
        }
        workManager.enqueueUniquePeriodicWork(
            WORK_NAME,
            policy,
            request,
        )
    }

    fun syncScheduleForActiveAccount(
        context: Context,
        forceReset: Boolean = false,
    ) {
        val appContext = context.applicationContext
        val repository = SmsAnalysisRepository.getInstance(appContext)
        val activeKey = repository.getActiveAccountKey()
        if (activeKey == null) {
            syncSchedule(appContext, SmsNotificationInterval.ALL.minutes, forceReset = forceReset)
            return
        }
        val settings = repository.loadSettings(activeKey)
        syncSchedule(appContext, settings.notificationIntervalMinutes, forceReset = forceReset)
    }
}
