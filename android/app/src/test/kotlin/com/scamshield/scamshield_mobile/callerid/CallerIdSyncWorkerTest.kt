package com.scamshield.scamshield_mobile.callerid

import android.content.Context
import android.content.pm.ApplicationInfo
import androidx.test.core.app.ApplicationProvider
import androidx.work.Configuration
import androidx.work.ListenableWorker
import androidx.work.WorkInfo
import androidx.work.WorkManager
import androidx.work.testing.SynchronousExecutor
import androidx.work.testing.TestWorkerBuilder
import androidx.work.testing.WorkManagerTestInitHelper
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33])
class CallerIdSyncWorkerTest {
    private lateinit var context: Context

    @Before
    fun setUp() {
        context = ApplicationProvider.getApplicationContext()
        CallerIdSyncWorker.resetForTesting()
        CallerIdDirectoryStore.resetForTesting(context)
        val config = Configuration.Builder()
            .setExecutor(SynchronousExecutor())
            .build()
        WorkManagerTestInitHelper.initializeTestWorkManager(context, config)
    }

    @After
    fun tearDown() {
        CallerIdSyncWorker.resetForTesting()
        CallerIdDirectoryStore.resetForTesting(context)
    }

    @Test
    fun doWorkSavesDirectoryOnSuccessAndPassesDebuggableCleartextFlag() {
        CallerIdDirectoryStore.setEnabled(context, true)
        CallerIdDirectoryStore.setApiBaseUrl(context, "https://api.scamshield.vn/api")

        val expectedDebuggable = (context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
        val receivedBaseUrl = AtomicReference<String?>()
        val receivedAllowCleartext = AtomicBoolean(!expectedDebuggable)
        val syncedAt = 1_750_000_555_000L
        val snapshot = CallerIdDirectorySnapshot(
            blacklistByCanonical = mapOf(
                "0901234567" to CallerIdMatch.Blacklist(
                    canonicalNumber = "0901234567",
                    displayNumber = "0901234567",
                    categoryName = "Giả mạo",
                    warningCount = 5L,
                ),
            ),
            whitelistByCanonical = mapOf(
                "1900545413" to CallerIdMatch.Whitelist(
                    canonicalNumber = "1900545413",
                    displayNumber = "1900545413",
                    organizationName = "Vietcombank",
                ),
            ),
            syncedAtMs = syncedAt,
        )
        CallerIdDirectoryStore.clock = { syncedAt + 1_000L }
        CallerIdSyncWorker.directoryFetcher = { baseUrl, allowCleartext ->
            receivedBaseUrl.set(baseUrl)
            receivedAllowCleartext.set(allowCleartext)
            snapshot
        }

        val worker = TestWorkerBuilder<CallerIdSyncWorker>(
            context = context,
            executor = Executors.newSingleThreadExecutor(),
        ).build()

        val result = worker.doWork()

        assertEquals(ListenableWorker.Result.success(), result)
        assertEquals("https://api.scamshield.vn", receivedBaseUrl.get())
        assertEquals(expectedDebuggable, receivedAllowCleartext.get())
        assertEquals(syncedAt, CallerIdDirectoryStore.getSyncedAtMs(context))
        val lookup = CallerIdDirectoryStore.lookupLocal(context, "0901234567")
        assertTrue(lookup is LocalLookupResult.CacheHit)
    }

    @Test
    fun doWorkRetriesThenFailsOnRepeatedErrorsWithoutWipingExistingDirectory() {
        val syncedAt = 1_750_000_000_000L
        CallerIdDirectoryStore.clock = { syncedAt + 5_000L }
        CallerIdDirectoryStore.setEnabled(context, true)
        CallerIdDirectoryStore.setApiBaseUrl(context, "https://api.scamshield.vn")
        val existingSnapshot = CallerIdDirectorySnapshot(
            blacklistByCanonical = mapOf(
                "0901112222" to CallerIdMatch.Blacklist("0901112222", "0901112222", "Existing"),
            ),
            whitelistByCanonical = emptyMap(),
            syncedAtMs = syncedAt,
        )
        CallerIdDirectoryStore.saveDirectory(context, existingSnapshot)

        CallerIdSyncWorker.directoryFetcher = { _, _ -> null }

        val attempt0Worker = TestWorkerBuilder<CallerIdSyncWorker>(
            context = context,
            executor = Executors.newSingleThreadExecutor(),
            runAttemptCount = 0,
        ).build()
        assertEquals(ListenableWorker.Result.retry(), attempt0Worker.doWork())

        val attemptMaxWorker = TestWorkerBuilder<CallerIdSyncWorker>(
            context = context,
            executor = Executors.newSingleThreadExecutor(),
            runAttemptCount = CallerIdSyncWorker.MAX_RETRY_ATTEMPTS,
        ).build()
        assertEquals(ListenableWorker.Result.failure(), attemptMaxWorker.doWork())

        // Existing directory must remain intact on failed sync
        assertEquals(syncedAt, CallerIdDirectoryStore.getSyncedAtMs(context))
        assertTrue(CallerIdDirectoryStore.lookupLocal(context, "0901112222") is LocalLookupResult.CacheHit)
    }

    @Test
    fun doWorkReturnsSuccessWithoutFetchingWhenDisabled() {
        CallerIdDirectoryStore.setEnabled(context, false)
        CallerIdDirectoryStore.setApiBaseUrl(context, "https://api.scamshield.vn")
        val fetchCount = AtomicInteger(0)
        CallerIdSyncWorker.directoryFetcher = { _, _ ->
            fetchCount.incrementAndGet()
            null
        }

        val worker = TestWorkerBuilder<CallerIdSyncWorker>(
            context = context,
            executor = Executors.newSingleThreadExecutor(),
        ).build()

        assertEquals(ListenableWorker.Result.success(), worker.doWork())
        assertEquals(0, fetchCount.get())
    }

    @Test
    fun enqueueImmediateSyncIfStaleRespectsThrottleForceClockSkewAndCancelSync() {
        val workManager = WorkManager.getInstance(context)
        val baseTime = 1_750_000_000_000L

        // syncedAtMs == 0 -> enqueues immediately
        assertTrue(CallerIdSyncWorker.enqueueImmediateSyncIfStale(context, nowMs = baseTime))
        val firstImmediate = workManager.getWorkInfosForUniqueWork(CallerIdSyncWorker.IMMEDIATE_WORK_NAME).get()
        assertEquals(1, firstImmediate.size)
        assertEquals(WorkInfo.State.ENQUEUED, firstImmediate[0].state)

        // Cancel clears pending immediate and periodic works
        CallerIdSyncWorker.schedulePeriodicSync(context)
        CallerIdSyncWorker.cancelSync(context)
        val periodicAfterCancel = workManager.getWorkInfosForUniqueWork(CallerIdSyncWorker.PERIODIC_WORK_NAME).get()
        val immediateAfterCancel = workManager.getWorkInfosForUniqueWork(CallerIdSyncWorker.IMMEDIATE_WORK_NAME).get()
        assertTrue(periodicAfterCancel.all { it.state == WorkInfo.State.CANCELLED })
        assertTrue(immediateAfterCancel.all { it.state == WorkInfo.State.CANCELLED })

        // Save recent sync timestamp -> throttled within MIN_IMMEDIATE_SYNC_INTERVAL_MS
        CallerIdDirectoryStore.saveDirectory(
            context,
            CallerIdDirectorySnapshot(emptyMap(), emptyMap(), syncedAtMs = baseTime),
        )
        assertFalse(
            CallerIdSyncWorker.enqueueImmediateSyncIfStale(
                context = context,
                force = false,
                nowMs = baseTime + CallerIdSyncWorker.MIN_IMMEDIATE_SYNC_INTERVAL_MS - 1_000L,
            ),
        )

        // force = true bypasses throttle
        assertTrue(
            CallerIdSyncWorker.enqueueImmediateSyncIfStale(
                context = context,
                force = true,
                nowMs = baseTime + 5_000L,
            ),
        )
        val forcedInfos = workManager.getWorkInfosForUniqueWork(CallerIdSyncWorker.IMMEDIATE_WORK_NAME).get()
        assertTrue(forcedInfos.any { it.state == WorkInfo.State.ENQUEUED })

        CallerIdSyncWorker.cancelSync(context)

        // At/past interval -> enqueues again
        assertTrue(
            CallerIdSyncWorker.enqueueImmediateSyncIfStale(
                context = context,
                force = false,
                nowMs = baseTime + CallerIdSyncWorker.MIN_IMMEDIATE_SYNC_INTERVAL_MS,
            ),
        )
        CallerIdSyncWorker.cancelSync(context)

        // Backwards clock skew (nowMs < syncedAtMs) -> enqueues again
        assertTrue(
            CallerIdSyncWorker.enqueueImmediateSyncIfStale(
                context = context,
                force = false,
                nowMs = baseTime - 60_000L,
            ),
        )
    }
}
