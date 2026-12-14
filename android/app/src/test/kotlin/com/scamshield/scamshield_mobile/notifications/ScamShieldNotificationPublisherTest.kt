package com.scamshield.scamshield_mobile.notifications

import android.app.Notification
import android.app.NotificationManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import androidx.core.app.NotificationCompat
import androidx.room.Room
import androidx.test.core.app.ApplicationProvider
import com.scamshield.scamshield_mobile.call.CallBlockReadiness
import com.scamshield.scamshield_mobile.call.CallScreeningRepository
import com.scamshield.scamshield_mobile.call.db.CallScreeningDatabase
import com.scamshield.scamshield_mobile.callerid.CallerIdCoordinator
import com.scamshield.scamshield_mobile.callerid.CallerIdDirectorySnapshot
import com.scamshield.scamshield_mobile.callerid.CallerIdDirectoryStore
import com.scamshield.scamshield_mobile.callerid.CallerIdDisplayFormatter
import com.scamshield.scamshield_mobile.callerid.CallerIdMatch
import com.scamshield.scamshield_mobile.voip.AnalyzedCallRecord
import com.scamshield.scamshield_mobile.voip.PostCallAnalysisClient
import com.scamshield.scamshield_mobile.voip.PostCallNotificationContent
import com.scamshield.scamshield_mobile.voip.PostCallNotificationFormatter
import com.scamshield.scamshield_mobile.watcher.NativeSmsBlockIntents
import com.scamshield.scamshield_mobile.watcher.SmsAnalysisRepository
import com.scamshield.scamshield_mobile.watcher.SmsNotificationInterval
import com.scamshield.scamshield_mobile.watcher.WatchedSenderInput
import com.scamshield.scamshield_mobile.watcher.db.SmsAnalysisDatabase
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
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowLooper
import org.robolectric.shadows.ShadowToast
import java.util.concurrent.Executor
import java.util.concurrent.atomic.AtomicLong

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33])
class ScamShieldNotificationPublisherTest {
    private lateinit var context: Context
    private lateinit var manager: NotificationManager
    private val wallClock = AtomicLong(1_750_000_000_000L)
    private val elapsedClock = AtomicLong(10_000L)

    @Before
    fun setUp() {
        context = ApplicationProvider.getApplicationContext()
        manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.cancelAll()
        ScamShieldNotificationPublisher.resetForTesting()
    }

    @After
    fun tearDown() {
        manager.cancelAll()
        ScamShieldNotificationPublisher.resetForTesting()
    }

    private fun newCoordinator(
        activeNotificationsProvider: (NotificationManager) -> List<ActiveNotificationSnapshot> =
            ScamShieldNotificationCoordinator::readActiveNotifications,
        notifyPoster: (NotificationManager, String?, Int, Notification) -> Unit =
            { mgr, tag, id, notification -> mgr.notify(tag, id, notification) },
        smsThreadIntentResolver: (Context, String) -> Intent? =
            NativeSmsBlockIntents::resolveSmsThreadIntent,
        nmsLagWindowMs: Long = ScamShieldNotificationCoordinator.DEFAULT_NMS_LAG_WINDOW_MS,
        nmsInitialEnqueueWindowMs: Long = ScamShieldNotificationCoordinator.DEFAULT_NMS_INITIAL_ENQUEUE_WINDOW_MS,
    ): ScamShieldNotificationCoordinator {
        return ScamShieldNotificationCoordinator(
            wallClockMs = { wallClock.get() },
            elapsedClockMs = { elapsedClock.get() },
            activeNotificationsProvider = activeNotificationsProvider,
            notifyPoster = notifyPoster,
            smsThreadIntentResolver = smsThreadIntentResolver,
            nmsLagWindowMs = nmsLagWindowMs,
            nmsInitialEnqueueWindowMs = nmsInitialEnqueueWindowMs,
        )
    }

    private fun registerFakeSmsAppHandler() {
        val component = ComponentName("com.fake.messages", "com.fake.messages.ComposeActivity")
        val shadowPm = shadowOf(context.packageManager)
        shadowPm.addActivityIfNotPresent(component)
        val filter = IntentFilter(Intent.ACTION_SENDTO).apply {
            addCategory(Intent.CATEGORY_DEFAULT)
            addDataScheme("smsto")
        }
        shadowPm.addIntentFilterForActivity(component, filter)
    }

    private fun advanceClocks(deltaMs: Long) {
        wallClock.addAndGet(deltaMs)
        elapsedClock.addAndGet(deltaMs)
    }

    private fun summaryLines(notification: Notification): List<String> {
        val raw = notification.extras.getCharSequenceArray(Notification.EXTRA_TEXT_LINES) ?: emptyArray()
        return raw.map { it.toString() }
    }

    @Test
    fun singleBlockedCallPostsGroupedChildAndSilentSummary() {
        val coordinator = newCoordinator()

        coordinator.postBlockedCall(context, "0782513469")

        val channel = manager.getNotificationChannel(ScamShieldNotificationChannel.CALL_ALERTS.id)
        assertNotNull(channel)
        assertEquals("ScamShield Chặn cuộc gọi", channel!!.name.toString())
        assertEquals(NotificationManager.IMPORTANCE_HIGH, channel.importance)

        val active = manager.activeNotifications
        assertEquals(2, active.size)

        val childSbn = active.single { it.id == ScamShieldNotificationPublisher.ID_BLOCKED_CALL }
        assertEquals("blocked_call:0782513469", childSbn.tag)
        val child = childSbn.notification
        assertEquals(ScamShieldNotificationChannel.CALL_ALERTS.id, child.channelId)
        assertEquals(ScamShieldNotificationPublisher.APP_GROUP_KEY, child.group)
        assertEquals(Notification.GROUP_ALERT_CHILDREN, child.groupAlertBehavior)
        assertEquals(0, child.flags and Notification.FLAG_GROUP_SUMMARY)
        assertTrue((child.flags and Notification.FLAG_AUTO_CANCEL) != 0)
        assertEquals(wallClock.get(), child.`when`)
        assertTrue(child.extras.getBoolean(Notification.EXTRA_SHOW_WHEN))
        assertEquals("Đã chặn cuộc gọi lừa đảo", child.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString())
        assertEquals(
            "Số 0782513469 nằm trong danh sách đen ScamShield.",
            child.extras.getCharSequence(Notification.EXTRA_TEXT)?.toString(),
        )
        assertEquals(
            "Số 0782513469 nằm trong danh sách đen ScamShield.",
            child.extras.getCharSequence(Notification.EXTRA_BIG_TEXT)?.toString(),
        )
        assertNull(child.getLargeIcon())

        val summarySbn = active.single { it.id == ScamShieldNotificationPublisher.ID_GROUP_SUMMARY }
        assertNull(summarySbn.tag)
        val summary = summarySbn.notification
        assertEquals(ScamShieldNotificationChannel.CALL_ALERTS.id, summary.channelId)
        assertEquals(ScamShieldNotificationPublisher.APP_GROUP_KEY, summary.group)
        assertEquals(Notification.GROUP_ALERT_CHILDREN, summary.groupAlertBehavior)
        assertTrue((summary.flags and Notification.FLAG_GROUP_SUMMARY) != 0)
        assertTrue((summary.flags and Notification.FLAG_ONLY_ALERT_ONCE) != 0)
        assertTrue((summary.flags and Notification.FLAG_AUTO_CANCEL) != 0)
        assertNull(summary.getLargeIcon())
        assertEquals("ScamShield", summary.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString())
        assertEquals(
            "Đã chặn cuộc gọi lừa đảo: 0782513469",
            summary.extras.getCharSequence(Notification.EXTRA_TEXT)?.toString(),
        )
        assertEquals("ScamShield", summary.extras.getCharSequence(Notification.EXTRA_TITLE_BIG)?.toString())
        assertEquals("1 thông báo", summary.extras.getCharSequence(Notification.EXTRA_SUMMARY_TEXT)?.toString())
        assertEquals(listOf("Đã chặn cuộc gọi lừa đảo: 0782513469"), summaryLines(summary))
    }

    @Test
    fun repeatedBlockedCallsAcrossRawFormatsUpdateExistingNotificationInPlace() {
        val coordinator = newCoordinator()

        coordinator.postBlockedCall(context, "0782513469")
        advanceClocks(5_000L)
        coordinator.postBlockedCall(context, "+84782513469")

        val afterSecond = manager.activeNotifications
        assertEquals(2, afterSecond.size)
        val childAfterSecond = afterSecond.single { it.id == ScamShieldNotificationPublisher.ID_BLOCKED_CALL }
        assertEquals("blocked_call:0782513469", childAfterSecond.tag)
        assertEquals(
            "Đã chặn cuộc gọi lừa đảo (2 lần)",
            childAfterSecond.notification.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString(),
        )
        assertEquals(
            "Số 0782513469 nằm trong danh sách đen ScamShield.",
            childAfterSecond.notification.extras.getCharSequence(Notification.EXTRA_TEXT)?.toString(),
        )

        advanceClocks(5_000L)
        coordinator.postBlockedCall(context, "0084 782 513 469")

        val afterThird = manager.activeNotifications
        assertEquals(2, afterThird.size)
        val childAfterThird = afterThird.single { it.id == ScamShieldNotificationPublisher.ID_BLOCKED_CALL }
        assertEquals("blocked_call:0782513469", childAfterThird.tag)
        assertEquals(wallClock.get(), childAfterThird.notification.`when`)
        assertEquals(
            "Đã chặn cuộc gọi lừa đảo (3 lần)",
            childAfterThird.notification.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString(),
        )

        val summary = afterThird.single { it.id == ScamShieldNotificationPublisher.ID_GROUP_SUMMARY }.notification
        assertEquals("1 thông báo", summary.extras.getCharSequence(Notification.EXTRA_SUMMARY_TEXT)?.toString())
        assertEquals(
            listOf("Đã chặn cuộc gọi lừa đảo (3 lần): 0782513469"),
            summaryLines(summary),
        )
    }

