package com.scamshield.scamshield_mobile.voip

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.telephony.TelephonyManager
import android.util.Log

class CallStateReceiver : BroadcastReceiver() {
    companion object {
        private const val TAG = "ScamShieldVoip"
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != TelephonyManager.ACTION_PHONE_STATE_CHANGED) return
        val rawState = intent.getStringExtra(TelephonyManager.EXTRA_STATE) ?: return
        @Suppress("DEPRECATION")
        val incomingNumber = intent.getStringExtra(TelephonyManager.EXTRA_INCOMING_NUMBER)

        val normalizedState = when (rawState) {
            TelephonyManager.EXTRA_STATE_RINGING -> "RINGING"
            TelephonyManager.EXTRA_STATE_OFFHOOK -> "OFFHOOK"
            TelephonyManager.EXTRA_STATE_IDLE -> "IDLE"
            else -> return
        }

        val entry = CallHistoryStore.stateMachine.onStateChanged(
            state = normalizedState,
            incomingNumber = incomingNumber,
            nowMs = System.currentTimeMillis(),
        ) ?: return

        CallHistoryStore.append(context.applicationContext, entry)
        Log.i(
            TAG,
            "CALL_HISTORY state=${entry.state} number=${entry.number} duration_s=${entry.durationSec}",
        )
    }
}
