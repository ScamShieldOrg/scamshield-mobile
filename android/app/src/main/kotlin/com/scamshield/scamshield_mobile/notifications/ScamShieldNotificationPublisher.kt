package com.scamshield.scamshield_mobile.notifications

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import android.util.Log
import androidx.core.app.NotificationCompat
import java.util.Locale
import com.scamshield.scamshield_mobile.MainActivity
import com.scamshield.scamshield_mobile.R
import com.scamshield.scamshield_mobile.call.CallNumberMatcher
import com.scamshield.scamshield_mobile.callerid.CallerIdDisplayContent
import com.scamshield.scamshield_mobile.voip.PostCallAnalysisClient
import com.scamshield.scamshield_mobile.voip.PostCallNotificationContent
import com.scamshield.scamshield_mobile.watcher.MessageFilter
import com.scamshield.scamshield_mobile.watcher.NativeSmsBlockIntents
import com.scamshield.scamshield_mobile.watcher.SmsNotificationInterval

enum class ScamShieldNotificationChannel(
    val id: String,
    val displayName: String,
    val description: String,
    val importance: Int,
) {
    CALL_ALERTS(
        id = "scamshield_call_alerts",
        displayName = "ScamShield Chặn cuộc gọi",
        description = "Thông báo khi ScamShield chặn cuộc gọi từ số trong danh sách chặn",
        importance = NotificationManager.IMPORTANCE_HIGH,
    ),
    POST_CALL_ALERTS(
        id = "scamshield_postcall_alerts",
        displayName = "ScamShield Kết quả phân tích cuộc gọi",
        description = "Thông báo kết quả phân tích bản ghi âm cuộc gọi",
        importance = NotificationManager.IMPORTANCE_HIGH,
    ),
    WATCHER_ALERTS(
        id = "scamshield_watcher_alerts",
        displayName = "ScamShield Cảnh báo tin nhắn",
        description = "Cảnh báo SMS và Zalo nghi ngờ lừa đảo",
        importance = NotificationManager.IMPORTANCE_HIGH,
    ),
    CALLER_ID_ALERTS(
        id = "scamshield_caller_id_alerts",
        displayName = "ScamShield Nhận diện cuộc gọi",
        description = "Thông báo nhận diện số điện thoại lừa đảo hoặc đã xác minh khi có cuộc gọi đến",
        importance = NotificationManager.IMPORTANCE_HIGH,
    ),
}

data class BlockedCallNotificationContent(
    val title: String,
    val body: String,
)

object BlockedCallNotificationFormatter {
    fun format(
        number: String,
        blockedCount: Int,
        isOutgoing: Boolean = false,
    ): BlockedCallNotificationContent {
        val safeCount = blockedCount.coerceAtLeast(1)
        val trimmed = number.trim()
        val title = if (isOutgoing) {
            if (safeCount > 1) {
                "Đã chặn cuộc gọi đi ($safeCount lần)"
            } else {
                "Đã chặn cuộc gọi đi"
            }
        } else if (safeCount > 1) {
            "Đã chặn cuộc gọi lừa đảo ($safeCount lần)"
        } else {
            "Đã chặn cuộc gọi lừa đảo"
        }
        val body = if (isOutgoing) {
            if (trimmed.isNotEmpty()) {
                "Số $trimmed nằm trong danh sách chặn ScamShield. Bạn không thể gọi đi cho số này."
            } else {
                "Số này nằm trong danh sách chặn ScamShield. Bạn không thể gọi đi cho số này."
            }
        } else if (trimmed.isNotEmpty()) {
            "Số $trimmed nằm trong danh sách đen ScamShield."
        } else {
            "Cuộc gọi nằm trong danh sách đen ScamShield."
        }
        return BlockedCallNotificationContent(title = title, body = body)
    }
}

object HistoryPrunedNotificationFormatter {
    fun format(deletedCount: Int, ttlDays: Int): BlockedCallNotificationContent {
        val safeCount = deletedCount.coerceAtLeast(1)
        val safeDays = ttlDays.coerceAtLeast(1)
        return BlockedCallNotificationContent(
            title = "Đã dọn lịch sử cuộc gọi hết hạn",
            body = "Đã tự động xóa $safeCount cuộc gọi cũ hơn $safeDays ngày theo cài đặt của bạn.",
        )
    }
}

data class SmsDigestNotificationContent(
    val title: String,
    val body: String,
    val accentColorArgb: Int,
)

object SmsDigestNotificationFormatter {
    fun format(
        interval: SmsNotificationInterval,
        totalCount: Int,
        scamCount: Int,
        safeCount: Int,
    ): SmsDigestNotificationContent {
        val safeTotal = totalCount.coerceAtLeast(1)
        val safeScam = scamCount.coerceAtLeast(0)
        val safeBenign = safeCount.coerceAtLeast(0)
        val details = buildList {
            if (safeScam > 0) add("$safeScam nguy cơ lừa đảo")
            if (safeBenign > 0) add("$safeBenign an toàn")
        }
        val breakdown = if (details.isNotEmpty()) {
            " (${details.joinToString(", ")})"
        } else {
            ""
        }
        val body = "Đã phân tích $safeTotal tin nhắn trong ${interval.labelVi} qua$breakdown. Chạm để xem chi tiết."
        val accentColor = if (safeScam > 0) {
            ScamShieldNotificationCoordinator.ALERT_ACCENT_COLOR
        } else {
            ScamShieldNotificationCoordinator.BRAND_ACCENT_COLOR
        }
        return SmsDigestNotificationContent(
            title = "Tổng hợp phân tích tin nhắn",
            body = body,
            accentColorArgb = accentColor,
        )
    }
}

data class WatcherAlertNotificationContent(
    val title: String,
    val contentText: String,
    val bigText: String,
    val summaryLine: String,
    val isAlert: Boolean,
    val accentColorArgb: Int,
)

object WatcherAlertNotificationFormatter {
    const val MAX_PREVIEW_LENGTH = 80
    private val WHITESPACE_REGEX = Regex("\\s+")
    private val PHONE_ALLOWED_REGEX = Regex("^[0-9+\\s\\-.()]+$")

