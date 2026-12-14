package com.scamshield.scamshield_mobile.callerid

import android.app.NotificationManager
import android.content.Context
import androidx.room.Room
import androidx.test.core.app.ApplicationProvider
import com.scamshield.scamshield_mobile.call.CallBlockReadiness
import com.scamshield.scamshield_mobile.call.CallScreeningRepository
import com.scamshield.scamshield_mobile.call.db.CallScreeningDatabase
import com.scamshield.scamshield_mobile.notifications.ScamShieldNotificationPublisher
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.util.concurrent.Executor
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33])
class CallerIdCoordinatorTest {
    private lateinit var context: Context
    private lateinit var callDb: CallScreeningDatabase
    private lateinit var callRepo: CallScreeningRepository
    private val clockMs = AtomicLong(1_750_000_000_000L)

    private data class PostedNotification(
        val canonicalNumber: String,
        val displayNumber: String,
        val content: CallerIdDisplayContent,
        val accountKey: String?,
    )

    private val shownOverlays = mutableListOf<CallerIdDisplayContent>()
    private val overlayBlockCallbacks = mutableListOf<() -> Unit>()
    private val dismissCount = AtomicInteger(0)
    private val postedNotifications = mutableListOf<PostedNotification>()
    private val onlineCalls = AtomicInteger(0)
    private val toasts = mutableListOf<String>()

    @Before
    fun setUp() {
        context = ApplicationProvider.getApplicationContext()
        callDb = Room.inMemoryDatabaseBuilder(context, CallScreeningDatabase::class.java)
            .allowMainThreadQueries()
            .build()
        callRepo = CallScreeningRepository(
            context = context,
            database = callDb,
            legacyPrefsName = "test_callerid_legacy",
            legacyAnalyzedPrefsName = "test_callerid_v3",
            legacyAnalyzedV2PrefsName = "test_callerid_v2",
        )
        CallScreeningRepository.setInstanceForTesting(callRepo)
        CallerIdDirectoryStore.resetForTesting(context)
        CallerIdDirectoryStore.clock = { clockMs.get() }
        CallerIdCoordinator.resetForTesting()
        ScamShieldNotificationPublisher.resetForTesting()

        shownOverlays.clear()
        overlayBlockCallbacks.clear()
        dismissCount.set(0)
        postedNotifications.clear()
        onlineCalls.set(0)
        toasts.clear()

        CallerIdCoordinator.executor = Executor { runnable -> runnable.run() }
        CallerIdCoordinator.overlayPresenter = { _, content, onBlock, _ ->
            shownOverlays.add(content)
            overlayBlockCallbacks.add(onBlock)
            true
        }
        CallerIdCoordinator.overlayDismisser = {
            dismissCount.incrementAndGet()
        }
        CallerIdCoordinator.notificationPoster = { _, canonical, display, content, accountKey ->
            postedNotifications.add(PostedNotification(canonical, display, content, accountKey))
        }
        CallerIdCoordinator.onlineLookup = { _, _ ->
            onlineCalls.incrementAndGet()
            OnlineLookupOutcome.NotFound
        }
        CallerIdCoordinator.toastShower = { _, msg ->
            toasts.add(msg)
        }
    }

    @After
    fun tearDown() {
        CallerIdCoordinator.resetForTesting()
        CallerIdDirectoryStore.resetForTesting(context)
        CallScreeningRepository.setInstanceForTesting(null)
        ScamShieldNotificationPublisher.resetForTesting()
        (context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).cancelAll()
        callDb.close()
    }

