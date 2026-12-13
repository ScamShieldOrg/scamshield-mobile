package com.scamshield.scamshield_mobile.notifications

import android.app.Notification
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import androidx.core.app.NotificationCompat
import androidx.test.core.app.ApplicationProvider
import com.scamshield.scamshield_mobile.voip.AnalyzedCallRecord
import com.scamshield.scamshield_mobile.voip.PostCallAnalysisClient
import com.scamshield.scamshield_mobile.voip.PostCallNotificationContent
import com.scamshield.scamshield_mobile.voip.PostCallNotificationFormatter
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
        nmsLagWindowMs: Long = ScamShieldNotificationCoordinator.DEFAULT_NMS_LAG_WINDOW_MS,
        nmsInitialEnqueueWindowMs: Long = ScamShieldNotificationCoordinator.DEFAULT_NMS_INITIAL_ENQUEUE_WINDOW_MS,
    ): ScamShieldNotificationCoordinator {
        return ScamShieldNotificationCoordinator(
            wallClockMs = { wallClock.get() },
            elapsedClockMs = { elapsedClock.get() },
            activeNotificationsProvider = activeNotificationsProvider,
            notifyPoster = notifyPoster,
            nmsLagWindowMs = nmsLagWindowMs,
            nmsInitialEnqueueWindowMs = nmsInitialEnqueueWindowMs,
        )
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
            "\"Vui lòng bấm liên kết xác minh tài khoản ngay.\"\nPhát hiện nguy cơ lừa đảo. Chạm để xem chi tiết.",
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
        assertTrue(smsContent.contentText.contains("...\" · Chạm để xem chi tiết."))
        assertTrue(smsContent.bigText.endsWith("\nPhát hiện nguy cơ lừa đảo. Chạm để xem chi tiết."))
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
            "Phát hiện nguy cơ lừa đảo. Chạm để xem chi tiết.",
            WatcherAlertNotificationFormatter.format("SMS", "", "   ").contentText,
        )
        assertEquals(
            "Phát hiện nguy cơ lừa đảo. Chạm để xem chi tiết.",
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
            "\"Tài khoản của bạn bị khóa, vui lòng xác minh ngay.\" · Chạm để xem chi tiết.",
            text,
        )
        assertEquals(
            "\"Tài khoản của bạn bị khóa, vui lòng xác minh ngay.\"\nPhát hiện nguy cơ lừa đảo. Chạm để xem chi tiết.",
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
    }
}