    fun format(
        sourceName: String,
        sender: String,
        body: String,
        verdict: String = "SCAM_RISK",
        autoUnwatched: Boolean = false,
    ): WatcherAlertNotificationContent {
        val channelLabel = when (sourceName.trim().uppercase(Locale.ROOT)) {
            "ZALO" -> "Zalo"
            "SMS" -> "SMS"
            else -> sourceName.trim().ifEmpty { "tin nhắn" }
        }
        val formattedSender = formatSender(sender)
        val preview = formatBodyPreview(body)
        if (MessageFilter.isSafeVerdict(verdict)) {
            val title = if (formattedSender.isNotEmpty()) {
                "Tin nhắn $channelLabel an toàn: $formattedSender"
            } else {
                "Tin nhắn $channelLabel an toàn"
            }
            val contentText = if (preview.isNotEmpty()) {
                "\"$preview\" · Chưa phát hiện dấu hiệu lừa đảo."
            } else {
                "Chưa phát hiện dấu hiệu lừa đảo. Chạm để xem chi tiết."
            }
            val bigText = if (preview.isNotEmpty()) {
                "\"$preview\"\nChưa phát hiện dấu hiệu lừa đảo. Chạm để xem chi tiết."
            } else {
                "Chưa phát hiện dấu hiệu lừa đảo. Chạm để xem chi tiết."
            }
            return WatcherAlertNotificationContent(
                title = title,
                contentText = contentText,
                bigText = bigText,
                summaryLine = title,
                isAlert = false,
                accentColorArgb = ScamShieldNotificationCoordinator.BRAND_ACCENT_COLOR,
            )
        }
        val title = if (formattedSender.isNotEmpty()) {
            "Cảnh báo $channelLabel lừa đảo: $formattedSender"
        } else {
            "Cảnh báo $channelLabel lừa đảo"
        }
        val isSms = sourceName.trim().equals("SMS", ignoreCase = true)
        val smsGuidance = when {
            !isSms -> ""
            autoUnwatched -> "Đã tự động bỏ theo dõi số này. Khuyến nghị chặn số này."
            else -> "Khuyến nghị chặn số này."
        }
        val contentText = when {
            preview.isNotEmpty() && smsGuidance.isNotEmpty() -> "\"$preview\" · $smsGuidance"
            preview.isNotEmpty() -> "\"$preview\" · Chạm để xem chi tiết."
            smsGuidance.isNotEmpty() -> "Phát hiện nguy cơ lừa đảo. $smsGuidance Chạm để xem chi tiết."
            else -> "Phát hiện nguy cơ lừa đảo. Chạm để xem chi tiết."
        }
        val bigText = when {
            preview.isNotEmpty() && smsGuidance.isNotEmpty() ->
                "\"$preview\"\nPhát hiện nguy cơ lừa đảo. $smsGuidance Chạm để xem chi tiết."
            preview.isNotEmpty() ->
                "\"$preview\"\nPhát hiện nguy cơ lừa đảo. Chạm để xem chi tiết."
            smsGuidance.isNotEmpty() ->
                "Phát hiện nguy cơ lừa đảo. $smsGuidance Chạm để xem chi tiết."
            else ->
                "Phát hiện nguy cơ lừa đảo. Chạm để xem chi tiết."
        }
        return WatcherAlertNotificationContent(
            title = title,
            contentText = contentText,
            bigText = bigText,
            summaryLine = title,
            isAlert = true,
            accentColorArgb = ScamShieldNotificationCoordinator.ALERT_ACCENT_COLOR,
        )
    }

    fun formatSender(raw: String): String {
        val trimmed = raw.trim().replace(WHITESPACE_REGEX, " ")
        if (trimmed.isEmpty()) return ""
        if (trimmed.any { it.isLetter() } || !PHONE_ALLOWED_REGEX.matches(trimmed)) {
            return trimmed
        }
        val compact = trimmed.filter { it.isDigit() || it == '+' }
        val digits = compact.filter { it.isDigit() }
        val local = when {
            compact.startsWith("+84") && digits.length in 11..12 -> {
                val suffix = digits.substring(2)
                "0${suffix.removePrefix("0")}"
            }
            digits.startsWith("0084") && digits.length in 13..14 -> {
                val suffix = digits.substring(4)
                "0${suffix.removePrefix("0")}"
            }
            digits.startsWith("84") && digits.length in 11..12 -> {
                val suffix = digits.substring(2)
                "0${suffix.removePrefix("0")}"
            }
            digits.startsWith("0") && digits.length in 10..11 -> digits
            else -> null
        }
        if (local != null && (local.length == 10 || local.length == 11)) {
            return "${local.substring(0, 4)} ${local.substring(4, 7)} ${local.substring(7)}"
        }
        return trimmed
    }

    fun formatBodyPreview(body: String, maxLength: Int = MAX_PREVIEW_LENGTH): String {
        val collapsed = body.trim().replace(WHITESPACE_REGEX, " ")
        if (collapsed.isEmpty() || collapsed.length <= maxLength) {
            return collapsed
        }
        val limit = (maxLength - 3).coerceAtLeast(1)
        val rawCut = collapsed.substring(0, limit)
        val lastSpace = rawCut.lastIndexOf(' ')
        val cut = if (lastSpace >= limit / 2) {
            rawCut.substring(0, lastSpace)
        } else {
            rawCut
        }.trimEnd()
        return "$cut..."
    }
}

internal data class ActiveNotificationSnapshot(
    val tag: String?,
    val id: Int,
    val groupKey: String?,
    val isGroupSummary: Boolean,
    val whenMs: Long,
    val title: String,
    val text: String,
    val summaryLine: String?,
    val blockedCount: Int,
    val postSequence: Long,
)