    @Test
    fun secondDistinctBlockedNumberAddsChildAndUpdatesSummaryWithoutAffectingFirstCount() {
        val coordinator = newCoordinator()

        coordinator.postBlockedCall(context, "0782513469")
        advanceClocks(4_000L)
        coordinator.postBlockedCall(context, "+84782513469")
        advanceClocks(4_000L)
        coordinator.postBlockedCall(context, "0911222333")

        val active = manager.activeNotifications
        assertEquals(3, active.size)

        val firstChild = active.single { it.tag == "blocked_call:0782513469" }.notification
        val secondChild = active.single { it.tag == "blocked_call:0911222333" }.notification
        assertEquals(
            "Đã chặn cuộc gọi lừa đảo (2 lần)",
            firstChild.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString(),
        )
        assertEquals(
            "Đã chặn cuộc gọi lừa đảo",
            secondChild.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString(),
        )

        val summary = active.single { it.id == ScamShieldNotificationPublisher.ID_GROUP_SUMMARY }.notification
        assertEquals("ScamShield", summary.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString())
        assertEquals(
            "2 thông báo từ ScamShield",
            summary.extras.getCharSequence(Notification.EXTRA_TEXT)?.toString(),
        )
        assertEquals("2 thông báo", summary.extras.getCharSequence(Notification.EXTRA_SUMMARY_TEXT)?.toString())
        assertEquals(
            listOf(
                "Đã chặn cuộc gọi lừa đảo: 0911222333",
                "Đã chặn cuộc gọi lừa đảo (2 lần): 0782513469",
            ),
            summaryLines(summary),
        )
    }

    @Test
    fun dismissingActiveBlockedCallNotificationResetsCountPastLagWindow() {
        val coordinator = newCoordinator()

        coordinator.postBlockedCall(context, "0782513469")
        advanceClocks(4_000L)
        coordinator.postBlockedCall(context, "0782513469")
        assertEquals(
            "Đã chặn cuộc gọi lừa đảo (2 lần)",
            manager.activeNotifications
                .single { it.tag == "blocked_call:0782513469" }
                .notification.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString(),
        )

        manager.cancel("blocked_call:0782513469", ScamShieldNotificationPublisher.ID_BLOCKED_CALL)
        advanceClocks(5_000L)

        coordinator.postBlockedCall(context, "0782513469")

        val restartedChild = manager.activeNotifications
            .single { it.tag == "blocked_call:0782513469" }
            .notification
        assertEquals(
            "Đã chặn cuộc gọi lừa đảo",
            restartedChild.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString(),
        )
    }

    @Test
    fun rapidConsecutiveBlockedCallsIncrementDuringNmsAsyncEnqueueLag() {
        val lagSnapshots = ArrayList<ActiveNotificationSnapshot>()
        val coordinator = newCoordinator(
            activeNotificationsProvider = { lagSnapshots.toList() },
            nmsLagWindowMs = 3_000L,
            nmsInitialEnqueueWindowMs = 1_500L,
        )

        coordinator.postBlockedCall(context, "0782513469")
        val firstPosted = manager.activeNotifications.single { it.tag == "blocked_call:0782513469" }
        assertEquals(
            "Đã chặn cuộc gọi lừa đảo",
            firstPosted.notification.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString(),
        )

        advanceClocks(250L)
        coordinator.postBlockedCall(context, "+84782513469")
        val secondPosted = manager.activeNotifications.single { it.tag == "blocked_call:0782513469" }
        assertEquals(
            "Đã chặn cuộc gọi lừa đảo (2 lần)",
            secondPosted.notification.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString(),
        )

        lagSnapshots.add(
            ActiveNotificationSnapshot(
                tag = firstPosted.tag,
                id = firstPosted.id,
                groupKey = firstPosted.notification.group,
                isGroupSummary = false,
                whenMs = firstPosted.notification.`when`,
                title = "Đã chặn cuộc gọi lừa đảo",
                text = "Số 0782513469 nằm trong danh sách đen ScamShield.",
                summaryLine = "Đã chặn cuộc gọi lừa đảo: 0782513469",
                blockedCount = 1,
                postSequence = firstPosted.notification.extras.getLong(
                    ScamShieldNotificationPublisher.EXTRA_POST_SEQUENCE,
                ),
            ),
        )

        advanceClocks(250L)
        coordinator.postBlockedCall(context, "0782513469")
        val thirdPosted = manager.activeNotifications.single { it.tag == "blocked_call:0782513469" }
        assertEquals(
            "Đã chặn cuộc gọi lừa đảo (3 lần)",
            thirdPosted.notification.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString(),
        )
    }

    @Test
    fun crossFeatureNotificationsShareGroupPreserveChannelsBigTextAndCallDetailDeepLink() {
        val coordinator = newCoordinator()

        coordinator.postBlockedCall(context, "0782513469")

        advanceClocks(1_000L)
        val scamRecord = AnalyzedCallRecord(
            id = "rec-scam-1",
            callNumber = "0947979716",
            direction = AnalyzedCallRecord.DIRECTION_INCOMING,
            answeredAtMs = 100_000L,
            endedAtMs = 120_000L,
            durationSec = 20L,
            filename = "scam.m4a",
            audioUri = "content://media/1",
            status = AnalyzedCallRecord.STATUS_COMPLETED,
            verdict = "SCAM_RISK",
        )
        val postCallContent = PostCallNotificationFormatter.format(scamRecord)
        coordinator.postPostCallResult(context, scamRecord.id, postCallContent)

        advanceClocks(1_000L)
        coordinator.postWatcherAlert(
            context = context,
            sourceName = "SMS",
            sender = "0988777666",
            verdict = "SCAM_RISK",
            summary = "Giả danh ngân hàng",
            body = "Vui lòng bấm liên kết xác minh tài khoản ngay.",
        )

        val active = manager.activeNotifications
        assertEquals(4, active.size)

        val blockedChild = active.single { it.id == ScamShieldNotificationPublisher.ID_BLOCKED_CALL }.notification
        val postCallChild = active.single { it.id == ScamShieldNotificationPublisher.ID_POST_CALL }.notification
        val watcherChild = active.single { it.id == ScamShieldNotificationPublisher.ID_WATCHER_ALERT }.notification
        val summary = active.single { it.id == ScamShieldNotificationPublisher.ID_GROUP_SUMMARY }.notification

        assertEquals(ScamShieldNotificationChannel.CALL_ALERTS.id, blockedChild.channelId)
        assertEquals(ScamShieldNotificationChannel.POST_CALL_ALERTS.id, postCallChild.channelId)
        assertEquals(ScamShieldNotificationChannel.WATCHER_ALERTS.id, watcherChild.channelId)

        listOf(blockedChild, postCallChild, watcherChild, summary).forEach { notification ->
            assertEquals(ScamShieldNotificationPublisher.APP_GROUP_KEY, notification.group)
            assertEquals(Notification.GROUP_ALERT_CHILDREN, notification.groupAlertBehavior)
        }

        assertEquals(
            postCallContent.body,
            postCallChild.extras.getCharSequence(Notification.EXTRA_BIG_TEXT)?.toString(),
        )
        assertEquals(
            "\"Vui lòng bấm liên kết xác minh tài khoản ngay.\"\nPhát hiện nguy cơ lừa đảo. Khuyến nghị chặn số này. Chạm để xem chi tiết.",
            watcherChild.extras.getCharSequence(Notification.EXTRA_BIG_TEXT)?.toString(),
        )

        val postCallIntent = shadowOf(postCallChild.contentIntent).savedIntent
        assertEquals(PostCallAnalysisClient.ACTION_OPEN_CALL_DETAIL, postCallIntent.action)
        assertEquals(
            "rec-scam-1",
            postCallIntent.getStringExtra(PostCallAnalysisClient.EXTRA_OPEN_CALL_RECORD_ID),
        )

        assertEquals("3 thông báo", summary.extras.getCharSequence(Notification.EXTRA_SUMMARY_TEXT)?.toString())
        assertEquals(
            "3 thông báo từ ScamShield",
            summary.extras.getCharSequence(Notification.EXTRA_TEXT)?.toString(),
        )
        assertEquals(
            listOf(
                "Cảnh báo SMS lừa đảo: 0988 777 666",
                postCallContent.title,
                "Đã chặn cuộc gọi lừa đảo: 0782513469",
            ),
            summaryLines(summary),
        )

        advanceClocks(1_000L)
        val safeRecord = scamRecord.copy(id = "rec-safe-2", callNumber = "02812345678", verdict = "LOW_RISK")
        coordinator.postPostCallResult(context, safeRecord.id, PostCallNotificationFormatter.format(safeRecord))

        val firstPostCallIntent = shadowOf(
            manager.activeNotifications.single { it.tag == "post_call:rec-scam-1" }.notification.contentIntent,
        ).savedIntent
        val secondPostCallIntent = shadowOf(
            manager.activeNotifications.single { it.tag == "post_call:rec-safe-2" }.notification.contentIntent,
        ).savedIntent
        assertEquals(
            "rec-scam-1",
            firstPostCallIntent.getStringExtra(PostCallAnalysisClient.EXTRA_OPEN_CALL_RECORD_ID),
        )
        assertEquals(
            "rec-safe-2",
            secondPostCallIntent.getStringExtra(PostCallAnalysisClient.EXTRA_OPEN_CALL_RECORD_ID),
        )
    }

