package com.scamshield.scamshield_mobile.watcher

import android.app.Notification
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import android.os.SystemClock

class ScamNotificationListener : NotificationListenerService() {
    companion object {
        private const val ZALO_PACKAGE = "com.zing.zalo"
        private val SMS_PACKAGES = setOf(
            "com.google.android.apps.messaging",
            "com.android.mms",
            "com.samsung.android.messaging",
        )
        private const val ZALO_SIM_PREFIX = "[ZALO_SIM]"
    }

    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        val notification = sbn?.notification ?: return
        val pkg = sbn.packageName ?: return
        if (pkg == packageName) return

        val receivedElapsedMs = SystemClock.elapsedRealtime()
        val extras = notification.extras ?: return
        val rawTitle = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString()?.trim().orEmpty()
        val rawText = extras.getCharSequence(Notification.EXTRA_BIG_TEXT)?.toString()?.trim()
            ?.takeIf { it.isNotEmpty() }
            ?: extras.getCharSequence(Notification.EXTRA_TEXT)?.toString()?.trim().orEmpty()

        val source: MessageChannelSource
        val sender: String
        when {
            pkg == ZALO_PACKAGE -> {
                source = MessageChannelSource.ZALO
                sender = rawTitle.ifEmpty { "Zalo" }
            }
            pkg in SMS_PACKAGES -> {
                source = MessageChannelSource.SMS
                sender = rawTitle.ifEmpty { "SMS" }
            }
            pkg == "com.android.shell" && rawTitle.startsWith(ZALO_SIM_PREFIX) -> {
                source = MessageChannelSource.ZALO
                sender = rawTitle.removePrefix(ZALO_SIM_PREFIX).trim().ifEmpty { "ZaloSim" }
            }
            else -> return
        }

        val isGroupSummary = (notification.flags and Notification.FLAG_GROUP_SUMMARY) != 0
        val incoming = IncomingMessage(
            source = source,
            sender = sender,
            body = rawText,
            receivedAtMs = System.currentTimeMillis(),
        )
        ScamCheckBackgroundClient.processIncoming(
            context = applicationContext,
            message = incoming,
            isGroupSummary = isGroupSummary,
            receivedElapsedMs = receivedElapsedMs,
        )
    }
}