    @Test
    fun localCacheHitPresentsBlacklistAndWhitelistWithoutOnlineLookup() {
        assertTrue(callRepo.setActiveAccount("user:1"))
        val snapshot = CallerIdDirectorySnapshot(
            blacklistByCanonical = mapOf(
                "0901234567" to CallerIdMatch.Blacklist(
                    canonicalNumber = "0901234567",
                    displayNumber = "0901234567",
                    categoryName = "Giả mạo công an",
                    warningCount = 7L,
                ),
            ),
            whitelistByCanonical = mapOf(
                "1900545413" to CallerIdMatch.Whitelist(
                    canonicalNumber = "1900545413",
                    displayNumber = "1900545413",
                    organizationName = "Vietcombank",
                    brandName = "VCB",
                ),
            ),
            syncedAtMs = clockMs.get(),
        )
        CallerIdDirectoryStore.saveDirectory(context, snapshot)

        // Blacklist hit
        CallerIdCoordinator.onIncomingCall(context, "+84 901 234 567")
        assertEquals(0, onlineCalls.get())
        assertEquals(1, shownOverlays.size)
        assertTrue(shownOverlays[0].isBlacklist)
        assertTrue(shownOverlays[0].showBlockAction)
        assertEquals("Số điện thoại có nguy cơ lừa đảo", shownOverlays[0].primaryTitle)
        assertEquals(1, postedNotifications.size)
        assertEquals("user:1", postedNotifications[0].accountKey)

        // Call ends -> dismisses overlay, keeps notification
        CallerIdCoordinator.onCallNoLongerRinging(context)
        assertEquals(1, dismissCount.get())
        assertEquals(CallerIdCoordinator.RingingState.Idle, CallerIdCoordinator.currentStateForTesting())

        // Whitelist hit
        CallerIdCoordinator.onIncomingCall(context, "1900545413")
        assertEquals(0, onlineCalls.get())
        assertEquals(2, shownOverlays.size)
        assertFalse(shownOverlays[1].isBlacklist)
        assertFalse(shownOverlays[1].showBlockAction)
        assertEquals("Vietcombank", shownOverlays[1].primaryTitle)
        assertEquals(CallerIdDisplayFormatter.WHITELIST_ACCENT_COLOR, shownOverlays[1].accentColorArgb)
        assertEquals(2, postedNotifications.size)
    }

    @Test
    fun onlineFallbackRunsOnCacheMissAndCachesHitAndMissWithTtl() {
        assertTrue(callRepo.setActiveAccount("user:1"))
        val remoteBlacklist = CallerIdMatch.Blacklist(
            canonicalNumber = "0933444555",
            displayNumber = "0933444555",
            categoryName = "Lừa đảo việc nhẹ lương cao",
            warningCount = 9L,
        )
        CallerIdCoordinator.onlineLookup = { _, number ->
            onlineCalls.incrementAndGet()
            if (number.contains("933444555")) {
                OnlineLookupOutcome.Matched(remoteBlacklist)
            } else {
                OnlineLookupOutcome.NotFound
            }
        }

        // Cache miss -> online lookup hits
        CallerIdCoordinator.onIncomingCall(context, "0933444555")
        assertEquals(1, onlineCalls.get())
        assertEquals(1, shownOverlays.size)
        assertEquals(1, postedNotifications.size)
        CallerIdCoordinator.onCallNoLongerRinging(context)

        // Redial within 10-minute hit TTL -> served from live cache without network
        clockMs.addAndGet(60_000L)
        CallerIdCoordinator.onIncomingCall(context, "+84933444555")
        assertEquals(1, onlineCalls.get())
        assertEquals(2, shownOverlays.size)
        CallerIdCoordinator.onCallNoLongerRinging(context)

        // Unknown number -> online lookup returns null and caches miss for 2 minutes
        CallerIdCoordinator.onIncomingCall(context, "0977000111")
        assertEquals(2, onlineCalls.get())
        assertEquals(2, shownOverlays.size)
        CallerIdCoordinator.onCallNoLongerRinging(context)

        clockMs.addAndGet(30_000L)
        CallerIdCoordinator.onIncomingCall(context, "0977000111")
        assertEquals(2, onlineCalls.get())
        CallerIdCoordinator.onCallNoLongerRinging(context)

        // After 2-minute miss TTL expires -> queries online again
        clockMs.addAndGet(CallerIdDirectoryStore.MISS_CACHE_TTL_MS + 1_000L)
        CallerIdCoordinator.onIncomingCall(context, "0977000111")
        assertEquals(3, onlineCalls.get())
    }

    @Test
    fun blacklistTakesPrecedenceOverWhitelistInLocalDirectory() {
        CallerIdDirectoryStore.saveDirectory(
            context,
            CallerIdDirectorySnapshot(
                blacklistByCanonical = mapOf(
                    "0905556666" to CallerIdMatch.Blacklist(
                        canonicalNumber = "0905556666",
                        displayNumber = "0905556666",
                        categoryName = "Số bị giả mạo",
                        warningCount = 3L,
                    ),
                ),
                whitelistByCanonical = mapOf(
                    "0905556666" to CallerIdMatch.Whitelist(
                        canonicalNumber = "0905556666",
                        displayNumber = "0905556666",
                        organizationName = "Doanh nghiệp A",
                    ),
                ),
                syncedAtMs = clockMs.get(),
            ),
        )

        CallerIdCoordinator.onIncomingCall(context, "0905556666")
        assertEquals(1, shownOverlays.size)
        assertTrue(shownOverlays[0].isBlacklist)
    }