internal class ScamShieldNotificationCoordinator(
    private val wallClockMs: () -> Long = { System.currentTimeMillis() },
    private val elapsedClockMs: () -> Long = { SystemClock.elapsedRealtime() },
    private val activeNotificationsProvider: (NotificationManager) -> List<ActiveNotificationSnapshot> =
        ::readActiveNotifications,
    private val notifyPoster: (NotificationManager, String?, Int, Notification) -> Unit =
        { manager, tag, id, notification -> manager.notify(tag, id, notification) },
    private val smsThreadIntentResolver: (Context, String) -> Intent? =
        NativeSmsBlockIntents::resolveSmsThreadIntent,
    private val nmsLagWindowMs: Long = DEFAULT_NMS_LAG_WINDOW_MS,
    private val nmsInitialEnqueueWindowMs: Long = DEFAULT_NMS_INITIAL_ENQUEUE_WINDOW_MS,
) {
    private data class RecentBlockedPost(
        val count: Int,
        val sequence: Long,
        val postedElapsedMs: Long,
    )

    private val lock = Any()
    private val recentBlockedPosts = HashMap<String, RecentBlockedPost>()
    private var postSequenceCounter = 0L

    fun postBlockedCall(context: Context, rawNumber: String, isOutgoing: Boolean = false) {
        synchronized(lock) {
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val nowWallMs = wallClockMs()
            val nowElapsedMs = elapsedClockMs()
            pruneStaleBlockedPostsLocked(nowElapsedMs)

            val activeSnapshots = activeNotificationsProvider(manager)
            val normalized = CallNumberMatcher.normalize(rawNumber)
            val trimmed = rawNumber.trim()
            val canonicalKey = normalized.ifEmpty { trimmed.ifEmpty { "unknown" } }
            val displayNumber = normalized.ifEmpty { trimmed }
            val tagPrefix = if (isOutgoing) "blocked_outgoing_call" else "blocked_call"
            val tag = "$tagPrefix:$canonicalKey"

            val active = activeSnapshots.firstOrNull {
                it.tag == tag && it.id == ScamShieldNotificationPublisher.ID_BLOCKED_CALL
            }
            val recent = recentBlockedPosts[tag]
            val previousCount = resolvePreviousBlockedCount(active, recent, nowElapsedMs)
            val nextCount = previousCount + 1
            val postSequence = nextPostSequenceLocked(activeSnapshots)

            val content = BlockedCallNotificationFormatter.format(
                number = displayNumber,
                blockedCount = nextCount,
                isOutgoing = isOutgoing,
            )
            val summaryLine = if (displayNumber.isNotEmpty()) {
                "${content.title}: $displayNumber"
            } else {
                content.title
            }

            val launchIntent = Intent(context, MainActivity::class.java).apply {
                action = ScamShieldNotificationPublisher.ACTION_OPEN_BLOCKED_HISTORY
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP
                putExtra(ScamShieldNotificationPublisher.EXTRA_OPEN_BLOCKED_HISTORY, true)
                putExtra(ScamShieldNotificationPublisher.EXTRA_OPEN_BLOCKED_NUMBER, displayNumber)
            }
            val pendingIntent = PendingIntent.getActivity(
                context,
                tag.hashCode(),
                launchIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )

            val extras = Bundle().apply {
                putInt(ScamShieldNotificationPublisher.EXTRA_BLOCKED_COUNT, nextCount)
                putLong(ScamShieldNotificationPublisher.EXTRA_POST_SEQUENCE, postSequence)
                putString(ScamShieldNotificationPublisher.EXTRA_SUMMARY_LINE, summaryLine)
            }

            val notification = NotificationCompat.Builder(
                context,
                ScamShieldNotificationChannel.CALL_ALERTS.id,
            )
                .setSmallIcon(R.drawable.ic_stat_scamshield)
                .setColor(ALERT_ACCENT_COLOR)
                .setContentTitle(content.title)
                .setContentText(content.body)
                .setStyle(NotificationCompat.BigTextStyle().bigText(content.body))
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setWhen(nowWallMs)
                .setShowWhen(true)
                .setAutoCancel(true)
                .setContentIntent(pendingIntent)
                .setGroup(ScamShieldNotificationPublisher.APP_GROUP_KEY)
                .setGroupAlertBehavior(NotificationCompat.GROUP_ALERT_CHILDREN)
                .setSortKey(reverseChronologicalSortKey(nowWallMs, postSequence))
                .addExtras(extras)
                .build()

            val childSnapshot = ActiveNotificationSnapshot(
                tag = tag,
                id = ScamShieldNotificationPublisher.ID_BLOCKED_CALL,
                groupKey = ScamShieldNotificationPublisher.APP_GROUP_KEY,
                isGroupSummary = false,
                whenMs = nowWallMs,
                title = content.title,
                text = content.body,
                summaryLine = summaryLine,
                blockedCount = nextCount,
                postSequence = postSequence,
            )

            postChildAndSummaryLocked(
                context = context,
                manager = manager,
                channel = ScamShieldNotificationChannel.CALL_ALERTS,
                activeSnapshots = activeSnapshots,
                childSnapshot = childSnapshot,
                childNotification = notification,
                nowWallMs = nowWallMs,
                onChildPosted = {
                    recentBlockedPosts[tag] = RecentBlockedPost(
                        count = nextCount,
                        sequence = postSequence,
                        postedElapsedMs = nowElapsedMs,
                    )
                },
            )
        }
    }

    fun postPostCallResult(
        context: Context,
        recordId: String,
        content: PostCallNotificationContent,
        callNumber: String? = null,
        alreadyBlocked: Boolean = false,
        accountKey: String? = null,
    ) {
        synchronized(lock) {
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val nowWallMs = wallClockMs()
            val activeSnapshots = activeNotificationsProvider(manager)
            val postSequence = nextPostSequenceLocked(activeSnapshots)
            val tag = "post_call:$recordId"
            val summaryLine = content.title

            val launchIntent = Intent(context, MainActivity::class.java).apply {
                action = PostCallAnalysisClient.ACTION_OPEN_CALL_DETAIL
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP
                putExtra(PostCallAnalysisClient.EXTRA_OPEN_CALL_RECORD_ID, recordId)
            }
            val pendingIntent = PendingIntent.getActivity(
                context,
                tag.hashCode(),
                launchIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )

            val extras = Bundle().apply {
                putLong(ScamShieldNotificationPublisher.EXTRA_POST_SEQUENCE, postSequence)
                putString(ScamShieldNotificationPublisher.EXTRA_SUMMARY_LINE, summaryLine)
            }

            val builder = NotificationCompat.Builder(
                context,
                ScamShieldNotificationChannel.POST_CALL_ALERTS.id,
            )
                .setSmallIcon(R.drawable.ic_stat_scamshield)
                .setColor(content.accentColorArgb)
                .setContentTitle(content.title)
                .setContentText(content.body)
                .setStyle(NotificationCompat.BigTextStyle().bigText(content.body))
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setWhen(nowWallMs)
                .setShowWhen(true)
                .setAutoCancel(true)
                .setContentIntent(pendingIntent)
                .setGroup(ScamShieldNotificationPublisher.APP_GROUP_KEY)
                .setGroupAlertBehavior(NotificationCompat.GROUP_ALERT_CHILDREN)
                .setSortKey(reverseChronologicalSortKey(nowWallMs, postSequence))
                .addExtras(extras)

            val trimmedPhone = callNumber?.trim().orEmpty()
            val trimmedAccountKey = accountKey?.trim()?.takeIf { it.isNotEmpty() }
            if (content.isAlert && !alreadyBlocked && trimmedPhone.isNotEmpty()) {
                val blockIntent = Intent(context, NotificationActionReceiver::class.java).apply {
                    action = NotificationActionReceiver.ACTION_BLOCK_CALL_NUMBER
                    putExtra(NotificationActionReceiver.EXTRA_PHONE_NUMBER, trimmedPhone)
                    if (trimmedAccountKey != null) {
                        putExtra(NotificationActionReceiver.EXTRA_ACCOUNT_KEY, trimmedAccountKey)
                    }
                    putExtra(NotificationActionReceiver.EXTRA_NOTIFICATION_TAG, tag)
                    putExtra(
                        NotificationActionReceiver.EXTRA_NOTIFICATION_ID,
                        ScamShieldNotificationPublisher.ID_POST_CALL,
                    )
                }
                val blockPendingIntent = PendingIntent.getBroadcast(
                    context,
                    "block_call:$tag".hashCode(),
                    blockIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                )
                builder.addAction(
                    NotificationCompat.Action.Builder(0, "Chặn số", blockPendingIntent).build(),
                )
            }

            val notification = builder.build()

            val childSnapshot = ActiveNotificationSnapshot(
                tag = tag,
                id = ScamShieldNotificationPublisher.ID_POST_CALL,
                groupKey = ScamShieldNotificationPublisher.APP_GROUP_KEY,
                isGroupSummary = false,
                whenMs = nowWallMs,
                title = content.title,
                text = content.body,
                summaryLine = summaryLine,
                blockedCount = 0,
                postSequence = postSequence,
            )

            postChildAndSummaryLocked(
                context = context,
                manager = manager,
                channel = ScamShieldNotificationChannel.POST_CALL_ALERTS,
                activeSnapshots = activeSnapshots,
                childSnapshot = childSnapshot,
                childNotification = notification,
                nowWallMs = nowWallMs,
            )
        }
    }

    fun postWatcherAlert(
        context: Context,
        sourceName: String,
        sender: String,
        verdict: String,
        summary: String,
        body: String,
        recordId: String? = null,
        canonicalSender: String? = null,
        autoUnwatched: Boolean = false,
        accountKey: String? = null,
    ) {
        synchronized(lock) {
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val nowWallMs = wallClockMs()
            val activeSnapshots = activeNotificationsProvider(manager)
            val postSequence = nextPostSequenceLocked(activeSnapshots)
            val trimmedRecordId = recordId?.trim().orEmpty()
            val tag = if (trimmedRecordId.isNotEmpty()) {
                "watcher_sms:$trimmedRecordId"
            } else {
                "watcher:${nowWallMs}_$postSequence"
            }

            val content = WatcherAlertNotificationFormatter.format(
                sourceName = sourceName,
                sender = sender,
                body = body,
                verdict = verdict,
                autoUnwatched = autoUnwatched,
            )
            val title = content.title
            val text = content.contentText
            val bigText = content.bigText
            val summaryLine = content.summaryLine

            val launchIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP
                if (trimmedRecordId.isNotEmpty()) {
                    action = ScamShieldNotificationPublisher.ACTION_OPEN_SMS_DETAIL
                    putExtra(ScamShieldNotificationPublisher.EXTRA_OPEN_SMS_RECORD_ID, trimmedRecordId)
                }
            }
            val requestCode = if (trimmedRecordId.isNotEmpty()) {
                "sms_detail:$trimmedRecordId".hashCode()
            } else {
                ScamShieldNotificationPublisher.ID_WATCHER_ALERT
            }
            val pendingIntent = PendingIntent.getActivity(
                context,
                requestCode,
                launchIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )

            val extras = Bundle().apply {
                putLong(ScamShieldNotificationPublisher.EXTRA_POST_SEQUENCE, postSequence)
                putString(ScamShieldNotificationPublisher.EXTRA_SUMMARY_LINE, summaryLine)
            }

            val builder = NotificationCompat.Builder(
                context,
                ScamShieldNotificationChannel.WATCHER_ALERTS.id,
            )
                .setSmallIcon(R.drawable.ic_stat_scamshield)
                .setColor(content.accentColorArgb)
                .setContentTitle(title)
                .setContentText(text)
                .setStyle(NotificationCompat.BigTextStyle().bigText(bigText))
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setWhen(nowWallMs)
                .setShowWhen(true)
                .setAutoCancel(true)
                .setContentIntent(pendingIntent)
                .setGroup(ScamShieldNotificationPublisher.APP_GROUP_KEY)
                .setGroupAlertBehavior(NotificationCompat.GROUP_ALERT_CHILDREN)
                .setSortKey(reverseChronologicalSortKey(nowWallMs, postSequence))
                .addExtras(extras)

            val isSms = sourceName.trim().equals("SMS", ignoreCase = true)
            val trimmedAccountKey = accountKey?.trim()?.takeIf { it.isNotEmpty() }
            if (content.isAlert && isSms) {
                val trimmedCanonical = canonicalSender?.trim().orEmpty()
                if (!autoUnwatched && trimmedCanonical.isNotEmpty()) {
                    val unwatchIntent = Intent(context, NotificationActionReceiver::class.java).apply {
                        action = NotificationActionReceiver.ACTION_UNWATCH_SMS_SENDER
                        putExtra(NotificationActionReceiver.EXTRA_CANONICAL_SENDER, trimmedCanonical)
                        putExtra(
                            NotificationActionReceiver.EXTRA_DISPLAY_SENDER,
                            WatcherAlertNotificationFormatter.formatSender(sender).ifEmpty { sender.trim() },
                        )
                        if (trimmedAccountKey != null) {
                            putExtra(NotificationActionReceiver.EXTRA_ACCOUNT_KEY, trimmedAccountKey)
                        }
                        putExtra(NotificationActionReceiver.EXTRA_NOTIFICATION_TAG, tag)
                        putExtra(
                            NotificationActionReceiver.EXTRA_NOTIFICATION_ID,
                            ScamShieldNotificationPublisher.ID_WATCHER_ALERT,
                        )
                    }
                    val unwatchPendingIntent = PendingIntent.getBroadcast(
                        context,
                        "unwatch_sms:$tag".hashCode(),
                        unwatchIntent,
                        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                    )
                    builder.addAction(
                        NotificationCompat.Action.Builder(0, "Bỏ theo dõi", unwatchPendingIntent).build(),
                    )
                }
                val blockIntent = smsThreadIntentResolver(context, sender)
                if (blockIntent != null) {
                    val blockPendingIntent = PendingIntent.getActivity(
                        context,
                        "block_sms:$tag".hashCode(),
                        blockIntent,
                        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                    )
                    builder.addAction(
                        NotificationCompat.Action.Builder(0, "Chặn số", blockPendingIntent).build(),
                    )
                }
            }

            val notification = builder.build()

            val childSnapshot = ActiveNotificationSnapshot(
                tag = tag,
                id = ScamShieldNotificationPublisher.ID_WATCHER_ALERT,
                groupKey = ScamShieldNotificationPublisher.APP_GROUP_KEY,
                isGroupSummary = false,
                whenMs = nowWallMs,
                title = title,
                text = text,
                summaryLine = summaryLine,
                blockedCount = 0,
                postSequence = postSequence,
            )

            postChildAndSummaryLocked(
                context = context,
                manager = manager,
                channel = ScamShieldNotificationChannel.WATCHER_ALERTS,
                activeSnapshots = activeSnapshots,
                childSnapshot = childSnapshot,
                childNotification = notification,
                nowWallMs = nowWallMs,
            )
        }
    }

    fun postSmsDigest(
        context: Context,
        interval: SmsNotificationInterval,
        totalCount: Int,
        scamCount: Int,
        safeCount: Int,
    ) {
        if (totalCount <= 0) return
        synchronized(lock) {
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val nowWallMs = wallClockMs()
            val activeSnapshots = activeNotificationsProvider(manager)
            val postSequence = nextPostSequenceLocked(activeSnapshots)
            val tag = "sms_digest"
            val content = SmsDigestNotificationFormatter.format(
                interval = interval,
                totalCount = totalCount,
                scamCount = scamCount,
                safeCount = safeCount,
            )
            val summaryLine = if (scamCount > 0) {
                "${content.title}: $scamCount nguy cơ / $totalCount tin nhắn"
            } else {
                "${content.title}: $totalCount tin nhắn"
            }

            val launchIntent = Intent(context, MainActivity::class.java).apply {
                action = ScamShieldNotificationPublisher.ACTION_OPEN_SMS_ANALYSIS
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP
                putExtra(ScamShieldNotificationPublisher.EXTRA_OPEN_SMS_ANALYSIS, true)
            }
            val pendingIntent = PendingIntent.getActivity(
                context,
                ScamShieldNotificationPublisher.ID_SMS_DIGEST,
                launchIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )

            val extras = Bundle().apply {
                putLong(ScamShieldNotificationPublisher.EXTRA_POST_SEQUENCE, postSequence)
                putString(ScamShieldNotificationPublisher.EXTRA_SUMMARY_LINE, summaryLine)
            }

            val notification = NotificationCompat.Builder(
                context,
                ScamShieldNotificationChannel.WATCHER_ALERTS.id,
            )
                .setSmallIcon(R.drawable.ic_stat_scamshield)
                .setColor(content.accentColorArgb)
                .setContentTitle(content.title)
                .setContentText(content.body)
                .setStyle(NotificationCompat.BigTextStyle().bigText(content.body))
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setWhen(nowWallMs)
                .setShowWhen(true)
                .setAutoCancel(true)
                .setContentIntent(pendingIntent)
                .setGroup(ScamShieldNotificationPublisher.APP_GROUP_KEY)
                .setGroupAlertBehavior(NotificationCompat.GROUP_ALERT_CHILDREN)
                .setSortKey(reverseChronologicalSortKey(nowWallMs, postSequence))
                .addExtras(extras)
                .build()

            val childSnapshot = ActiveNotificationSnapshot(
                tag = tag,
                id = ScamShieldNotificationPublisher.ID_SMS_DIGEST,
                groupKey = ScamShieldNotificationPublisher.APP_GROUP_KEY,
                isGroupSummary = false,
                whenMs = nowWallMs,
                title = content.title,
                text = content.body,
                summaryLine = summaryLine,
                blockedCount = 0,
                postSequence = postSequence,
            )

            postChildAndSummaryLocked(
                context = context,
                manager = manager,
                channel = ScamShieldNotificationChannel.WATCHER_ALERTS,
                activeSnapshots = activeSnapshots,
                childSnapshot = childSnapshot,
                childNotification = notification,
                nowWallMs = nowWallMs,
            )
        }
    }

    fun cancelAndRefreshGroupSummary(
        context: Context,
        tag: String?,
        notificationId: Int,
    ) {
        synchronized(lock) {
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (notificationId != 0) {
                manager.cancel(tag, notificationId)
            }
            refreshGroupSummaryLocked(
                context = context,
                manager = manager,
                excludedTag = tag,
                excludedId = if (notificationId != 0) notificationId else null,
            )
        }
    }

    fun refreshGroupSummary(context: Context) {
        synchronized(lock) {
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            refreshGroupSummaryLocked(
                context = context,
                manager = manager,
                excludedTag = null,
                excludedId = null,
            )
        }
    }

    private fun refreshGroupSummaryLocked(
        context: Context,
        manager: NotificationManager,
        excludedTag: String?,
        excludedId: Int?,
    ) {
        val remainingChildren = activeNotificationsProvider(manager).filter {
            it.groupKey == ScamShieldNotificationPublisher.APP_GROUP_KEY &&
                !it.isGroupSummary &&
                !(excludedId != null && it.id == excludedId && it.tag == excludedTag)
        }
        if (remainingChildren.isEmpty()) {
            manager.cancel(null, ScamShieldNotificationPublisher.ID_GROUP_SUMMARY)
            return
        }
        val nowWallMs = wallClockMs()
        val newestChild = remainingChildren.maxWithOrNull(
            compareBy<ActiveNotificationSnapshot> { it.whenMs }
                .thenBy { it.postSequence },
        )
        val channel = when (newestChild?.id) {
            ScamShieldNotificationPublisher.ID_BLOCKED_CALL -> ScamShieldNotificationChannel.CALL_ALERTS
            ScamShieldNotificationPublisher.ID_CALLER_ID -> ScamShieldNotificationChannel.CALLER_ID_ALERTS
            ScamShieldNotificationPublisher.ID_POST_CALL,
            ScamShieldNotificationPublisher.ID_HISTORY_PRUNED,
            -> ScamShieldNotificationChannel.POST_CALL_ALERTS
            else -> ScamShieldNotificationChannel.WATCHER_ALERTS
        }
        ensureChannel(manager, channel)
        val summaryNotification = buildGroupSummaryNotificationFromEntries(
            context = context,
            channel = channel,
            entries = remainingChildren,
            nowWallMs = nowWallMs,
        )
        try {
            notifyPoster(
                manager,
                null,
                ScamShieldNotificationPublisher.ID_GROUP_SUMMARY,
                summaryNotification,
            )
        } catch (_: SecurityException) {
            Log.w(TAG, "NOTIFICATION_PERMISSION_DENIED")
        }
    }

    fun postHistoryPruned(
        context: Context,
        deletedCount: Int,
        ttlDays: Int,
    ) {
        if (deletedCount <= 0) return
        synchronized(lock) {
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val nowWallMs = wallClockMs()
            val activeSnapshots = activeNotificationsProvider(manager)
            val postSequence = nextPostSequenceLocked(activeSnapshots)
            val tag = "history_pruned"

            val content = HistoryPrunedNotificationFormatter.format(deletedCount, ttlDays)
            val summaryLine = "Đã dọn $deletedCount cuộc gọi hết hạn (>$ttlDays ngày)"

            val launchIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
            val pendingIntent = PendingIntent.getActivity(
                context,
                ScamShieldNotificationPublisher.ID_HISTORY_PRUNED,
                launchIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )

            val extras = Bundle().apply {
                putLong(ScamShieldNotificationPublisher.EXTRA_POST_SEQUENCE, postSequence)
                putString(ScamShieldNotificationPublisher.EXTRA_SUMMARY_LINE, summaryLine)
            }

            val notification = NotificationCompat.Builder(
                context,
                ScamShieldNotificationChannel.POST_CALL_ALERTS.id,
            )
                .setSmallIcon(R.drawable.ic_stat_scamshield)
                .setColor(BRAND_ACCENT_COLOR)
                .setContentTitle(content.title)
                .setContentText(content.body)
                .setStyle(NotificationCompat.BigTextStyle().bigText(content.body))
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setWhen(nowWallMs)
                .setShowWhen(true)
                .setAutoCancel(true)
                .setContentIntent(pendingIntent)
                .setGroup(ScamShieldNotificationPublisher.APP_GROUP_KEY)
                .setGroupAlertBehavior(NotificationCompat.GROUP_ALERT_CHILDREN)
                .setSortKey(reverseChronologicalSortKey(nowWallMs, postSequence))
                .addExtras(extras)
                .build()

            val childSnapshot = ActiveNotificationSnapshot(
                tag = tag,
                id = ScamShieldNotificationPublisher.ID_HISTORY_PRUNED,
                groupKey = ScamShieldNotificationPublisher.APP_GROUP_KEY,
                isGroupSummary = false,
                whenMs = nowWallMs,
                title = content.title,
                text = content.body,
                summaryLine = summaryLine,
                blockedCount = 0,
                postSequence = postSequence,
            )

            postChildAndSummaryLocked(
                context = context,
                manager = manager,
                channel = ScamShieldNotificationChannel.POST_CALL_ALERTS,
                activeSnapshots = activeSnapshots,
                childSnapshot = childSnapshot,
                childNotification = notification,
                nowWallMs = nowWallMs,
            )
        }
    }

    fun postCallerId(
        context: Context,
        canonicalNumber: String,
        displayNumber: String,
        content: CallerIdDisplayContent,
        accountKey: String? = null,
    ) {
        synchronized(lock) {
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val nowWallMs = wallClockMs()
            val activeSnapshots = activeNotificationsProvider(manager)
            val postSequence = nextPostSequenceLocked(activeSnapshots)
            val normalizedCanonical = CallNumberMatcher.normalize(canonicalNumber).ifEmpty {
                CallNumberMatcher.normalize(displayNumber)
            }
            val tagKey = normalizedCanonical.ifEmpty { "unknown" }
            val tag = "caller_id:$tagKey"

            val launchIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
            val pendingIntent = PendingIntent.getActivity(
                context,
                tag.hashCode(),
                launchIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )

            val extras = Bundle().apply {
                putLong(ScamShieldNotificationPublisher.EXTRA_POST_SEQUENCE, postSequence)
                putString(ScamShieldNotificationPublisher.EXTRA_SUMMARY_LINE, content.summaryLine)
            }

            val builder = NotificationCompat.Builder(
                context,
                ScamShieldNotificationChannel.CALLER_ID_ALERTS.id,
            )
                .setSmallIcon(R.drawable.ic_stat_scamshield)
                .setColor(content.accentColorArgb)
                .setContentTitle(content.notificationTitle)
                .setContentText(content.notificationBody)
                .setStyle(NotificationCompat.BigTextStyle().bigText(content.notificationBody))
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setCategory(NotificationCompat.CATEGORY_CALL)
                .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                .setWhen(nowWallMs)
                .setShowWhen(true)
                .setAutoCancel(true)
                .setContentIntent(pendingIntent)
                .setGroup(ScamShieldNotificationPublisher.APP_GROUP_KEY)
                .setGroupAlertBehavior(NotificationCompat.GROUP_ALERT_CHILDREN)
                .setSortKey(reverseChronologicalSortKey(nowWallMs, postSequence))
                .addExtras(extras)

            val trimmedAccountKey = accountKey?.trim()?.takeIf { it.isNotEmpty() }
            val actionPhone = displayNumber.trim().ifEmpty { normalizedCanonical }
            if (content.showBlockAction && trimmedAccountKey != null && actionPhone.isNotEmpty()) {
                val blockIntent = Intent(context, NotificationActionReceiver::class.java).apply {
                    action = NotificationActionReceiver.ACTION_BLOCK_CALL_NUMBER
                    putExtra(NotificationActionReceiver.EXTRA_PHONE_NUMBER, actionPhone)
                    putExtra(NotificationActionReceiver.EXTRA_ACCOUNT_KEY, trimmedAccountKey)
                    putExtra(NotificationActionReceiver.EXTRA_NOTIFICATION_TAG, tag)
                    putExtra(
                        NotificationActionReceiver.EXTRA_NOTIFICATION_ID,
                        ScamShieldNotificationPublisher.ID_CALLER_ID,
                    )
                }
                val blockPendingIntent = PendingIntent.getBroadcast(
                    context,
                    "block_caller_id:$tag".hashCode(),
                    blockIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                )
                builder.addAction(
                    NotificationCompat.Action.Builder(0, "Chặn số này", blockPendingIntent)
                        .setAuthenticationRequired(true)
                        .build(),
                )
            }

            val notification = builder.build()

            val childSnapshot = ActiveNotificationSnapshot(
                tag = tag,
                id = ScamShieldNotificationPublisher.ID_CALLER_ID,
                groupKey = ScamShieldNotificationPublisher.APP_GROUP_KEY,
                isGroupSummary = false,
                whenMs = nowWallMs,
                title = content.notificationTitle,
                text = content.notificationBody,
                summaryLine = content.summaryLine,
                blockedCount = 0,
                postSequence = postSequence,
            )

            postChildAndSummaryLocked(
                context = context,
                manager = manager,
                channel = ScamShieldNotificationChannel.CALLER_ID_ALERTS,
                activeSnapshots = activeSnapshots,
                childSnapshot = childSnapshot,
                childNotification = notification,
                nowWallMs = nowWallMs,
            )
        }
    }

    internal fun resetState() {
        synchronized(lock) {
            recentBlockedPosts.clear()
            postSequenceCounter = 0L
        }
    }

    private fun postChildAndSummaryLocked(
        context: Context,
        manager: NotificationManager,
        channel: ScamShieldNotificationChannel,
        activeSnapshots: List<ActiveNotificationSnapshot>,
        childSnapshot: ActiveNotificationSnapshot,
        childNotification: Notification,
        nowWallMs: Long,
        onChildPosted: (() -> Unit)? = null,
    ) {
        ensureChannel(manager, channel)
        try {
            notifyPoster(manager, childSnapshot.tag, childSnapshot.id, childNotification)
        } catch (_: SecurityException) {
            Log.w(TAG, "NOTIFICATION_PERMISSION_DENIED")
            return
        }
        onChildPosted?.invoke()

        val summaryNotification = buildGroupSummaryNotification(
            context = context,
            channel = channel,
            activeSnapshots = activeSnapshots,
            justPosted = childSnapshot,
            nowWallMs = nowWallMs,
        )
        try {
            notifyPoster(
                manager,
                null,
                ScamShieldNotificationPublisher.ID_GROUP_SUMMARY,
                summaryNotification,
            )
        } catch (_: SecurityException) {
            Log.w(TAG, "NOTIFICATION_PERMISSION_DENIED")
        }
    }

    private fun buildGroupSummaryNotification(
        context: Context,
        channel: ScamShieldNotificationChannel,
        activeSnapshots: List<ActiveNotificationSnapshot>,
        justPosted: ActiveNotificationSnapshot,
        nowWallMs: Long,
    ): Notification {
        val merged = LinkedHashMap<Pair<String?, Int>, ActiveNotificationSnapshot>()
        activeSnapshots
            .filter {
                it.groupKey == ScamShieldNotificationPublisher.APP_GROUP_KEY && !it.isGroupSummary
            }
            .forEach { merged[it.tag to it.id] = it }
        merged[justPosted.tag to justPosted.id] = justPosted
        return buildGroupSummaryNotificationFromEntries(
            context = context,
            channel = channel,
            entries = merged.values,
            nowWallMs = nowWallMs,
        )
    }

    private fun buildGroupSummaryNotificationFromEntries(
        context: Context,
        channel: ScamShieldNotificationChannel,
        entries: Collection<ActiveNotificationSnapshot>,
        nowWallMs: Long,
    ): Notification {
        val sorted = entries.sortedWith(
            compareByDescending<ActiveNotificationSnapshot> { it.whenMs }
                .thenByDescending { it.postSequence },
        )
        val latestLine = resolveSummaryLine(sorted.first())

        val inboxStyle = NotificationCompat.InboxStyle()
            .setBigContentTitle("ScamShield")
            .setSummaryText("${sorted.size} thông báo")
        sorted.take(MAX_SUMMARY_LINES).forEach { entry ->
            inboxStyle.addLine(resolveSummaryLine(entry))
        }

        val summaryLaunchIntent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val summaryPendingIntent = PendingIntent.getActivity(
            context,
            ScamShieldNotificationPublisher.ID_GROUP_SUMMARY,
            summaryLaunchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        return NotificationCompat.Builder(context, channel.id)
            .setSmallIcon(R.drawable.ic_stat_scamshield)
            .setColor(BRAND_ACCENT_COLOR)
            .setContentTitle("ScamShield")
            .setContentText(
                if (sorted.size == 1) latestLine else "${sorted.size} thông báo từ ScamShield",
            )
            .setStyle(inboxStyle)
            .setWhen(nowWallMs)
            .setShowWhen(true)
            .setAutoCancel(true)
            .setContentIntent(summaryPendingIntent)
            .setGroup(ScamShieldNotificationPublisher.APP_GROUP_KEY)
            .setGroupSummary(true)
            .setGroupAlertBehavior(NotificationCompat.GROUP_ALERT_CHILDREN)
            .setSilent(true)
            .setOnlyAlertOnce(true)
            .build()
    }

    private fun ensureChannel(
        manager: NotificationManager,
        channel: ScamShieldNotificationChannel,
    ) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val notificationChannel = NotificationChannel(
                channel.id,
                channel.displayName,
                channel.importance,
            ).apply {
                description = channel.description
            }
            manager.createNotificationChannel(notificationChannel)
        }
    }

    private fun resolvePreviousBlockedCount(
        active: ActiveNotificationSnapshot?,
        recent: RecentBlockedPost?,
        nowElapsedMs: Long,
    ): Int {
        if (active != null) {
            val activeCount = active.blockedCount.coerceAtLeast(1)
            if (
                recent != null &&
                recent.sequence > active.postSequence &&
                isWithinWindow(nowElapsedMs, recent.postedElapsedMs, nmsLagWindowMs)
            ) {
                return maxOf(activeCount, recent.count)
            }
            return activeCount
        }
        if (recent != null && isWithinWindow(nowElapsedMs, recent.postedElapsedMs, nmsInitialEnqueueWindowMs)) {
            return recent.count
        }
        return 0
    }

    private fun pruneStaleBlockedPostsLocked(nowElapsedMs: Long) {
        val retentionMs = maxOf(nmsLagWindowMs, nmsInitialEnqueueWindowMs)
        recentBlockedPosts.entries.removeAll { (_, post) ->
            !isWithinWindow(nowElapsedMs, post.postedElapsedMs, retentionMs)
        }
    }

    private fun isWithinWindow(nowElapsedMs: Long, postedElapsedMs: Long, windowMs: Long): Boolean {
        val elapsed = nowElapsedMs - postedElapsedMs
        return elapsed in 0L..windowMs
    }

    private fun nextPostSequenceLocked(activeSnapshots: List<ActiveNotificationSnapshot>): Long {
        val maxActiveSequence = activeSnapshots.maxOfOrNull { it.postSequence } ?: 0L
        if (postSequenceCounter < maxActiveSequence) {
            postSequenceCounter = maxActiveSequence
        }
        postSequenceCounter += 1L
        return postSequenceCounter
    }

    private fun resolveSummaryLine(snapshot: ActiveNotificationSnapshot): String {
        val explicit = snapshot.summaryLine?.trim().orEmpty()
        if (explicit.isNotEmpty()) return explicit
        return listOf(snapshot.title.trim(), snapshot.text.trim())
            .filter { it.isNotEmpty() }
            .joinToString(" - ")
            .ifEmpty { "ScamShield" }
    }

    companion object {
        private const val TAG = "ScamShieldNotify"
        internal const val BRAND_ACCENT_COLOR = 0xFF047857.toInt()
        internal const val ALERT_ACCENT_COLOR = 0xFFBA1A1A.toInt()
        private const val MAX_SUMMARY_LINES = 5
        internal const val DEFAULT_NMS_LAG_WINDOW_MS = 3_000L
        internal const val DEFAULT_NMS_INITIAL_ENQUEUE_WINDOW_MS = 1_500L

        internal fun reverseChronologicalSortKey(whenMs: Long, postSequence: Long): String {
            val invertedWhen = (Long.MAX_VALUE - whenMs.coerceAtLeast(0L)).coerceAtLeast(0L)
            val invertedSeq = (Long.MAX_VALUE - postSequence.coerceAtLeast(0L)).coerceAtLeast(0L)
            return String.format(Locale.US, "%019d_%019d", invertedWhen, invertedSeq)
        }

        internal fun readActiveNotifications(manager: NotificationManager): List<ActiveNotificationSnapshot> {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
                return emptyList()
            }
            return manager.activeNotifications.orEmpty().mapNotNull { sbn ->
                val notification = sbn.notification ?: return@mapNotNull null
                val extras = notification.extras
                ActiveNotificationSnapshot(
                    tag = sbn.tag,
                    id = sbn.id,
                    groupKey = notification.group,
                    isGroupSummary = (notification.flags and Notification.FLAG_GROUP_SUMMARY) != 0,
                    whenMs = notification.`when`,
                    title = extras?.getCharSequence(Notification.EXTRA_TITLE)?.toString().orEmpty(),
                    text = extras?.getCharSequence(Notification.EXTRA_TEXT)?.toString().orEmpty(),
                    summaryLine = extras?.getString(ScamShieldNotificationPublisher.EXTRA_SUMMARY_LINE),
                    blockedCount = extras?.getInt(ScamShieldNotificationPublisher.EXTRA_BLOCKED_COUNT, 0) ?: 0,
                    postSequence = extras?.getLong(ScamShieldNotificationPublisher.EXTRA_POST_SEQUENCE, 0L) ?: 0L,
                )
            }
        }
    }
}