    @Test
    fun groupSummaryCapsInboxLinesAtFiveWhileReportingFullCount() {
        val coordinator = newCoordinator()

        for (index in 1..6) {
            advanceClocks(1_000L)
            coordinator.postBlockedCall(context, "090000000$index")
        }

        val summary = manager.activeNotifications
            .single { it.id == ScamShieldNotificationPublisher.ID_GROUP_SUMMARY }
            .notification
        assertEquals("6 thông báo", summary.extras.getCharSequence(Notification.EXTRA_SUMMARY_TEXT)?.toString())
        assertEquals(
            "6 thông báo từ ScamShield",
            summary.extras.getCharSequence(Notification.EXTRA_TEXT)?.toString(),
        )
        assertEquals(
            listOf(
                "Đã chặn cuộc gọi lừa đảo: 0900000006",
                "Đã chặn cuộc gọi lừa đảo: 0900000005",
                "Đã chặn cuộc gọi lừa đảo: 0900000004",
                "Đã chặn cuộc gọi lừa đảo: 0900000003",
                "Đã chặn cuộc gọi lừa đảo: 0900000002",
            ),
            summaryLines(summary),
        )
    }

    @Test
    fun securityExceptionDuringNotifyDoesNotThrowOrPostSummaryOrPoisonCount() {
        var shouldDeny = true
        var notifyCalls = 0
        val coordinator = newCoordinator(
            notifyPoster = { mgr, tag, id, notification ->
                notifyCalls += 1
                if (shouldDeny) {
                    throw SecurityException("POST_NOTIFICATIONS denied")
                }
                mgr.notify(tag, id, notification)
            },
        )

        coordinator.postBlockedCall(context, "0782513469")
        assertEquals(1, notifyCalls)
        assertEquals(0, manager.activeNotifications.size)

        coordinator.postWatcherAlert(context, "ZALO", "Người lạ", "SCAM_RISK", "Nghi lừa đảo", "Chuyển tiền")
        assertEquals(2, notifyCalls)
        assertEquals(0, manager.activeNotifications.size)

        shouldDeny = false
        advanceClocks(200L)
        coordinator.postBlockedCall(context, "0782513469")

        val active = manager.activeNotifications
        assertEquals(2, active.size)
        val child = active.single { it.id == ScamShieldNotificationPublisher.ID_BLOCKED_CALL }.notification
        assertEquals(
            "Đã chặn cuộc gọi lừa đảo",
            child.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString(),
        )
    }

    @Test
    fun blockedCallNotificationFormatterHandlesBlankNumbersAndNonPositiveCounts() {
        assertEquals(
            BlockedCallNotificationContent(
                title = "Đã chặn cuộc gọi lừa đảo",
                body = "Cuộc gọi nằm trong danh sách đen ScamShield.",
            ),
            BlockedCallNotificationFormatter.format("", 1),
        )
        assertEquals(
            BlockedCallNotificationContent(
                title = "Đã chặn cuộc gọi lừa đảo",
                body = "Cuộc gọi nằm trong danh sách đen ScamShield.",
            ),
            BlockedCallNotificationFormatter.format("   ", 0),
        )
        assertEquals(
            BlockedCallNotificationContent(
                title = "Đã chặn cuộc gọi lừa đảo",
                body = "Số 0782513469 nằm trong danh sách đen ScamShield.",
            ),
            BlockedCallNotificationFormatter.format(" 0782513469 ", -4),
        )
        assertEquals(
            BlockedCallNotificationContent(
                title = "Đã chặn cuộc gọi lừa đảo (4 lần)",
                body = "Số 0782513469 nằm trong danh sách đen ScamShield.",
            ),
            BlockedCallNotificationFormatter.format("0782513469", 4),
        )
    }

    @Test
    fun blankBlockedCallNumberFallsBackToUnknownTagAndIncrementsInPlace() {
        val coordinator = newCoordinator()

        coordinator.postBlockedCall(context, "   ")
        advanceClocks(4_000L)
        coordinator.postBlockedCall(context, "")

        val active = manager.activeNotifications
        assertEquals(2, active.size)
        val childSbn = active.single { it.id == ScamShieldNotificationPublisher.ID_BLOCKED_CALL }
        assertEquals("blocked_call:unknown", childSbn.tag)
        assertEquals(
            "Đã chặn cuộc gọi lừa đảo (2 lần)",
            childSbn.notification.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString(),
        )
        assertEquals(
            "Cuộc gọi nằm trong danh sách đen ScamShield.",
            childSbn.notification.extras.getCharSequence(Notification.EXTRA_TEXT)?.toString(),
        )
    }

    @Test
    fun blockedCallNotificationsDeepLinkToBlockedHistoryWithDistinctTargetNumbers() {
        val coordinator = newCoordinator()

        coordinator.postBlockedCall(context, "+84782513469")
        advanceClocks(1_000L)
        coordinator.postBlockedCall(context, "0911222333")

        val active = manager.activeNotifications
        val firstNotification = active.single { it.tag == "blocked_call:0782513469" }.notification
        val secondNotification = active.single { it.tag == "blocked_call:0911222333" }.notification

        val firstIntent = shadowOf(firstNotification.contentIntent).savedIntent
        val secondIntent = shadowOf(secondNotification.contentIntent).savedIntent

        assertEquals(ScamShieldNotificationPublisher.ACTION_OPEN_BLOCKED_HISTORY, firstIntent.action)
        assertTrue(firstIntent.getBooleanExtra(ScamShieldNotificationPublisher.EXTRA_OPEN_BLOCKED_HISTORY, false))
        assertEquals(
            "0782513469",
            firstIntent.getStringExtra(ScamShieldNotificationPublisher.EXTRA_OPEN_BLOCKED_NUMBER),
        )
        assertTrue((firstIntent.flags and Intent.FLAG_ACTIVITY_SINGLE_TOP) != 0)

        assertEquals(ScamShieldNotificationPublisher.ACTION_OPEN_BLOCKED_HISTORY, secondIntent.action)
        assertTrue(secondIntent.getBooleanExtra(ScamShieldNotificationPublisher.EXTRA_OPEN_BLOCKED_HISTORY, false))
        assertEquals(
            "0911222333",
            secondIntent.getStringExtra(ScamShieldNotificationPublisher.EXTRA_OPEN_BLOCKED_NUMBER),
        )
        assertTrue((secondIntent.flags and Intent.FLAG_ACTIVITY_SINGLE_TOP) != 0)
    }

    @Test
    fun publicPublisherPostsGroupedChildAndSummaryEndToEnd() {
        ScamShieldNotificationPublisher.postBlockedCall(context, "+84782513469")
        val summary = manager.activeNotifications
            .single { it.id == ScamShieldNotificationPublisher.ID_GROUP_SUMMARY }
            .notification
        assertTrue(NotificationCompat.isGroupSummary(summary))
        assertEquals("1 thông báo", summary.extras.getCharSequence(Notification.EXTRA_SUMMARY_TEXT)?.toString())
    }

    @Test
    fun blockedOutgoingCallPostsDistinctTagAndVietnameseCopy() {
        ScamShieldNotificationPublisher.postBlockedOutgoingCall(context, "+84782513469")

        val active = manager.activeNotifications
        val childSbn = active.single { it.tag == "blocked_outgoing_call:0782513469" }
        val child = childSbn.notification
        assertNull(child.getLargeIcon())
        assertEquals("Đã chặn cuộc gọi đi", child.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString())
        assertEquals(
            "Số 0782513469 nằm trong danh sách chặn ScamShield. Bạn không thể gọi đi cho số này.",
            child.extras.getCharSequence(Notification.EXTRA_TEXT)?.toString(),
        )
    }

    @Test
    fun groupSummaryKeepsBrandColorAndNewerChildrenSortBeforeOlderOnes() {
        val coordinator = newCoordinator()

        coordinator.postBlockedCall(context, "0782513469")
        advanceClocks(60_000L)
        coordinator.postPostCallResult(
            context = context,
            recordId = "safe-call-1",
            content = PostCallNotificationContent(
                title = "Cuộc gọi an toàn: 0947 979 716",
                body = "Đã phân tích xong cuộc gọi.",
                accentColorArgb = ScamShieldNotificationCoordinator.BRAND_ACCENT_COLOR,
                isAlert = false,
            ),
        )

        val active = manager.activeNotifications
        val summary = active.single { it.id == ScamShieldNotificationPublisher.ID_GROUP_SUMMARY }.notification
        assertEquals(ScamShieldNotificationCoordinator.BRAND_ACCENT_COLOR, summary.color)

        val blockedChild = active.single { it.tag == "blocked_call:0782513469" }.notification
        val safeChild = active.single { it.tag == "post_call:safe-call-1" }.notification
        assertNotNull(blockedChild.sortKey)
        assertNotNull(safeChild.sortKey)
        assertTrue(
            "Expected newer safe notification sortKey (${safeChild.sortKey}) < older blocked sortKey (${blockedChild.sortKey})",
            safeChild.sortKey!! < blockedChild.sortKey!!,
        )
    }

