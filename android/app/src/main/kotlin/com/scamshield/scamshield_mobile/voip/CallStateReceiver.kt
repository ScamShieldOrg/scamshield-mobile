package com.scamshield.scamshield_mobile.voip

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.telephony.TelephonyManager
import android.util.Log

class CallStateReceiver : BroadcastReceiver() {
    companion object {
        private const val TAG = "ScamShieldPostCall"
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

        val appContext = context.applicationContext
        when (
            val transition = CallHistoryStore.stateMachine.onStateChanged(
                state = normalizedState,
                incomingNumber = incomingNumber,
                nowMs = System.currentTimeMillis(),
            )
        ) {
            is CallStateTransition.Ignore -> return

            is CallStateTransition.UpdateLatestNumber -> {
                CallHistoryStore.updateLatestNumber(appContext, transition.state, transition.number)
                Log.i(TAG, "CALL_HISTORY_UPDATE state=${transition.state} number=${transition.number}")
            }

            is CallStateTransition.Append -> {
                val entry = transition.entry
                CallHistoryStore.append(appContext, entry)
                Log.i(
                    TAG,
                    "CALL_HISTORY state=${entry.state} number=${entry.number} duration_s=${entry.durationSec}",
                )
                val endedTrigger = transition.endedTrigger
                if (endedTrigger != null) {
                    val pending = goAsync()
                    PostCallAnalysisClient.scanAndAnalyzeAsync(
                        context = appContext,
                        trigger = endedTrigger,
                        delayBeforeScanMs = 3_000L,
                    ) {
                        pending.finish()
                    }
                }
            }
        }
    }
}