object ScamShieldNotificationPublisher {
    const val APP_GROUP_KEY = "com.scamshield.scamshield_mobile.NOTIFICATIONS"
    const val ACTION_OPEN_BLOCKED_HISTORY = "com.scamshield.scamshield_mobile.OPEN_BLOCKED_HISTORY"
    const val EXTRA_OPEN_BLOCKED_HISTORY = "open_blocked_call_history"
    const val EXTRA_OPEN_BLOCKED_NUMBER = "open_blocked_call_number"
    const val ACTION_OPEN_SMS_DETAIL = "com.scamshield.scamshield_mobile.OPEN_SMS_DETAIL"
    const val EXTRA_OPEN_SMS_RECORD_ID = "open_sms_record_id"
    const val ACTION_OPEN_SMS_ANALYSIS = "com.scamshield.scamshield_mobile.OPEN_SMS_ANALYSIS"
    const val EXTRA_OPEN_SMS_ANALYSIS = "open_sms_analysis"
    const val ID_GROUP_SUMMARY = 1000
    const val ID_BLOCKED_CALL = 1001
    const val ID_POST_CALL = 1002
    const val ID_WATCHER_ALERT = 1003
    const val ID_HISTORY_PRUNED = 1004
    const val ID_SMS_DIGEST = 1005
    const val ID_CALLER_ID = 1006