    @Test
    fun historyPrunedNotificationPostsCountAndConfiguredTtlDays() {
        val coordinator = newCoordinator()

        coordinator.postHistoryPruned(context, deletedCount = 0, ttlDays = 7)
        assertTrue(manager.activeNotifications.isEmpty())

        coordinator.postHistoryPruned(context, deletedCount = 4, ttlDays = 7)
        val childSbn = manager.activeNotifications.single {
            it.id == ScamShieldNotificationPublisher.ID_HISTORY_PRUNED
        }
        val child = childSbn.notification
        assertEquals("history_pruned", childSbn.tag)
        assertNull(child.getLargeIcon())
        assertEquals(ScamShieldNotificationCoordinator.BRAND_ACCENT_COLOR, child.color)
        assertEquals("Đã dọn lịch sử cuộc gọi hết hạn", child.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString())
        assertEquals(
            "Đã tự động xóa 4 cuộc gọi cũ hơn 7 ngày theo cài đặt của bạn.",
            child.extras.getCharSequence(Notification.EXTRA_TEXT)?.toString(),
        )
    }

    @Test
    fun watcherAlertNotificationFormatterFormatsSmsAndZaloCleanlyWithoutTechnicalStrings() {
        val longBody =
            "Chúc mừng quý khách trúng thưởng 50 triệu đồng.\nVui lòng bấm vào đường dẫn nhận quà và cung cấp mã OTP ngay lập tức để hoàn tất thủ tục!"
        val smsContent = WatcherAlertNotificationFormatter.format(
            sourceName = "SMS",
            sender = "+84782513469",
            body = longBody,
        )
        assertEquals("Cảnh báo SMS lừa đảo: 0782 513 469", smsContent.title)
        assertFalse(smsContent.title.contains("SCAM_RISK"))
        assertFalse(smsContent.contentText.contains("SCAM_RISK"))
        assertFalse(smsContent.contentText.contains("độ tự tin"))
        assertTrue(smsContent.contentText.contains("...\" · Khuyến nghị chặn số này."))
        assertTrue(smsContent.bigText.endsWith("\nPhát hiện nguy cơ lừa đảo. Khuyến nghị chặn số này. Chạm để xem chi tiết."))
        val preview = WatcherAlertNotificationFormatter.formatBodyPreview(longBody)
        assertTrue(preview.length <= WatcherAlertNotificationFormatter.MAX_PREVIEW_LENGTH)
        assertTrue(preview.endsWith("..."))

        assertEquals(
            "0782 513 469",
            WatcherAlertNotificationFormatter.formatSender("84782513469"),
        )
        assertEquals(
            "0782 513 469",
            WatcherAlertNotificationFormatter.formatSender("0782513469"),
        )
        assertEquals(
            "BCD QUOCGIA",
            WatcherAlertNotificationFormatter.formatSender("  BCD   QUOCGIA "),
        )
        assertEquals(
            "Cảnh báo SMS lừa đảo",
            WatcherAlertNotificationFormatter.format("SMS", "   ", "").title,
        )
        assertEquals(
            "Phát hiện nguy cơ lừa đảo. Khuyến nghị chặn số này. Chạm để xem chi tiết.",
            WatcherAlertNotificationFormatter.format("SMS", "", "   ").contentText,
        )
        assertEquals(
            "Phát hiện nguy cơ lừa đảo. Khuyến nghị chặn số này. Chạm để xem chi tiết.",
            WatcherAlertNotificationFormatter.format("SMS", "", "   ").bigText,
        )

        val zaloContent = WatcherAlertNotificationFormatter.format(
            sourceName = "ZALO",
            sender = "Ku Hiếu",
            body = "Chuyển gấp 5 triệu vào STK 123456 nhé",
        )
        assertEquals("Cảnh báo Zalo lừa đảo: Ku Hiếu", zaloContent.title)
        assertEquals(
            "\"Chuyển gấp 5 triệu vào STK 123456 nhé\" · Chạm để xem chi tiết.",
            zaloContent.contentText,
        )
        assertEquals(
            "\"Chuyển gấp 5 triệu vào STK 123456 nhé\"\nPhát hiện nguy cơ lừa đảo. Chạm để xem chi tiết.",
            zaloContent.bigText,
        )
    }

    @Test
    fun postWatcherAlertUsesFormattedCopyAndDeepLinksToSmsDetailWhenRecordIdPresent() {
        val coordinator = newCoordinator()

        coordinator.postWatcherAlert(
            context = context,
            sourceName = "SMS",
            sender = "+84782513469",
            verdict = "SCAM_RISK",
            summary = "Xử lý trực tiếp tại thiết bị với độ tự tin 98.5%",
            body = "Tài khoản của bạn bị khóa, vui lòng xác minh ngay.",
            recordId = "sms-rec-42",
        )

        val childSbn = manager.activeNotifications.single {
            it.id == ScamShieldNotificationPublisher.ID_WATCHER_ALERT
        }
        assertEquals("watcher_sms:sms-rec-42", childSbn.tag)
        val child = childSbn.notification
        val title = child.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString().orEmpty()
        val text = child.extras.getCharSequence(Notification.EXTRA_TEXT)?.toString().orEmpty()
        val bigText = child.extras.getCharSequence(Notification.EXTRA_BIG_TEXT)?.toString().orEmpty()

        assertEquals("Cảnh báo SMS lừa đảo: 0782 513 469", title)
        assertEquals(
            "\"Tài khoản của bạn bị khóa, vui lòng xác minh ngay.\" · Khuyến nghị chặn số này.",
            text,
        )
        assertEquals(
            "\"Tài khoản của bạn bị khóa, vui lòng xác minh ngay.\"\nPhát hiện nguy cơ lừa đảo. Khuyến nghị chặn số này. Chạm để xem chi tiết.",
            bigText,
        )
        assertFalse(title.contains("SCAM_RISK"))
        assertFalse(text.contains("độ tự tin"))
        assertFalse(bigText.contains("độ tự tin"))

        val launchIntent = shadowOf(child.contentIntent).savedIntent
        assertEquals(ScamShieldNotificationPublisher.ACTION_OPEN_SMS_DETAIL, launchIntent.action)
        assertEquals(
            "sms-rec-42",
            launchIntent.getStringExtra(ScamShieldNotificationPublisher.EXTRA_OPEN_SMS_RECORD_ID),
        )
    }

    @Test
    fun watcherAlertNotificationFormatterFormatsSafeSmsAndSafeZaloWithBrandAccent() {
        val safeSms = WatcherAlertNotificationFormatter.format(
            sourceName = "SMS",
            sender = "+84782513469",
            body = "Hẹn gặp bạn lúc 19h tối nay nhé.",
            verdict = "LOW_RISK",
        )
        assertEquals("Tin nhắn SMS an toàn: 0782 513 469", safeSms.title)
        assertEquals(
            "\"Hẹn gặp bạn lúc 19h tối nay nhé.\" · Chưa phát hiện dấu hiệu lừa đảo.",
            safeSms.contentText,
        )
        assertEquals(
            "\"Hẹn gặp bạn lúc 19h tối nay nhé.\"\nChưa phát hiện dấu hiệu lừa đảo. Chạm để xem chi tiết.",
            safeSms.bigText,
        )
        assertFalse(safeSms.isAlert)
        assertEquals(ScamShieldNotificationCoordinator.BRAND_ACCENT_COLOR, safeSms.accentColorArgb)

        val safeZalo = WatcherAlertNotificationFormatter.format(
            sourceName = "ZALO",
            sender = "Hh",
            body = "Chiều nay 3h họp nhóm ở văn phòng nhé",
            verdict = "SAFE",
        )
        assertEquals("Tin nhắn Zalo an toàn: Hh", safeZalo.title)
        assertTrue(safeZalo.contentText.contains("Chưa phát hiện dấu hiệu lừa đảo"))
        assertFalse(safeZalo.isAlert)
        assertEquals(ScamShieldNotificationCoordinator.BRAND_ACCENT_COLOR, safeZalo.accentColorArgb)

        val blankSafe = WatcherAlertNotificationFormatter.format(
            sourceName = "SMS",
            sender = "   ",
            body = "   ",
            verdict = "HAM",
        )
        assertEquals("Tin nhắn SMS an toàn", blankSafe.title)
        assertEquals("Chưa phát hiện dấu hiệu lừa đảo. Chạm để xem chi tiết.", blankSafe.contentText)
        assertEquals("Chưa phát hiện dấu hiệu lừa đảo. Chạm để xem chi tiết.", blankSafe.bigText)

        val coordinator = newCoordinator()
        coordinator.postWatcherAlert(
            context = context,
            sourceName = "SMS",
            sender = "+84782513469",
            verdict = "LOW_RISK",
            summary = "Tin nhắn bình thường",
            body = "Hẹn gặp bạn lúc 19h tối nay nhé.",
            recordId = "sms-safe-9",
        )
        val safeSbn = manager.activeNotifications.single { it.tag == "watcher_sms:sms-safe-9" }
        assertEquals(ScamShieldNotificationCoordinator.BRAND_ACCENT_COLOR, safeSbn.notification.color)
        assertEquals(
            "Tin nhắn SMS an toàn: 0782 513 469",
            safeSbn.notification.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString(),
        )
        assertTrue(safeSbn.notification.actions.isNullOrEmpty())
    }

