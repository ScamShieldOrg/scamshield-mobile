package com.scamshield.scamshield_mobile.voip

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.telephony.TelephonyManager
import android.util.Log
import androidx.work.WorkManager
import com.scamshield.scamshield_mobile.callerid.CallerIdCoordinator
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference

class CallStateReceiver : BroadcastReceiver() {
    companion object {
        private const val TAG = "ScamShieldPostCall"
        private const val CALLER_ID_ASYNC_TIMEOUT_MS = 6_500L
        private val handoffExecutor = Executors.newSingleThreadExecutor()
        private val callerIdTimeoutScheduler = Executors.newSingleThreadScheduledExecutor { runnable ->
            Thread(runnable, "scamshield-callerid-receiver-timeout").apply { isDaemon = true }
        }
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
        when (normalizedState) {
            "RINGING" -> {
                if (!incomingNumber.isNullOrBlank()) {
                    val pending = goAsync()
                    if (pending != null) {
                        val finished = AtomicBoolean(false)
                        val timeoutRef = AtomicReference<ScheduledFuture<*>?>(null)
                        val finishPending = {
                            if (finished.compareAndSet(false, true)) {
                                timeoutRef.getAndSet(null)?.cancel(false)
                                try {
                                    pending.finish()
                                } catch (error: Exception) {
                                    Log.w(TAG, "CALLER_ID_GO_ASYNC_FINISH_FAILED: ${error.message}")
                                }
                            }
                        }
                        try {
                            val scheduled = callerIdTimeoutScheduler.schedule(
                                { finishPending() },
                                CALLER_ID_ASYNC_TIMEOUT_MS,
                                TimeUnit.MILLISECONDS,
                            )
                            timeoutRef.set(scheduled)
                            if (finished.get()) {
                                scheduled.cancel(false)
                            }
                        } catch (error: RejectedExecutionException) {
                            Log.w(TAG, "CALLER_ID_TIMEOUT_SCHEDULE_FAILED: ${error.message}")
                        }
                        try {
                            CallerIdCoordinator.onIncomingCall(
                                context = appContext,
                                rawNumber = incomingNumber,
                                onComplete = finishPending,
                            )
                        } catch (error: Throwable) {
                            finishPending()
                            throw error
                        }
                    } else {
                        CallerIdCoordinator.onIncomingCall(appContext, incomingNumber)
                    }
                }
            }
            "OFFHOOK", "IDLE" -> {
                CallerIdCoordinator.onCallNoLongerRinging(appContext)
            }
        }
        when (
            val transition = CallHistoryStore.stateMachine.onStateChanged(
                state = normalizedState,
                incomingNumber = incomingNumber,
                nowMs = System.currentTimeMillis(),
            )
        ) {
            is CallStateTransition.Ignore -> return

            is CallStateTransition.UpdateLatestNumber -> {
                Log.i(TAG, "CALL_STATE_UPDATE state=${transition.state} number=${transition.number}")
            }

            is CallStateTransition.Append -> {
                val entry = transition.entry
                Log.i(
                    TAG,
                    "CALL_STATE state=${entry.state} number=${entry.number} duration_s=${entry.durationSec}",
                )
                val endedTrigger = transition.endedTrigger
                if (endedTrigger != null) {
                    val pending = goAsync()
                    try {
                        val workRequest = PostCallScanWorker.buildRequest(
                            trigger = endedTrigger,
                            initialDelayMs = 2_000L,
                        )
                        val operation = WorkManager.getInstance(appContext).enqueue(workRequest)
                        operation.result.addListener(
                            { pending.finish() },
                            handoffExecutor,
                        )
                    } catch (error: Exception) {
                        Log.e(TAG, "ENQUEUE_POSTCALL_ERROR: ${error.message}", error)
                        pending.finish()
                    }
                }
            }
        }
    }
}