    @Test
    fun deduplicatesRepeatedRingingEventsAcrossScreeningServiceAndReceiver() {
        CallerIdDirectoryStore.saveDirectory(
            context,
            CallerIdDirectorySnapshot(
                blacklistByCanonical = mapOf(
                    "0901234567" to CallerIdMatch.Blacklist(
                        canonicalNumber = "0901234567",
                        displayNumber = "0901234567",
                        categoryName = "Lừa đảo",
                    ),
                ),
                whitelistByCanonical = emptyMap(),
                syncedAtMs = clockMs.get(),
            ),
        )

        // First from ScamCallScreeningService, second from CallStateReceiver in another format
        CallerIdCoordinator.onIncomingCall(context, "0901234567")
        CallerIdCoordinator.onIncomingCall(context, "+84 901 234 567")

        assertEquals(1, shownOverlays.size)
        assertEquals(1, postedNotifications.size)
    }

    @Test
    fun callEndingBeforeAsyncLookupCompletesStillPostsNotificationButSkipsOverlay() {
        val pendingTasks = mutableListOf<Runnable>()
        CallerIdCoordinator.executor = Executor { runnable -> pendingTasks.add(runnable) }
        CallerIdCoordinator.onlineLookup = { _, _ ->
            onlineCalls.incrementAndGet()
            CallerIdCoordinator.onCallNoLongerRinging(context)
            OnlineLookupOutcome.Matched(
                CallerIdMatch.Blacklist(
                    canonicalNumber = "0912345678",
                    displayNumber = "0912345678",
                    categoryName = "Lừa đảo tài chính",
                    warningCount = 4L,
                ),
            )
        }

        CallerIdCoordinator.onIncomingCall(context, "0912345678")
        assertEquals(1, pendingTasks.size)
        pendingTasks.removeAt(0).run()

        assertEquals(1, onlineCalls.get())
        assertEquals(1, postedNotifications.size)
        assertTrue(shownOverlays.isEmpty())
        assertEquals(1, dismissCount.get())
    }

    @Test
    fun disabledCallerIdAndPersonallyBlockedNumbersSkipLookup() {
        assertTrue(callRepo.setActiveAccount("user:1"))
        assertEquals(true, callRepo.setNumberBlocked("0901234567", blocked = true, accountKey = "user:1"))
        CallerIdDirectoryStore.saveDirectory(
            context,
            CallerIdDirectorySnapshot(
                blacklistByCanonical = mapOf(
                    "0901234567" to CallerIdMatch.Blacklist("0901234567", "0901234567", "Lừa đảo"),
                    "0909998888" to CallerIdMatch.Blacklist("0909998888", "0909998888", "Lừa đảo"),
                ),
                whitelistByCanonical = emptyMap(),
                syncedAtMs = clockMs.get(),
            ),
        )

        // Personally blocked number -> skipped
        CallerIdCoordinator.onIncomingCall(context, "+84901234567")
        assertTrue(shownOverlays.isEmpty())
        assertTrue(postedNotifications.isEmpty())

        // Disabled setting -> skipped
        CallerIdDirectoryStore.setEnabled(context, false)
        CallerIdCoordinator.onIncomingCall(context, "0909998888")
        assertTrue(shownOverlays.isEmpty())
        assertTrue(postedNotifications.isEmpty())
        assertEquals(0, onlineCalls.get())
    }

    @Test
    fun guestModeIdentifiesCallerButHidesQuickBlockAction() {
        assertTrue(callRepo.setActiveAccount(null))
        CallerIdDirectoryStore.saveDirectory(
            context,
            CallerIdDirectorySnapshot(
                blacklistByCanonical = mapOf(
                    "0908887777" to CallerIdMatch.Blacklist(
                        canonicalNumber = "0908887777",
                        displayNumber = "0908887777",
                        categoryName = "Giả mạo shipper",
                        warningCount = 11L,
                    ),
                ),
                whitelistByCanonical = emptyMap(),
                syncedAtMs = clockMs.get(),
            ),
        )

        CallerIdCoordinator.onIncomingCall(context, "0908887777")

        assertEquals(1, shownOverlays.size)
        assertTrue(shownOverlays[0].isBlacklist)
        assertFalse(shownOverlays[0].showBlockAction)
        assertEquals(1, postedNotifications.size)
        assertNull(postedNotifications[0].accountKey)
    }