    @Test
    fun postCallNotificationAddsBlockActionOnlyForUnblockedScamCallsAndFormatsAutoBlockedCopy() {
        val coordinator = newCoordinator()
        val scamRecord = AnalyzedCallRecord(
            id = "call-1",
            callNumber = "0947979716",
            direction = AnalyzedCallRecord.DIRECTION_INCOMING,
            answeredAtMs = 100_000L,
            endedAtMs = 120_000L,
            durationSec = 20L,
            filename = "scam.m4a",
            audioUri = "content://media/1",
            status = AnalyzedCallRecord.STATUS_COMPLETED,
            verdict = "SCAM_RISK",
        )

        // Scam + not blocked -> has "Chặn số" broadcast action
        coordinator.postPostCallResult(
            context = context,
            recordId = "call-1",
            content = PostCallNotificationFormatter.format(scamRecord),
            callNumber = "0947979716",
            alreadyBlocked = false,
        )
        val scamNotif = manager.activeNotifications.single { it.tag == "post_call:call-1" }.notification
        assertEquals(1, scamNotif.actions?.size)
        val blockAction = scamNotif.actions!![0]
        assertEquals("Chặn số", blockAction.title.toString())
        val blockIntent = shadowOf(blockAction.actionIntent).savedIntent
        assertEquals(NotificationActionReceiver.ACTION_BLOCK_CALL_NUMBER, blockIntent.action)
        assertEquals("0947979716", blockIntent.getStringExtra(NotificationActionReceiver.EXTRA_PHONE_NUMBER))
        assertEquals("post_call:call-1", blockIntent.getStringExtra(NotificationActionReceiver.EXTRA_NOTIFICATION_TAG))
        assertEquals(
            ScamShieldNotificationPublisher.ID_POST_CALL,
            blockIntent.getIntExtra(NotificationActionReceiver.EXTRA_NOTIFICATION_ID, 0),
        )

        // Scam + autoBlocked / alreadyBlocked -> custom body and NO action
        val autoBlockedContent = PostCallNotificationFormatter.format(scamRecord, autoBlocked = true)
        assertEquals(
            "Đã tự động chặn số này trong ScamShield. Chạm để xem chi tiết.",
            autoBlockedContent.body,
        )
        coordinator.postPostCallResult(
            context = context,
            recordId = "call-2",
            content = autoBlockedContent,
            callNumber = "0947979716",
            alreadyBlocked = true,
        )
        val blockedNotif = manager.activeNotifications.single { it.tag == "post_call:call-2" }.notification
        assertTrue(blockedNotif.actions.isNullOrEmpty())

        // Safe -> NO action
        val safeRecord = scamRecord.copy(id = "call-3", verdict = "LOW_RISK")
        coordinator.postPostCallResult(
            context = context,
            recordId = "call-3",
            content = PostCallNotificationFormatter.format(safeRecord),
            callNumber = "0947979716",
            alreadyBlocked = false,
        )
        val safeNotif = manager.activeNotifications.single { it.tag == "post_call:call-3" }.notification
        assertTrue(safeNotif.actions.isNullOrEmpty())
    }

    @Test
    fun smsScamNotificationIncludesUnwatchAndNativeBlockActionsWhileAutoUnwatchedZaloAndSafeOmitThem() {
        registerFakeSmsAppHandler()
        val coordinator = newCoordinator()

        // 1. SMS scam (not auto-unwatched) -> "Bỏ theo dõi" + "Chặn số"
        coordinator.postWatcherAlert(
            context = context,
            sourceName = "SMS",
            sender = "+84782513469",
            verdict = "SCAM_RISK",
            summary = "Lừa đảo",
            body = "Bấm link xác minh ngay",
            recordId = "sms-1",
            canonicalSender = "0782513469",
            autoUnwatched = false,
            accountKey = "user:1",
        )
        val smsNotif = manager.activeNotifications.single { it.tag == "watcher_sms:sms-1" }.notification
        assertEquals(listOf("Bỏ theo dõi", "Chặn số"), smsNotif.actions?.map { it.title.toString() })
        val unwatchIntent = shadowOf(smsNotif.actions!![0].actionIntent).savedIntent
        assertEquals(NotificationActionReceiver.ACTION_UNWATCH_SMS_SENDER, unwatchIntent.action)
        assertEquals("0782513469", unwatchIntent.getStringExtra(NotificationActionReceiver.EXTRA_CANONICAL_SENDER))
        assertEquals("0782 513 469", unwatchIntent.getStringExtra(NotificationActionReceiver.EXTRA_DISPLAY_SENDER))
        assertEquals("user:1", unwatchIntent.getStringExtra(NotificationActionReceiver.EXTRA_ACCOUNT_KEY))
        assertEquals("watcher_sms:sms-1", unwatchIntent.getStringExtra(NotificationActionReceiver.EXTRA_NOTIFICATION_TAG))
        val blockSmsIntent = shadowOf(smsNotif.actions!![1].actionIntent).savedIntent
        assertEquals(Intent.ACTION_SENDTO, blockSmsIntent.action)
        assertEquals("smsto", blockSmsIntent.data?.scheme)
        assertEquals("+84782513469", blockSmsIntent.data?.encodedSchemeSpecificPart)

        // 1b. Alphanumeric brandname scam -> omits broken smsto: "Chặn số" button, keeps "Bỏ theo dõi"
        coordinator.postWatcherAlert(
            context = context,
            sourceName = "SMS",
            sender = "BCD QUOCGIA",
            verdict = "SCAM_RISK",
            summary = "Lừa đảo",
            body = "Bấm link nhận hỗ trợ",
            recordId = "sms-brand",
            canonicalSender = "BCD QUOCGIA",
            autoUnwatched = false,
        )
        val brandNotif = manager.activeNotifications.single { it.tag == "watcher_sms:sms-brand" }.notification
        assertEquals(listOf("Bỏ theo dõi"), brandNotif.actions?.map { it.title.toString() })

        // 2. SMS scam (auto-unwatched) -> only "Chặn số", text includes auto-unwatch message
        coordinator.postWatcherAlert(
            context = context,
            sourceName = "SMS",
            sender = "0988777666",
            verdict = "SCAM_RISK",
            summary = "Lừa đảo",
            body = "Trúng thưởng 50 triệu",
            recordId = "sms-2",
            canonicalSender = "0988777666",
            autoUnwatched = true,
        )
        val autoSmsNotif = manager.activeNotifications.single { it.tag == "watcher_sms:sms-2" }.notification
        assertEquals(listOf("Chặn số"), autoSmsNotif.actions?.map { it.title.toString() })
        assertTrue(
            autoSmsNotif.extras.getCharSequence(Notification.EXTRA_TEXT)?.toString().orEmpty()
                .contains("Đã tự động bỏ theo dõi số này. Khuyến nghị chặn số này."),
        )
        assertTrue(
            autoSmsNotif.extras.getCharSequence(Notification.EXTRA_BIG_TEXT)?.toString().orEmpty()
                .contains("Đã tự động bỏ theo dõi số này. Khuyến nghị chặn số này."),
        )

        // 3. Zalo scam -> no actions, no "Khuyến nghị chặn số này."
        coordinator.postWatcherAlert(
            context = context,
            sourceName = "ZALO",
            sender = "Người lạ Zalo",
            verdict = "SCAM_RISK",
            summary = "Lừa đảo",
            body = "Chuyển tiền gấp",
            recordId = "zalo-1",
            canonicalSender = "ZALO:NGƯỜI LẠ ZALO",
            autoUnwatched = false,
        )
        val zaloNotif = manager.activeNotifications.single { it.tag == "watcher_sms:zalo-1" }.notification
        assertTrue(zaloNotif.actions.isNullOrEmpty())
        assertFalse(
            zaloNotif.extras.getCharSequence(Notification.EXTRA_BIG_TEXT)?.toString().orEmpty()
                .contains("Khuyến nghị chặn số này."),
        )
    }

    @Test
    fun postSmsDigestFormatsCountsAccentAndDeepLinksToSmsAnalysis() {
        val coordinator = newCoordinator()

        coordinator.postSmsDigest(
            context = context,
            interval = SmsNotificationInterval.FOUR_HOURS,
            totalCount = 5,
            scamCount = 2,
            safeCount = 3,
        )
        val scamDigestSbn = manager.activeNotifications.single {
            it.id == ScamShieldNotificationPublisher.ID_SMS_DIGEST
        }
        val scamDigest = scamDigestSbn.notification
        assertEquals("sms_digest", scamDigestSbn.tag)
        assertEquals("Tổng hợp phân tích tin nhắn", scamDigest.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString())
        assertEquals(
            "Đã phân tích 5 tin nhắn trong 4 giờ qua (2 nguy cơ lừa đảo, 3 an toàn). Chạm để xem chi tiết.",
            scamDigest.extras.getCharSequence(Notification.EXTRA_TEXT)?.toString(),
        )
        assertEquals(ScamShieldNotificationCoordinator.ALERT_ACCENT_COLOR, scamDigest.color)
        val intent = shadowOf(scamDigest.contentIntent).savedIntent
        assertEquals(ScamShieldNotificationPublisher.ACTION_OPEN_SMS_ANALYSIS, intent.action)
        assertTrue(intent.getBooleanExtra(ScamShieldNotificationPublisher.EXTRA_OPEN_SMS_ANALYSIS, false))

        // Safe-only digest uses brand accent and omits scam breakdown
        coordinator.postSmsDigest(
            context = context,
            interval = SmsNotificationInterval.ONE_DAY,
            totalCount = 3,
            scamCount = 0,
            safeCount = 3,
        )
        val safeDigest = manager.activeNotifications.single {
            it.id == ScamShieldNotificationPublisher.ID_SMS_DIGEST
        }.notification
        assertEquals(
            "Đã phân tích 3 tin nhắn trong 1 ngày qua (3 an toàn). Chạm để xem chi tiết.",
            safeDigest.extras.getCharSequence(Notification.EXTRA_TEXT)?.toString(),
        )
        assertEquals(ScamShieldNotificationCoordinator.BRAND_ACCENT_COLOR, safeDigest.color)
    }

