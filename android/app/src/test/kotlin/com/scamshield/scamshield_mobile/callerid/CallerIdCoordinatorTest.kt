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
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33])
class CallerIdCoordinatorTest {
    private lateinit var context: Context
    private lateinit var callDb: CallScreeningDatabase
    private lateinit var callRepo: CallScreeningRepository
    private val clockMs = AtomicLong(1_750_000_000_000L)
    private val elapsedClockMs = AtomicLong(10_000L)

    private data class PostedNotification(
        val canonicalNumber: String,
        val displayNumber: String,
        val content: CallerIdDisplayContent,
        val accountKey: String?,
    )

    private val shownOverlays = mutableListOf<CallerIdDisplayContent>()
    private val overlayBlockCallbacks = mutableListOf<() -> Unit>()
    private val overlayShouldShowCallbacks = mutableListOf<() -> Boolean>()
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
        overlayShouldShowCallbacks.clear()
        dismissCount.set(0)
        postedNotifications.clear()
        onlineCalls.set(0)
        toasts.clear()
        elapsedClockMs.set(10_000L)

        CallerIdCoordinator.executor = Executor { runnable -> runnable.run() }
        CallerIdCoordinator.elapsedClockMs = { elapsedClockMs.get() }
        CallerIdCoordinator.overlayPresenter = { _, content, onBlock, _, shouldShow ->
            shownOverlays.add(content)
            overlayBlockCallbacks.add(onBlock)
            overlayShouldShowCallbacks.add(shouldShow)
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

        // Personally blocked number with call screening READY -> skipped
        CallerIdCoordinator.blockReadinessProvider = { CallBlockReadiness.READY }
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

        // Reset in-memory references only (keep disk file) and reload under matching fake clock
        CallerIdDirectoryStore.resetForTesting(context = null)
        clockMs.set(1_750_000_123_000L)
        CallerIdDirectoryStore.clock = { clockMs.get() }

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

    @Test
    fun zombieOverlayRaceShouldShowReturnsFalseAfterCallNoLongerRinging() {
        CallerIdDirectoryStore.saveDirectory(
            context,
            CallerIdDirectorySnapshot(
                blacklistByCanonical = mapOf(
                    "0901234567" to CallerIdMatch.Blacklist("0901234567", "0901234567", "Lừa đảo"),
                ),
                whitelistByCanonical = emptyMap(),
                syncedAtMs = clockMs.get(),
            ),
        )

        CallerIdCoordinator.onIncomingCall(context, "0901234567")
        assertEquals(1, overlayShouldShowCallbacks.size)
        assertTrue(overlayShouldShowCallbacks[0].invoke())

        CallerIdCoordinator.onCallNoLongerRinging(context)
        assertFalse(overlayShouldShowCallbacks[0].invoke())
    }

    @Test
    fun ringingSessionTtlExpiryAllowsSameNumberToRetriggerWhenIdleWasMissed() {
        CallerIdDirectoryStore.saveDirectory(
            context,
            CallerIdDirectorySnapshot(
                blacklistByCanonical = mapOf(
                    "0901234567" to CallerIdMatch.Blacklist("0901234567", "0901234567", "Lừa đảo"),
                ),
                whitelistByCanonical = emptyMap(),
                syncedAtMs = clockMs.get(),
            ),
        )

        CallerIdCoordinator.onIncomingCall(context, "0901234567")
        assertEquals(1, shownOverlays.size)

        // Within TTL boundary -> still deduplicated
        elapsedClockMs.addAndGet(CallerIdCoordinator.MAX_RINGING_DEDUP_MS)
        CallerIdCoordinator.onIncomingCall(context, "+84901234567")
        assertEquals(1, shownOverlays.size)

        // Past TTL without IDLE -> re-triggers cleanly and dismisses prior overlay
        elapsedClockMs.addAndGet(1L)
        CallerIdCoordinator.onIncomingCall(context, "0901234567")
        assertEquals(2, shownOverlays.size)
        assertEquals(1, dismissCount.get())
    }

    @Test
    fun personallyBlockedNumberOnlySuppressesCallerIdWhenScreeningIsActiveAndReady() {
        assertTrue(callRepo.setActiveAccount("user:1"))
        assertEquals(true, callRepo.setNumberBlocked("0901234567", blocked = true, accountKey = "user:1"))
        CallerIdDirectoryStore.saveDirectory(
            context,
            CallerIdDirectorySnapshot(
                blacklistByCanonical = mapOf(
                    "0901234567" to CallerIdMatch.Blacklist("0901234567", "0901234567", "Lừa đảo"),
                ),
                whitelistByCanonical = emptyMap(),
                syncedAtMs = clockMs.get(),
            ),
        )

        // 1. Call screening disabled -> STILL shows Caller ID even when readiness is READY
        assertTrue(callRepo.saveConfig(enabled = false, blacklist = listOf("0901234567")))
        CallerIdCoordinator.blockReadinessProvider = { CallBlockReadiness.READY }
        CallerIdCoordinator.onIncomingCall(context, "0901234567")
        assertEquals(1, shownOverlays.size)
        CallerIdCoordinator.onCallNoLongerRinging(context)

        // Re-enable call screening
        assertTrue(callRepo.saveConfig(enabled = true, blacklist = listOf("0901234567")))

        // 2. CallBlockReadiness != READY -> STILL shows Caller ID
        for (notReady in listOf(
            CallBlockReadiness.MISSING_SCREENING_ROLE,
            CallBlockReadiness.MISSING_CONTACTS_PERMISSION,
            CallBlockReadiness.UNAVAILABLE,
        )) {
            val beforeCount = shownOverlays.size
            CallerIdCoordinator.blockReadinessProvider = { notReady }
            CallerIdCoordinator.onIncomingCall(context, "0901234567")
            assertEquals("Expected Caller ID when readiness=$notReady", beforeCount + 1, shownOverlays.size)
            CallerIdCoordinator.onCallNoLongerRinging(context)
        }

        // 3. alreadyAllowedByScreening == true -> STILL shows Caller ID even when READY
        CallerIdCoordinator.blockReadinessProvider = { CallBlockReadiness.READY }
        val beforeAllowed = shownOverlays.size
        CallerIdCoordinator.onIncomingCall(context, "0901234567", alreadyAllowedByScreening = true)
        assertEquals(beforeAllowed + 1, shownOverlays.size)
        CallerIdCoordinator.onCallNoLongerRinging(context)

        // 4. !alreadyAllowedByScreening && enabled && blocked && READY -> SKIPS Caller ID
        val beforeSkipped = shownOverlays.size
        CallerIdCoordinator.onIncomingCall(context, "0901234567", alreadyAllowedByScreening = false)
        assertEquals(beforeSkipped, shownOverlays.size)
    }

    @Test
    fun overlayBlockActionRejectsMismatchedOrSignedOutAccountWithoutBlocking() {
        assertTrue(callRepo.setActiveAccount("user:1"))
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        CallerIdDirectoryStore.saveDirectory(
            context,
            CallerIdDirectorySnapshot(
                blacklistByCanonical = mapOf(
                    "0901234567" to CallerIdMatch.Blacklist("0901234567", "+84901234567", "Lừa đảo", warningCount = 4L),
                ),
                whitelistByCanonical = emptyMap(),
                syncedAtMs = clockMs.get(),
            ),
        )
        CallerIdCoordinator.notificationPoster = ScamShieldNotificationPublisher::postCallerId
        CallerIdCoordinator.blockReadinessProvider = { CallBlockReadiness.READY }

        CallerIdCoordinator.onIncomingCall(context, "+84901234567")
        assertEquals(1, overlayBlockCallbacks.size)
        assertNotNull(manager.activeNotifications.firstOrNull { it.tag == "caller_id:0901234567" })

        // Switch account to user:2 before clicking block on user:1's overlay
        assertTrue(callRepo.setActiveAccount("user:2"))
        overlayBlockCallbacks[0].invoke()

        assertFalse(callRepo.isNumberBlocked("0901234567", "user:2"))
        assertFalse(callRepo.isNumberBlocked("0901234567", "user:1"))
        assertNull(manager.activeNotifications.firstOrNull { it.tag == "caller_id:0901234567" })
        assertEquals(
            listOf("Phiên đăng nhập đã thay đổi. Vui lòng thực hiện trong ScamShield."),
            toasts,
        )

        // Signed out (null active account) -> also rejected without blocking
        assertTrue(callRepo.setActiveAccount(null))
        CallerIdCoordinator.onBlockActionFromOverlay(
            context = context,
            canonicalNumber = "0901234567",
            rawNumber = "+84901234567",
            expectedAccountKey = "user:2",
        )
        assertEquals(
            "Phiên đăng nhập đã thay đổi. Vui lòng thực hiện trong ScamShield.",
            toasts.last(),
        )
    }

    @Test
    fun onCompleteCallbackFiresExactlyOnceOnEveryExitPath() {
        CallerIdDirectoryStore.saveDirectory(
            context,
            CallerIdDirectorySnapshot(
                blacklistByCanonical = mapOf(
                    "0901234567" to CallerIdMatch.Blacklist("0901234567", "0901234567", "Lừa đảo"),
                ),
                whitelistByCanonical = emptyMap(),
                syncedAtMs = clockMs.get(),
            ),
        )

        // 1. Cache hit
        val cacheHitCount = AtomicInteger(0)
        CallerIdCoordinator.onIncomingCall(context, "0901234567", onComplete = { cacheHitCount.incrementAndGet() })
        assertEquals(1, cacheHitCount.get())

        // 2. Deduplicated while ringing
        val dedupCount = AtomicInteger(0)
        CallerIdCoordinator.onIncomingCall(context, "+84901234567", onComplete = { dedupCount.incrementAndGet() })
        assertEquals(1, dedupCount.get())
        CallerIdCoordinator.onCallNoLongerRinging(context)

        // 3. Online miss
        val missCount = AtomicInteger(0)
        CallerIdCoordinator.onIncomingCall(context, "0977666555", onComplete = { missCount.incrementAndGet() })
        assertEquals(1, missCount.get())
        CallerIdCoordinator.onCallNoLongerRinging(context)

        // 4. Invalid / too-short number
        val invalidCount = AtomicInteger(0)
        CallerIdCoordinator.onIncomingCall(context, "12", onComplete = { invalidCount.incrementAndGet() })
        assertEquals(1, invalidCount.get())

        // 5. Disabled Caller ID
        CallerIdDirectoryStore.setEnabled(context, false)
        val disabledCount = AtomicInteger(0)
        CallerIdCoordinator.onIncomingCall(context, "0901234567", onComplete = { disabledCount.incrementAndGet() })
        assertEquals(1, disabledCount.get())
        CallerIdDirectoryStore.setEnabled(context, true)

        // 6. RejectedExecutionException from executor
        CallerIdCoordinator.executor = Executor { throw RejectedExecutionException("full") }
        val rejectedCount = AtomicInteger(0)
        CallerIdCoordinator.onIncomingCall(context, "0901234567", onComplete = { rejectedCount.incrementAndGet() })
        assertEquals(1, rejectedCount.get())
    }

    @Test
    fun directoryStoreIgnoresSnapshotsOlderThanMaxAgeAndClearsCacheWhenBaseUrlChanges() {
        val baseTime = clockMs.get()
        CallerIdDirectoryStore.setApiBaseUrl(context, "https://api-a.scamshield.vn/api")
        val snapshot = CallerIdDirectorySnapshot(
            blacklistByCanonical = mapOf(
                "0901234567" to CallerIdMatch.Blacklist("0901234567", "0901234567", "Lừa đảo"),
            ),
            whitelistByCanonical = emptyMap(),
            syncedAtMs = baseTime,
        )
        assertTrue(CallerIdDirectoryStore.saveDirectory(context, snapshot))
        CallerIdDirectoryStore.cacheLiveLookup(
            "0902223333",
            CallerIdMatch.Blacklist("0902223333", "0902223333", "Live"),
            nowMs = baseTime,
        )

        // Fresh at exact 7-day boundary
        clockMs.set(baseTime + CallerIdDirectoryStore.DIRECTORY_MAX_AGE_MS)
        assertTrue(CallerIdDirectoryStore.lookupLocal(context, "0901234567") is LocalLookupResult.CacheHit)

        // Past 7-day TTL -> ignored so caller falls back to online lookup
        clockMs.set(baseTime + CallerIdDirectoryStore.DIRECTORY_MAX_AGE_MS + 1L)
        assertEquals(LocalLookupResult.NotCached, CallerIdDirectoryStore.lookupLocal(context, "0901234567"))

        // Backwards clock skew (nowMs < syncedAtMs) -> ignored
        clockMs.set(baseTime - 1_000L)
        assertEquals(LocalLookupResult.NotCached, CallerIdDirectoryStore.lookupLocal(context, "0901234567"))

        // Restore clock to fresh time
        clockMs.set(baseTime + 1_000L)
        assertTrue(CallerIdDirectoryStore.lookupLocal(context, "0901234567") is LocalLookupResult.CacheHit)
        assertTrue(CallerIdDirectoryStore.lookupLocal(context, "0902223333") is LocalLookupResult.CacheHit)

        // Same URL without /api suffix -> preserves cache and syncedAtMs
        CallerIdDirectoryStore.setApiBaseUrl(context, "https://api-a.scamshield.vn")
        assertEquals(baseTime, CallerIdDirectoryStore.getSyncedAtMs(context))
        assertTrue(CallerIdDirectoryStore.lookupLocal(context, "0901234567") is LocalLookupResult.CacheHit)
        assertTrue(CallerIdDirectoryStore.lookupLocal(context, "0902223333") is LocalLookupResult.CacheHit)

        // Changing base URL -> clears directoryRef, disk file, syncedAtMs, and liveLookupCache
        CallerIdDirectoryStore.setApiBaseUrl(context, "https://api-b.scamshield.vn/api")
        assertEquals("https://api-b.scamshield.vn", CallerIdDirectoryStore.resolveApiBaseUrl(context))
        assertEquals(0L, CallerIdDirectoryStore.getSyncedAtMs(context))
        assertEquals(LocalLookupResult.NotCached, CallerIdDirectoryStore.lookupLocal(context, "0901234567"))
        assertEquals(LocalLookupResult.NotCached, CallerIdDirectoryStore.lookupLocal(context, "0902223333"))

        // Confirm disk file was also deleted (reload from disk returns null)
        CallerIdDirectoryStore.resetForTesting(context = null)
        CallerIdDirectoryStore.clock = { baseTime + 1_000L }
        assertNull(CallerIdDirectoryStore.loadDirectory(context))
    }
}
