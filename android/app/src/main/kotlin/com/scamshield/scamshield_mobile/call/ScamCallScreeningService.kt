package com.scamshield.scamshield_mobile.call

import android.telecom.Call
import android.telecom.CallScreeningService
import android.util.Log
import com.scamshield.scamshield_mobile.callerid.CallerIdCoordinator
import com.scamshield.scamshield_mobile.notifications.ScamShieldNotificationPublisher
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicReference

class ScamCallScreeningService : CallScreeningService() {
    companion object {
        private const val TAG = "ScamShieldCallScreen"

        private val screeningExecutor = Executors.newFixedThreadPool(2) { runnable ->
            Thread(runnable, "scamshield-call-screen-worker").apply { isDaemon = true }
        }
        private val timeoutScheduler = Executors.newSingleThreadScheduledExecutor { runnable ->
            Thread(runnable, "scamshield-call-screen-timeout").apply { isDaemon = true }
        }
    }

    override fun onScreenCall(callDetails: Call.Details) {
        if (callDetails.callDirection != Call.Details.DIRECTION_INCOMING) {
            respondToCall(callDetails, CallResponse.Builder().build())
            return
        }

        val rawNumber = callDetails.handle?.schemeSpecificPart ?: ""
        val repository = CallScreeningRepository.getInstance(applicationContext)
        val evaluatedAccountRef = AtomicReference<String?>(null)
        val responder = CallScreeningResponder(
            evaluate = { number ->
                val (accountKey, decision) = repository.evaluateIncomingCallWithAccount(number)
                evaluatedAccountRef.set(accountKey)
                decision
            },
            respond = { decision ->
                val disallow = decision is CallScreenDecision.Block
                val response = if (disallow) {
                    CallResponse.Builder()
                        .setDisallowCall(true)
                        .setRejectCall(true)
                        .setSkipCallLog(false)
                        .setSkipNotification(true)
                        .build()
                } else {
                    CallResponse.Builder().build()
                }
                respondToCall(callDetails, response)
                when (decision) {
                    is CallScreenDecision.Allow -> {
                        CallerIdCoordinator.onIncomingCall(
                            context = applicationContext,
                            rawNumber = rawNumber,
                            alreadyAllowedByScreening = true,
                        )
                    }
                    is CallScreenDecision.Block -> {
                        CallerIdCoordinator.onCallNoLongerRinging(applicationContext)
                    }
                }
            },
            appendLog = { entry ->
                Log.i(
                    TAG,
                    "SCREEN raw=${entry.rawNumber} norm=${entry.normalizedNumber} action=${entry.action} reason=${entry.reason} latency_ms=${entry.latencyMs}",
                )
                repository.appendLog(entry, evaluatedAccountRef.get())
            },
            notifyBlocked = { number -> ScamShieldNotificationPublisher.postBlockedCall(this, number) },
            executor = screeningExecutor,
            scheduler = timeoutScheduler,
        )
        responder.screenIncomingCall(rawNumber)
    }
}