    @Test
    fun notificationActionReceiverBlocksCallUnwatchesSmsCancelsNotificationsAndRefreshesSummary() {
        val callDb = Room.inMemoryDatabaseBuilder(context, CallScreeningDatabase::class.java)
            .allowMainThreadQueries()
            .build()
        val smsDb = Room.inMemoryDatabaseBuilder(context, SmsAnalysisDatabase::class.java)
            .allowMainThreadQueries()
            .build()
        val callRepo = CallScreeningRepository(
            context = context,
            database = callDb,
            legacyPrefsName = "test_notify_action_call_legacy",
            legacyAnalyzedPrefsName = "test_notify_action_call_v3",
            legacyAnalyzedV2PrefsName = "test_notify_action_call_v2",
        )
        val smsRepo = SmsAnalysisRepository(database = smsDb)
        CallScreeningRepository.setInstanceForTesting(callRepo)
        SmsAnalysisRepository.setInstanceForTesting(smsRepo)
        NotificationActionReceiver.actionExecutor = Executor { runnable -> runnable.run() }
        NotificationActionReceiver.blockReadinessProvider = { CallBlockReadiness.READY }

        try {
            assertTrue(callRepo.setActiveAccount("user:1"))
            assertTrue(callRepo.saveConfig(enabled = false, blacklist = emptyList()))
            assertTrue(smsRepo.setActiveAccount("user:1"))
            smsRepo.addWatchedSenders(listOf(WatchedSenderInput("0988777666")))

            // Post both a call scam notification and an SMS scam notification
            val scamCall = AnalyzedCallRecord(
                id = "act-call-1",
                callNumber = "0947979716",
                direction = AnalyzedCallRecord.DIRECTION_INCOMING,
                answeredAtMs = 100_000L,
                endedAtMs = 120_000L,
                durationSec = 20L,
                filename = "scam.m4a",
                audioUri = "content://media/1",
                status = AnalyzedCallRecord.STATUS_COMPLETED,
                verdict = "SCAM_RISK",
            )
            ScamShieldNotificationPublisher.postPostCallResult(
                context = context,
                recordId = scamCall.id,
                content = PostCallNotificationFormatter.format(scamCall),
                callNumber = "0947979716",
                alreadyBlocked = false,
            )
            ScamShieldNotificationPublisher.postWatcherAlert(
                context = context,
                sourceName = "SMS",
                sender = "0988777666",
                verdict = "SCAM_RISK",
                summary = "Lừa đảo",
                body = "Chuyển tiền ngay",
                recordId = "act-sms-1",
                canonicalSender = "0988777666",
                autoUnwatched = false,
            )
            assertEquals(3, manager.activeNotifications.size) // 2 children + 1 group summary

            val receiver = NotificationActionReceiver()

            // Trigger "Chặn số" on call notification
            val callActionIntent = shadowOf(
                manager.activeNotifications.single { it.tag == "post_call:act-call-1" }
                    .notification.actions!![0].actionIntent,
            ).savedIntent
            receiver.onReceive(context, callActionIntent)
            ShadowLooper.idleMainLooper()

            assertTrue(callRepo.isNumberBlocked("0947979716"))
            assertTrue(callRepo.loadConfig().enabled)
            assertNull(manager.activeNotifications.firstOrNull { it.tag == "post_call:act-call-1" })
            // Group summary remains with 1 remaining child
            assertEquals(2, manager.activeNotifications.size)
            val remainingSummary = manager.activeNotifications.single {
                it.id == ScamShieldNotificationPublisher.ID_GROUP_SUMMARY
            }.notification
            assertEquals("1 thông báo", remainingSummary.extras.getCharSequence(Notification.EXTRA_SUMMARY_TEXT)?.toString())
            assertEquals("Đã chặn số 0947 979 716 trong ScamShield.", ShadowToast.getTextOfLatestToast())

            // Trigger "Bỏ theo dõi" on SMS notification
            val smsActionIntent = shadowOf(
                manager.activeNotifications.single { it.tag == "watcher_sms:act-sms-1" }
                    .notification.actions!![0].actionIntent,
            ).savedIntent
            receiver.onReceive(context, smsActionIntent)
            ShadowLooper.idleMainLooper()

            assertNull(smsRepo.isWatchedSmsSender("0988777666"))
            // Last child cancelled -> group summary is also cancelled!
            assertTrue(manager.activeNotifications.isEmpty())
            assertEquals("Đã bỏ theo dõi SMS từ 0988 777 666.", ShadowToast.getTextOfLatestToast())
        } finally {
            NotificationActionReceiver.resetExecutorForTesting()
            CallScreeningRepository.setInstanceForTesting(null)
            SmsAnalysisRepository.setInstanceForTesting(null)
            callDb.close()
            smsDb.close()
        }
    }

    @Test
    fun postCallNotificationFormatterReflectsBlockReadinessWhenAutoBlocked() {
        val scamRecord = AnalyzedCallRecord(
            id = "call-readiness-1",
            callNumber = "0947979716",
            direction = AnalyzedCallRecord.DIRECTION_INCOMING,
            answeredAtMs = 100_000L,
            endedAtMs = 120_000L,
            durationSec = 20L,
            filename = "scam.m4a",
            audioUri = "content://media/1",
            status = AnalyzedCallRecord.STATUS_COMPLETED,
            verdict = "SCAM_RISK",
        )

        assertEquals(
            "Đã tự động chặn số này trong ScamShield. Chạm để xem chi tiết.",
            PostCallNotificationFormatter.format(
                entry = scamRecord,
                autoBlocked = true,
                blockReadiness = CallBlockReadiness.READY,
            ).body,
        )
        assertEquals(
            "Đã thêm vào danh sách chặn. Mở ScamShield để bật quyền Chặn cuộc gọi.",
            PostCallNotificationFormatter.format(
                entry = scamRecord,
                autoBlocked = true,
                blockReadiness = CallBlockReadiness.MISSING_SCREENING_ROLE,
            ).body,
        )
        assertEquals(
            "Đã thêm vào danh sách chặn. Cấp quyền Danh bạ trong ScamShield để chặn cả số đã lưu.",
            PostCallNotificationFormatter.format(
                entry = scamRecord,
                autoBlocked = true,
                blockReadiness = CallBlockReadiness.MISSING_CONTACTS_PERMISSION,
            ).body,
        )
        assertEquals(
            "Đã thêm vào danh sách chặn. Thiết bị này chưa hỗ trợ tự động chặn cuộc gọi.",
            PostCallNotificationFormatter.format(
                entry = scamRecord,
                autoBlocked = true,
                blockReadiness = CallBlockReadiness.UNAVAILABLE,
            ).body,
        )
        assertEquals(
            "Đã phân tích xong cuộc gọi. Phát hiện nguy cơ lừa đảo. Chạm để xem chi tiết.",
            PostCallNotificationFormatter.format(
                entry = scamRecord,
                autoBlocked = false,
                blockReadiness = CallBlockReadiness.MISSING_SCREENING_ROLE,
            ).body,
        )
    }

    @Test
    fun notificationActionReceiverShowsHonestToastForEachBlockReadinessState() {
        val callDb = Room.inMemoryDatabaseBuilder(context, CallScreeningDatabase::class.java)
            .allowMainThreadQueries()
            .build()
        val callRepo = CallScreeningRepository(
            context = context,
            database = callDb,
            legacyPrefsName = "test_notify_readiness_call_legacy",
            legacyAnalyzedPrefsName = "test_notify_readiness_call_v3",
            legacyAnalyzedV2PrefsName = "test_notify_readiness_call_v2",
        )
        CallScreeningRepository.setInstanceForTesting(callRepo)
        NotificationActionReceiver.actionExecutor = Executor { runnable -> runnable.run() }

        try {
            assertTrue(callRepo.setActiveAccount("user:1"))
            val receiver = NotificationActionReceiver()
            val cases = listOf(
                Triple(
                    CallBlockReadiness.READY,
                    "0947979716",
                    "Đã chặn số 0947 979 716 trong ScamShield.",
                ),
                Triple(
                    CallBlockReadiness.MISSING_SCREENING_ROLE,
                    "0988111222",
                    "Đã thêm 0988 111 222 vào danh sách chặn. Hãy bật quyền Chặn cuộc gọi trong ScamShield.",
                ),
                Triple(
                    CallBlockReadiness.MISSING_CONTACTS_PERMISSION,
                    "0977333444",
                    "Đã chặn số 0977 333 444. Cấp quyền Danh bạ trong ScamShield để chặn cả số đã lưu.",
                ),
                Triple(
                    CallBlockReadiness.UNAVAILABLE,
                    "0966555444",
                    "Đã lưu 0966 555 444 vào danh sách chặn. Thiết bị này chưa hỗ trợ tự động chặn cuộc gọi.",
                ),
            )

            for ((readiness, phone, expectedToast) in cases) {
                NotificationActionReceiver.blockReadinessProvider = { readiness }
                val intent = Intent(context, NotificationActionReceiver::class.java).apply {
                    action = NotificationActionReceiver.ACTION_BLOCK_CALL_NUMBER
                    putExtra(NotificationActionReceiver.EXTRA_PHONE_NUMBER, phone)
                    putExtra(NotificationActionReceiver.EXTRA_ACCOUNT_KEY, "user:1")
                }
                receiver.onReceive(context, intent)
                ShadowLooper.idleMainLooper()

                assertTrue(callRepo.isNumberBlocked(phone))
                assertEquals(expectedToast, ShadowToast.getTextOfLatestToast())
            }
        } finally {
            NotificationActionReceiver.resetExecutorForTesting()
            CallScreeningRepository.setInstanceForTesting(null)
            callDb.close()
        }
    }

