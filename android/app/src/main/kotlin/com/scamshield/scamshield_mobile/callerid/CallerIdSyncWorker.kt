package com.scamshield.scamshield_mobile.callerid

import android.content.Context
import android.util.Log
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import com.scamshield.scamshield_mobile.voip.PostCallConfigStore
import java.util.concurrent.TimeUnit

class CallerIdSyncWorker(
    appContext: Context,
    params: WorkerParameters,
) : Worker(appContext, params) {

    override fun doWork(): Result {
        val ctx = applicationContext
        if (!CallerIdDirectoryStore.isEnabled(ctx)) {
            return Result.success()
        }
        val apiBaseUrl = CallerIdDirectoryStore.resolveApiBaseUrl(ctx)
        if (apiBaseUrl.isBlank()) {
            return Result.success()
        }
        val allowCleartext = PostCallConfigStore.isDebuggable(ctx)
        return try {
            val snapshot = directoryFetcher(apiBaseUrl, allowCleartext)
            if (snapshot != null) {
                CallerIdDirectoryStore.saveDirectory(ctx, snapshot)
                Log.i(
                    TAG,
                    "SYNC_OK blacklist=${snapshot.blacklistByCanonical.size} whitelist=${snapshot.whitelistByCanonical.size}",
                )
                Result.success()
            } else {
                Log.w(TAG, "SYNC_EMPTY_OR_FAILED attempt=$runAttemptCount")
                if (runAttemptCount < MAX_RETRY_ATTEMPTS) Result.retry() else Result.failure()
            }
        } catch (error: Exception) {
            Log.w(TAG, "SYNC_ERROR: ${error.message}")
            if (runAttemptCount < MAX_RETRY_ATTEMPTS) Result.retry() else Result.failure()
        }
    }

    companion object {
        private const val TAG = "ScamShieldCallerId"
        const val PERIODIC_WORK_NAME = "scamshield_caller_id_periodic_sync"
        const val IMMEDIATE_WORK_NAME = "scamshield_caller_id_immediate_sync"
        const val MIN_IMMEDIATE_SYNC_INTERVAL_MS = 15L * 60L * 1000L
        private const val SYNC_INTERVAL_HOURS = 6L
        internal const val MAX_RETRY_ATTEMPTS = 3

        @Volatile
        internal var directoryFetcher: (
            apiBaseUrl: String,
            allowCleartext: Boolean,
        ) -> CallerIdDirectorySnapshot? = { apiBaseUrl, allowCleartext ->
            CallerIdDirectoryClient.fetchDirectory(
                apiBaseUrl = apiBaseUrl,
                allowCleartext = allowCleartext,
            )
        }

        internal fun resetForTesting() {
            directoryFetcher = { apiBaseUrl, allowCleartext ->
                CallerIdDirectoryClient.fetchDirectory(
                    apiBaseUrl = apiBaseUrl,
                    allowCleartext = allowCleartext,
                )
            }
        }

        fun schedulePeriodicSync(context: Context) {
            val workManager = resolveWorkManager(context) ?: return
            val constraints = Constraints.Builder()
                .setRequiredNetworkType(NetworkType.CONNECTED)
                .build()
            val request = PeriodicWorkRequestBuilder<CallerIdSyncWorker>(
                SYNC_INTERVAL_HOURS,
                TimeUnit.HOURS,
            )
                .setConstraints(constraints)
                .addTag(PERIODIC_WORK_NAME)
                .build()
            workManager.enqueueUniquePeriodicWork(
                PERIODIC_WORK_NAME,
                ExistingPeriodicWorkPolicy.KEEP,
                request,
            )
        }

        fun enqueueImmediateSync(context: Context) {
            val workManager = resolveWorkManager(context) ?: return
            val constraints = Constraints.Builder()
                .setRequiredNetworkType(NetworkType.CONNECTED)
                .build()
            val request = OneTimeWorkRequestBuilder<CallerIdSyncWorker>()
                .setConstraints(constraints)
                .addTag(IMMEDIATE_WORK_NAME)
                .build()
            workManager.enqueueUniqueWork(
                IMMEDIATE_WORK_NAME,
                ExistingWorkPolicy.REPLACE,
                request,
            )
        }

        fun enqueueImmediateSyncIfStale(
            context: Context,
            force: Boolean = false,
            nowMs: Long = System.currentTimeMillis(),
        ): Boolean {
            val syncedAtMs = CallerIdDirectoryStore.getSyncedAtMs(context)
            val isStale = force ||
                syncedAtMs == 0L ||
                nowMs < syncedAtMs ||
                nowMs - syncedAtMs >= MIN_IMMEDIATE_SYNC_INTERVAL_MS
            if (!isStale) {
                return false
            }
            enqueueImmediateSync(context)
            return true
        }

        fun cancelSync(context: Context) {
            val workManager = resolveWorkManager(context) ?: return
            workManager.cancelUniqueWork(PERIODIC_WORK_NAME)
            workManager.cancelUniqueWork(IMMEDIATE_WORK_NAME)
        }

        private fun resolveWorkManager(context: Context): WorkManager? {
            return try {
                WorkManager.getInstance(context.applicationContext)
            } catch (error: IllegalStateException) {
                Log.w(TAG, "WORK_MANAGER_UNAVAILABLE: ${error.message}")
                null
            }
        }
    }
}
