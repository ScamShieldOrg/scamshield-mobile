package com.scamshield.scamshield_mobile.watcher

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.SystemClock
import android.provider.Telephony
import android.util.Log
import androidx.work.WorkManager
import java.util.concurrent.Executors

class SmsReceiver : BroadcastReceiver() {
    companion object {
        private const val TAG = "ScamShieldWatcher"
        private val handoffExecutor = Executors.newSingleThreadExecutor()
    }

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

        if (grouped.isEmpty()) {
            return
        }

        val appContext = context.applicationContext
        val nowMs = System.currentTimeMillis()
        val requests = grouped.map { (sender, bodyBuilder) ->
            SmsScanWorker.buildRequest(
                message = IncomingMessage(
                    source = MessageChannelSource.SMS,
                    sender = sender,
                    body = bodyBuilder.toString(),
                    receivedAtMs = nowMs,
                ),
                isGroupSummary = false,
                receivedElapsedMs = receivedElapsedMs,
            )
        }

        val pendingResult = goAsync()
        try {
            val operation = WorkManager.getInstance(appContext).enqueue(requests)
            operation.result.addListener(
                { pendingResult.finish() },
                handoffExecutor,
            )
        } catch (error: Exception) {
            Log.e(TAG, "ENQUEUE_SMS_ERROR: ${error.message}", error)
            pendingResult.finish()
        }
    }
}