    @Test
    fun notificationActionReceiverRejectsStaleCrossAccountActionsAndReportsAlreadyUnwatchedHonestly() {
        val callDb = Room.inMemoryDatabaseBuilder(context, CallScreeningDatabase::class.java)
            .allowMainThreadQueries()
            .build()
        val smsDb = Room.inMemoryDatabaseBuilder(context, SmsAnalysisDatabase::class.java)
            .allowMainThreadQueries()
            .build()
        val callRepo = CallScreeningRepository(
            context = context,
            database = callDb,
            legacyPrefsName = "test_notify_xacc_call_legacy",
            legacyAnalyzedPrefsName = "test_notify_xacc_call_v3",
            legacyAnalyzedV2PrefsName = "test_notify_xacc_call_v2",
        )
        val smsRepo = SmsAnalysisRepository(database = smsDb)
        CallScreeningRepository.setInstanceForTesting(callRepo)
        SmsAnalysisRepository.setInstanceForTesting(smsRepo)
        NotificationActionReceiver.actionExecutor = Executor { runnable -> runnable.run() }

        try {
            assertTrue(callRepo.setActiveAccount("user:2"))
            assertTrue(smsRepo.setActiveAccount("user:2"))
            smsRepo.addWatchedSenders(listOf(WatchedSenderInput("0988777666")))

            val receiver = NotificationActionReceiver()
            // Stale notification from user:1 must NOT block on user:2
            val staleCallIntent = Intent(context, NotificationActionReceiver::class.java).apply {
                action = NotificationActionReceiver.ACTION_BLOCK_CALL_NUMBER
                putExtra(NotificationActionReceiver.EXTRA_PHONE_NUMBER, "0947979716")
                putExtra(NotificationActionReceiver.EXTRA_ACCOUNT_KEY, "user:1")
            }
            receiver.onReceive(context, staleCallIntent)
            ShadowLooper.idleMainLooper()
            assertFalse(callRepo.isNumberBlocked("0947979716", "user:2"))
            assertEquals(
                "Phiên đăng nhập đã thay đổi. Vui lòng thực hiện trong ScamShield.",
                ShadowToast.getTextOfLatestToast(),
            )

            // Stale SMS unwatch from user:1 must NOT unwatch on user:2
            val staleSmsIntent = Intent(context, NotificationActionReceiver::class.java).apply {
                action = NotificationActionReceiver.ACTION_UNWATCH_SMS_SENDER
                putExtra(NotificationActionReceiver.EXTRA_CANONICAL_SENDER, "0988777666")
                putExtra(NotificationActionReceiver.EXTRA_ACCOUNT_KEY, "user:1")
            }
            receiver.onReceive(context, staleSmsIntent)
            ShadowLooper.idleMainLooper()
            assertNotNull(smsRepo.isWatchedSmsSender("0988777666", "user:2"))

            // Unwatching an already-unwatched sender on active account reports honest toast
            val alreadyUnwatchedIntent = Intent(context, NotificationActionReceiver::class.java).apply {
                action = NotificationActionReceiver.ACTION_UNWATCH_SMS_SENDER
                putExtra(NotificationActionReceiver.EXTRA_CANONICAL_SENDER, "0911222333")
                putExtra(NotificationActionReceiver.EXTRA_DISPLAY_SENDER, "0911 222 333")
                putExtra(NotificationActionReceiver.EXTRA_ACCOUNT_KEY, "user:2")
            }
            receiver.onReceive(context, alreadyUnwatchedIntent)
            ShadowLooper.idleMainLooper()
            assertEquals("Đầu số 0911 222 333 đã được bỏ theo dõi.", ShadowToast.getTextOfLatestToast())
        } finally {
            NotificationActionReceiver.resetExecutorForTesting()
            CallScreeningRepository.setInstanceForTesting(null)
            SmsAnalysisRepository.setInstanceForTesting(null)
            callDb.close()
            smsDb.close()
        }
    }

    @Test
    fun cancelAndRefreshGroupSummaryExcludesCancelledChildEvenUnderSimulatedNmsLag() {
        val postedSummaryCount = mutableListOf<Int>()
        // Simulate NMS async cancel lag: activeNotificationsProvider keeps returning the cancelled child
        val staleChild = ActiveNotificationSnapshot(
            tag = "post_call:lag-1",
            id = ScamShieldNotificationPublisher.ID_POST_CALL,
            groupKey = ScamShieldNotificationPublisher.APP_GROUP_KEY,
            isGroupSummary = false,
            whenMs = wallClock.get(),
            title = "Cảnh báo cuộc gọi lừa đảo",
            text = "body",
            summaryLine = "Cảnh báo cuộc gọi lừa đảo",
            blockedCount = 0,
            postSequence = 1L,
        )
        val coordinator = newCoordinator(
            activeNotificationsProvider = { listOf(staleChild) },
            notifyPoster = { mgr, tag, id, notif ->
                if (id == ScamShieldNotificationPublisher.ID_GROUP_SUMMARY) {
                    postedSummaryCount.add(id)
                }
                mgr.notify(tag, id, notif)
            },
        )

        coordinator.cancelAndRefreshGroupSummary(
            context = context,
            tag = "post_call:lag-1",
            notificationId = ScamShieldNotificationPublisher.ID_POST_CALL,
        )

        // Because the only child was excluded despite NMS lag, group summary must NOT be re-posted
        assertTrue(postedSummaryCount.isEmpty())
    }

    @Test
    fun postCallAutoBlockSkipsAlreadyBlockedInvalidNumbersAndAccountMismatch() {
        val callDb = Room.inMemoryDatabaseBuilder(context, CallScreeningDatabase::class.java)
            .allowMainThreadQueries()
            .build()
        val callRepo = CallScreeningRepository(
            context = context,
            database = callDb,
            legacyPrefsName = "test_postcall_autoblock_legacy",
            legacyAnalyzedPrefsName = "test_postcall_autoblock_v3",
            legacyAnalyzedV2PrefsName = "test_postcall_autoblock_v2",
        )
        try {
            assertTrue(callRepo.setActiveAccount("user:1"))
            assertTrue(callRepo.setAutoBlockOnScam(true, "user:1"))
            assertEquals(true, callRepo.setNumberBlocked("0947979716", blocked = true, accountKey = "user:1"))

            // 1. Already blocked scam call must NOT report "Đã tự động chặn" again
            val alreadyBlockedRecord = AnalyzedCallRecord(
                id = "call-already-blocked",
                callNumber = "0947979716",
                direction = AnalyzedCallRecord.DIRECTION_INCOMING,
                answeredAtMs = 100_000L,
                endedAtMs = 120_000L,
                durationSec = 20L,
                filename = "scam.m4a",
                audioUri = "content://media/1",
                status = AnalyzedCallRecord.STATUS_COMPLETED,
                verdict = "SCAM_RISK",
            )
            PostCallAnalysisClient.handleCompletedCallNotificationAndAutoBlock(
                appContext = context,
                accountKey = "user:1",
                completed = alreadyBlockedRecord,
                repository = callRepo,
                readinessProvider = { CallBlockReadiness.READY },
            )
            val alreadyBlockedNotif = manager.activeNotifications.single {
                it.tag == "post_call:call-already-blocked"
            }.notification
            assertEquals(
                "Đã phân tích xong cuộc gọi. Phát hiện nguy cơ lừa đảo. Chạm để xem chi tiết.",
                alreadyBlockedNotif.extras.getCharSequence(Notification.EXTRA_TEXT)?.toString(),
            )
            assertTrue(alreadyBlockedNotif.actions.isNullOrEmpty())

            // 2. Invalid/Unknown caller number does not auto-block or add block action
            val unknownRecord = alreadyBlockedRecord.copy(id = "call-unknown-num", callNumber = "Unknown")
            PostCallAnalysisClient.handleCompletedCallNotificationAndAutoBlock(
                appContext = context,
                accountKey = "user:1",
                completed = unknownRecord,
                repository = callRepo,
                readinessProvider = { CallBlockReadiness.READY },
            )
            val unknownNotif = manager.activeNotifications.single {
                it.tag == "post_call:call-unknown-num"
            }.notification
            assertTrue(unknownNotif.actions.isNullOrEmpty())

            // 3. Account mismatch skips both auto-block and notification
            val otherAccRecord = alreadyBlockedRecord.copy(id = "call-other-acc", callNumber = "0988777666")
            PostCallAnalysisClient.handleCompletedCallNotificationAndAutoBlock(
                appContext = context,
                accountKey = "user:2",
                completed = otherAccRecord,
                repository = callRepo,
                readinessProvider = { CallBlockReadiness.READY },
            )
            assertFalse(callRepo.isNumberBlocked("0988777666", "user:1"))
            assertNull(manager.activeNotifications.firstOrNull { it.tag == "post_call:call-other-acc" })
        } finally {
            callDb.close()
        }
    }