    internal const val EXTRA_BLOCKED_COUNT = "com.scamshield.scamshield_mobile.extra.BLOCKED_COUNT"
    internal const val EXTRA_POST_SEQUENCE = "com.scamshield.scamshield_mobile.extra.POST_SEQUENCE"
    internal const val EXTRA_SUMMARY_LINE = "com.scamshield.scamshield_mobile.extra.SUMMARY_LINE"

    private val coordinator = ScamShieldNotificationCoordinator()

    fun postBlockedCall(context: Context, rawNumber: String) {
        coordinator.postBlockedCall(context, rawNumber, isOutgoing = false)
    }

    fun postBlockedOutgoingCall(context: Context, rawNumber: String) {
        coordinator.postBlockedCall(context, rawNumber, isOutgoing = true)
    }

    fun postPostCallResult(
        context: Context,
        recordId: String,
        content: PostCallNotificationContent,
        callNumber: String? = null,
        alreadyBlocked: Boolean = false,
        accountKey: String? = null,
    ) {
        coordinator.postPostCallResult(
            context = context,
            recordId = recordId,
            content = content,
            callNumber = callNumber,
            alreadyBlocked = alreadyBlocked,
            accountKey = accountKey,
        )
    }

    fun postWatcherAlert(
        context: Context,
        sourceName: String,
        sender: String,
        verdict: String,
        summary: String,
        body: String,
        recordId: String? = null,
        canonicalSender: String? = null,
        autoUnwatched: Boolean = false,
        accountKey: String? = null,
    ) {
        coordinator.postWatcherAlert(
            context = context,
            sourceName = sourceName,
            sender = sender,
            verdict = verdict,
            summary = summary,
            body = body,
            recordId = recordId,
            canonicalSender = canonicalSender,
            autoUnwatched = autoUnwatched,
            accountKey = accountKey,
        )
    }

    fun postSmsDigest(
        context: Context,
        interval: SmsNotificationInterval,
        totalCount: Int,
        scamCount: Int,
        safeCount: Int,
    ) {
        coordinator.postSmsDigest(context, interval, totalCount, scamCount, safeCount)
    }

    fun cancelAndRefreshGroupSummary(
        context: Context,
        tag: String?,
        notificationId: Int,
    ) {
        coordinator.cancelAndRefreshGroupSummary(context, tag, notificationId)
    }

    fun refreshGroupSummary(context: Context) {
        coordinator.refreshGroupSummary(context)
    }

    fun postHistoryPruned(
        context: Context,
        deletedCount: Int,
        ttlDays: Int,
    ) {
        coordinator.postHistoryPruned(context, deletedCount, ttlDays)
    }

    fun postCallerId(
        context: Context,
        canonicalNumber: String,
        displayNumber: String,
        content: CallerIdDisplayContent,
        accountKey: String? = null,
    ) {
        coordinator.postCallerId(
            context = context,
            canonicalNumber = canonicalNumber,
            displayNumber = displayNumber,
            content = content,
            accountKey = accountKey,
        )
    }

    internal fun resetForTesting() {
        coordinator.resetState()
    }
}
