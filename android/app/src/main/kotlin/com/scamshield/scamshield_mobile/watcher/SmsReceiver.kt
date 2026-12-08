package com.scamshield.scamshield_mobile.watcher

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.SystemClock
import android.provider.Telephony

class SmsReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Telephony.Sms.Intents.SMS_RECEIVED_ACTION) {
            return
        }
        val receivedElapsedMs = SystemClock.elapsedRealtime()
        val messages = Telephony.Sms.Intents.getMessagesFromIntent(intent)
        if (messages.isNullOrEmpty()) {
            return
        }

        val grouped = LinkedHashMap<String, StringBuilder>()
        for (sms in messages) {
            val sender = sms.displayOriginatingAddress ?: sms.originatingAddress ?: "UNKNOWN"
            val builder = grouped.getOrPut(sender) { StringBuilder() }
            builder.append(sms.messageBody ?: "")
        }

        val pendingResult = goAsync()
        var remaining = grouped.size
        if (remaining == 0) {
            pendingResult.finish()
            return
        }
        val lock = Any()
        val nowMs = System.currentTimeMillis()
        for ((sender, bodyBuilder) in grouped) {
            val incoming = IncomingMessage(
                source = MessageChannelSource.SMS,
                sender = sender,
                body = bodyBuilder.toString(),
                receivedAtMs = nowMs,
            )
            ScamCheckBackgroundClient.processIncoming(
                context = context,
                message = incoming,
                isGroupSummary = false,
                receivedElapsedMs = receivedElapsedMs,
            ) {
                synchronized(lock) {
                    remaining -= 1
                    if (remaining <= 0) {
                        pendingResult.finish()
                    }
                }
            }
        }
    }
}