    @Test
    fun postCallerIdPostsHighPriorityBlacklistWithQuickBlockActionForLoggedInUserAndNoActionForGuest() {
        val coordinator = newCoordinator()
        val blacklistMatch = CallerIdMatch.Blacklist(
            canonicalNumber = "0901234567",
            displayNumber = "+84901234567",
            categoryName = "Giả mạo công an",
            warningCount = 15L,
        )

        // Logged-in user: includes "Chặn số này" quick action
        val loggedInContent = CallerIdDisplayFormatter.format(blacklistMatch, canBlock = true)
        coordinator.postCallerId(
            context = context,
            canonicalNumber = blacklistMatch.canonicalNumber,
            displayNumber = blacklistMatch.displayNumber,
            content = loggedInContent,
            accountKey = "user:42",
        )

        val channel = manager.getNotificationChannel(ScamShieldNotificationChannel.CALLER_ID_ALERTS.id)
        assertNotNull(channel)
        assertEquals("ScamShield Nhận diện cuộc gọi", channel!!.name.toString())
        assertEquals(NotificationManager.IMPORTANCE_HIGH, channel.importance)

        val loggedInSbn = manager.activeNotifications.single {
            it.id == ScamShieldNotificationPublisher.ID_CALLER_ID && it.tag == "caller_id:0901234567"
        }
        val loggedInNotif = loggedInSbn.notification
        assertEquals(ScamShieldNotificationChannel.CALLER_ID_ALERTS.id, loggedInNotif.channelId)
        assertEquals(Notification.CATEGORY_CALL, loggedInNotif.category)
        assertEquals(Notification.VISIBILITY_PUBLIC, loggedInNotif.visibility)
        assertEquals(CallerIdDisplayFormatter.BLACKLIST_ACCENT_COLOR, loggedInNotif.color)
        assertEquals(
            "Số điện thoại có nguy cơ lừa đảo",
            loggedInNotif.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString(),
        )
        assertEquals(
            "0901 234 567 · Giả mạo công an · 15 báo cáo · Nhận diện bởi ScamShield",
            loggedInNotif.extras.getCharSequence(Notification.EXTRA_TEXT)?.toString(),
        )
        assertEquals(1, loggedInNotif.actions.size)
        assertEquals("Chặn số này", loggedInNotif.actions[0].title.toString())
        val actionIntent = shadowOf(loggedInNotif.actions[0].actionIntent).savedIntent
        assertEquals(NotificationActionReceiver.ACTION_BLOCK_CALL_NUMBER, actionIntent.action)
        assertEquals("+84901234567", actionIntent.getStringExtra(NotificationActionReceiver.EXTRA_PHONE_NUMBER))
        assertEquals("user:42", actionIntent.getStringExtra(NotificationActionReceiver.EXTRA_ACCOUNT_KEY))
        assertEquals("caller_id:0901234567", actionIntent.getStringExtra(NotificationActionReceiver.EXTRA_NOTIFICATION_TAG))
        assertEquals(
            ScamShieldNotificationPublisher.ID_CALLER_ID,
            actionIntent.getIntExtra(NotificationActionReceiver.EXTRA_NOTIFICATION_ID, 0),
        )

        // Guest user: no block action attached
        val guestContent = CallerIdDisplayFormatter.format(
            blacklistMatch.copy(canonicalNumber = "0909998888", displayNumber = "0909998888"),
            canBlock = false,
        )
        coordinator.postCallerId(
            context = context,
            canonicalNumber = "0909998888",
            displayNumber = "0909998888",
            content = guestContent,
            accountKey = null,
        )
        val guestNotif = manager.activeNotifications.single {
            it.tag == "caller_id:0909998888"
        }.notification
        assertTrue(guestNotif.actions.isNullOrEmpty())
    }

    @Test
    fun postCallerIdPostsNavyBlueVerifiedWhitelistNotificationWithoutBlockAction() {
        val coordinator = newCoordinator()
        val whitelistMatch = CallerIdMatch.Whitelist(
            canonicalNumber = "1900545413",
            displayNumber = "1900545413",
            organizationName = "Vietcombank",
            brandName = "VCB",
        )
        val content = CallerIdDisplayFormatter.format(whitelistMatch, canBlock = true)

        coordinator.postCallerId(
            context = context,
            canonicalNumber = whitelistMatch.canonicalNumber,
            displayNumber = whitelistMatch.displayNumber,
            content = content,
            accountKey = "user:42",
        )

        val sbn = manager.activeNotifications.single {
            it.id == ScamShieldNotificationPublisher.ID_CALLER_ID && it.tag == "caller_id:1900545413"
        }
        val notif = sbn.notification
        assertEquals(ScamShieldNotificationChannel.CALLER_ID_ALERTS.id, notif.channelId)
        assertEquals(Notification.CATEGORY_CALL, notif.category)
        assertEquals(Notification.VISIBILITY_PUBLIC, notif.visibility)
        assertEquals(CallerIdDisplayFormatter.WHITELIST_ACCENT_COLOR, notif.color)
        assertEquals("Đã xác minh: Vietcombank", notif.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString())
        assertEquals(
            "1900545413 · Đã xác minh · Nhận diện bởi ScamShield",
            notif.extras.getCharSequence(Notification.EXTRA_TEXT)?.toString(),
        )
        assertTrue(notif.actions.isNullOrEmpty())

        val summary = manager.activeNotifications.single {
            it.id == ScamShieldNotificationPublisher.ID_GROUP_SUMMARY
        }.notification
        assertEquals(ScamShieldNotificationChannel.CALLER_ID_ALERTS.id, summary.channelId)
    }

    @Test
    fun postCallerIdNormalizesTagRequiresAuthAndNotificationBlockDismissesRingingOverlay() {
        val coordinator = newCoordinator()
        val match = CallerIdMatch.Blacklist(
            canonicalNumber = "0901234567",
            displayNumber = "+84 901 234 567",
            categoryName = "Giả mạo công an",
            warningCount = 6L,
        )
        val content = CallerIdDisplayFormatter.format(match, canBlock = true)

        // Pass non-canonical raw string as canonicalNumber -> normalized defensively
        coordinator.postCallerId(
            context = context,
            canonicalNumber = "+84 901 234 567",
            displayNumber = "+84 901 234 567",
            content = content,
            accountKey = "user:1",
        )
        val sbn = manager.activeNotifications.single {
            it.id == ScamShieldNotificationPublisher.ID_CALLER_ID && it.tag == "caller_id:0901234567"
        }
        assertEquals(1, sbn.notification.actions.size)
        assertTrue(sbn.notification.actions[0].isAuthenticationRequired)

        // Blocking from Caller ID notification dismisses active ringing overlay
        val callDb = Room.inMemoryDatabaseBuilder(context, CallScreeningDatabase::class.java)
            .allowMainThreadQueries()
            .build()
        val callRepo = CallScreeningRepository(
            context = context,
            database = callDb,
            legacyPrefsName = "test_callerid_notif_block_legacy",
            legacyAnalyzedPrefsName = "test_callerid_notif_block_v3",
            legacyAnalyzedV2PrefsName = "test_callerid_notif_block_v2",
        )
        CallScreeningRepository.setInstanceForTesting(callRepo)
        NotificationActionReceiver.actionExecutor = Executor { runnable -> runnable.run() }
        NotificationActionReceiver.blockReadinessProvider = { CallBlockReadiness.READY }
        CallerIdCoordinator.resetForTesting()
        CallerIdDirectoryStore.resetForTesting(context)
        var overlayDismissed = 0
        CallerIdCoordinator.executor = Executor { runnable -> runnable.run() }
        CallerIdCoordinator.overlayPresenter = { _, _, _, _, _ -> true }
        CallerIdCoordinator.overlayDismisser = { overlayDismissed += 1 }
        CallerIdCoordinator.notificationPoster = { _, _, _, _, _ -> }

        try {
            assertTrue(callRepo.setActiveAccount("user:1"))
            CallerIdDirectoryStore.saveDirectory(
                context,
                CallerIdDirectorySnapshot(
                    blacklistByCanonical = mapOf("0901234567" to match),
                    whitelistByCanonical = emptyMap(),
                    syncedAtMs = System.currentTimeMillis(),
                ),
            )
            CallerIdCoordinator.onIncomingCall(context, "+84901234567")
            assertTrue(CallerIdCoordinator.currentStateForTesting() is CallerIdCoordinator.RingingState.Ringing)

            val blockIntent = shadowOf(sbn.notification.actions[0].actionIntent).savedIntent
            NotificationActionReceiver().onReceive(context, blockIntent)
            ShadowLooper.idleMainLooper()

            assertTrue(callRepo.isNumberBlocked("0901234567", "user:1"))
            assertEquals(CallerIdCoordinator.RingingState.Idle, CallerIdCoordinator.currentStateForTesting())
            assertEquals(1, overlayDismissed)
        } finally {
            CallerIdCoordinator.resetForTesting()
            CallerIdDirectoryStore.resetForTesting(context)
            NotificationActionReceiver.resetExecutorForTesting()
            CallScreeningRepository.setInstanceForTesting(null)
            callDb.close()
        }
    }
}
