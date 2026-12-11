package com.scamshield.scamshield_mobile.call

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.SystemClock
import android.telecom.Call
import android.telecom.CallScreeningService
import android.util.Log
import androidx.core.app.NotificationCompat
import com.scamshield.scamshield_mobile.MainActivity
import com.scamshield.scamshield_mobile.R

class ScamCallScreeningService : CallScreeningService() {
    companion object {
        private const val TAG = "ScamShieldCallScreen"
        private const val CHANNEL_ID = "scamshield_call_alerts"
    }

    override fun onScreenCall(callDetails: Call.Details) {
        val startedElapsedMs = SystemClock.elapsedRealtime()
        if (callDetails.callDirection != Call.Details.DIRECTION_INCOMING) {
            respondToCall(callDetails, CallResponse.Builder().build())
            return
        }

        val rawNumber = callDetails.handle?.schemeSpecificPart ?: ""
        val config = CallScreeningStore.loadConfig(applicationContext)
        val decision = CallNumberMatcher.evaluate(rawNumber, config)

        val disallow = decision is CallScreenDecision.Block
        val response = CallResponse.Builder()
            .setDisallowCall(disallow)
            .setRejectCall(disallow)
            .setSkipCallLog(false)
            .setSkipNotification(disallow)
            .build()

        respondToCall(callDetails, response)
        val latencyMs = maxOf(0L, SystemClock.elapsedRealtime() - startedElapsedMs)

        val action = if (disallow) "BLOCKED" else "ALLOWED"
        Log.i(
            TAG,
            "SCREEN raw=$rawNumber norm=${decision.normalizedNumber} disallowCall=$disallow reason=${decision.reason} latency_ms=$latencyMs",
        )
        CallScreeningStore.appendLog(
            applicationContext,
            CallLogEntry(
                timestampMs = System.currentTimeMillis(),
                rawNumber = rawNumber,
                normalizedNumber = decision.normalizedNumber,
                action = action,
                reason = decision.reason,
                latencyMs = latencyMs,
            ),
        )
        if (disallow) {
            showBlockedCallNotification(decision.normalizedNumber.ifEmpty { rawNumber })
        }
    }

    private fun showBlockedCallNotification(number: String) {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "ScamShield Chan cuoc goi",
                NotificationManager.IMPORTANCE_HIGH,
            ).apply {
                description = "Thong bao khi ScamShield chan cuoc goi nghi ngo lua dao"
            }
            manager.createNotificationChannel(channel)
        }

        val launchIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pendingIntent = PendingIntent.getActivity(
            this,
            1,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val notification = NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_scamshield)
            .setColor(0xFFBA1A1A.toInt())
            .setContentTitle("Đã chặn cuộc gọi lừa đảo")
            .setContentText("Số $number nằm trong danh sách đen ScamShield.")
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .setContentIntent(pendingIntent)
            .build()

        manager.notify((System.currentTimeMillis() % Int.MAX_VALUE).toInt(), notification)
    }
}
