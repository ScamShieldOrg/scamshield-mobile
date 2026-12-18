package com.scamshield.scamshield_mobile.call

import android.net.Uri
import android.os.Build
import android.telecom.CallRedirectionService
import android.telecom.PhoneAccountHandle
import android.util.Log
import androidx.annotation.RequiresApi
import com.scamshield.scamshield_mobile.notifications.ScamShieldNotificationPublisher
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicReference

@RequiresApi(Build.VERSION_CODES.Q)
class ScamCallRedirectionService : CallRedirectionService() {
    companion object {
        private const val TAG = "ScamShieldCallRedirect"

        private val redirectionExecutor = Executors.newFixedThreadPool(2) { runnable ->
            Thread(runnable, "scamshield-call-redirect-worker").apply { isDaemon = true }
        }
        private val timeoutScheduler = Executors.newSingleThreadScheduledExecutor { runnable ->
            Thread(runnable, "scamshield-call-redirect-timeout").apply { isDaemon = true }
        }
    }

    override fun onPlaceCall(
        handle: Uri,
        initialPhoneAccount: PhoneAccountHandle,
        allowInteractiveResponse: Boolean,
    ) {
        val rawNumber = handle.schemeSpecificPart ?: ""
        val repository = CallScreeningRepository.getInstance(applicationContext)
        val evaluatedAccountRef = AtomicReference<String?>(null)
        val responder = CallScreeningResponder(
            evaluate = { number ->
                val (accountKey, decision) = repository.evaluateOutgoingCallWithAccount(number)
                evaluatedAccountRef.set(accountKey)
                decision
            },
            respond = { decision ->
                try {
                    if (decision is CallScreenDecision.Block) {
                        cancelCall()
                    } else {
                        placeCallUnmodified()
                    }
                } catch (error: Exception) {
                    Log.w(TAG, "REDIRECT_RESPONSE_FAILED: ${error.message}")
                }
            },
            appendLog = { entry ->
                Log.i(
                    TAG,
                    "REDIRECT raw=${entry.rawNumber} norm=${entry.normalizedNumber} action=${entry.action} reason=${entry.reason} latency_ms=${entry.latencyMs}",
                )
                val evaluatedAccountKey = evaluatedAccountRef.get()
                if (evaluatedAccountKey != null) {
                    repository.appendLog(entry, evaluatedAccountKey)
                }
            },
            notifyBlocked = { number ->
                ScamShieldNotificationPublisher.postBlockedOutgoingCall(this, number)
            },
            executor = redirectionExecutor,
            scheduler = timeoutScheduler,
        )
        responder.screenCall(rawNumber)
    }
}