    @Test
    fun overlayBlockActionBlocksNumberCancelsNotificationAndShowsReadinessToast() {
        assertTrue(callRepo.setActiveAccount("user:1"))
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val match = CallerIdMatch.Blacklist(
            canonicalNumber = "0901234567",
            displayNumber = "0901234567",
            categoryName = "Giả mạo ngân hàng",
            warningCount = 8L,
        )
        CallerIdDirectoryStore.saveDirectory(
            context,
            CallerIdDirectorySnapshot(
                blacklistByCanonical = mapOf("0901234567" to match),
                whitelistByCanonical = emptyMap(),
                syncedAtMs = clockMs.get(),
            ),
        )
        // Use real notification publisher to verify notification cancellation on block
        CallerIdCoordinator.notificationPoster = ScamShieldNotificationPublisher::postCallerId
        CallerIdCoordinator.blockReadinessProvider = { CallBlockReadiness.READY }

        CallerIdCoordinator.onIncomingCall(context, "0901234567")
        assertEquals(1, overlayBlockCallbacks.size)
        assertNotNull(manager.activeNotifications.firstOrNull { it.tag == "caller_id:0901234567" })

        overlayBlockCallbacks[0].invoke()

        assertTrue(callRepo.isNumberBlocked("0901234567", "user:1"))
        assertEquals(1, dismissCount.get())
        assertNull(manager.activeNotifications.firstOrNull { it.tag == "caller_id:0901234567" })
        assertEquals(listOf("Đã chặn số 0901 234 567 trong ScamShield."), toasts)
    }

    @Test
    fun directoryStorePersistsAndReloadsSnapshotFromDisk() {
        val snapshot = CallerIdDirectorySnapshot(
            blacklistByCanonical = mapOf(
                "0944555666" to CallerIdMatch.Blacklist(
                    canonicalNumber = "0944555666",
                    displayNumber = "0944555666",
                    categoryName = "Lừa đảo",
                    severityLabel = "Cao",
                    warningCount = 6L,
                    description = "Chi tiết",
                ),
            ),
            whitelistByCanonical = mapOf(
                "18001090" to CallerIdMatch.Whitelist(
                    canonicalNumber = "18001090",
                    displayNumber = "18001090",
                    organizationName = "MobiFone",
                    brandName = "MobiFone",
                    verificationReason = "Chính thức",
                ),
            ),
            syncedAtMs = 1_750_000_123_000L,
        )
        CallerIdDirectoryStore.saveDirectory(context, snapshot)
        assertEquals(1_750_000_123_000L, CallerIdDirectoryStore.getSyncedAtMs(context))

        // Reset in-memory references only (keep disk file) and reload
        CallerIdDirectoryStore.resetForTesting(context = null)

        val blacklistResult = CallerIdDirectoryStore.lookupLocal(context, "+84944555666")
        assertTrue(blacklistResult is LocalLookupResult.CacheHit)
        assertEquals(snapshot.blacklistByCanonical["0944555666"], (blacklistResult as LocalLookupResult.CacheHit).match)

        val whitelistResult = CallerIdDirectoryStore.lookupLocal(context, "18001090")
        assertTrue(whitelistResult is LocalLookupResult.CacheHit)
        assertEquals(snapshot.whitelistByCanonical["18001090"], (whitelistResult as LocalLookupResult.CacheHit).match)
    }

    @Test
    fun networkFailureDoesNotPoisonNegativeCacheAndRetriesOnNextCall() {
        var failNext = true
        val remoteBlacklist = CallerIdMatch.Blacklist(
            canonicalNumber = "0966111222",
            displayNumber = "0966111222",
            categoryName = "Lừa đảo đầu tư",
            warningCount = 5L,
        )
        CallerIdCoordinator.onlineLookup = { _, _ ->
            onlineCalls.incrementAndGet()
            if (failNext) {
                OnlineLookupOutcome.Failed
            } else {
                OnlineLookupOutcome.Matched(remoteBlacklist)
            }
        }

        CallerIdCoordinator.onIncomingCall(context, "0966111222")
        assertEquals(1, onlineCalls.get())
        assertTrue(shownOverlays.isEmpty())
        assertTrue(postedNotifications.isEmpty())
        assertEquals(LocalLookupResult.NotCached, CallerIdDirectoryStore.lookupLocal(context, "0966111222"))
        CallerIdCoordinator.onCallNoLongerRinging(context)

        failNext = false
        clockMs.addAndGet(15_000L)
        CallerIdCoordinator.onIncomingCall(context, "0966111222")
        assertEquals(2, onlineCalls.get())
        assertEquals(1, shownOverlays.size)
        assertEquals(1, postedNotifications.size)
    }
}
