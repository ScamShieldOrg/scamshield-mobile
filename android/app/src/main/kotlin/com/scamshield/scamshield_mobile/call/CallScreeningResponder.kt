package com.scamshield.scamshield_mobile.call

import android.os.SystemClock
import android.util.Log
import java.util.concurrent.ExecutorService
import java.util.concurrent.Future
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference

class CallScreeningResponder(
    private val timeoutMs: Long = DEFAULT_SCREENING_TIMEOUT_MS,
    private val evaluate: (String?) -> CallScreenDecision,
    private val respond: (CallScreenDecision) -> Unit,
    private val appendLog: (CallLogEntry) -> Unit,
    private val notifyBlocked: (String) -> Unit,
    private val executor: ExecutorService,
    private val scheduler: ScheduledExecutorService,
    private val nowMs: () -> Long = System::currentTimeMillis,
    private val elapsedMs: () -> Long = SystemClock::elapsedRealtime,
    private val shouldLog: (CallScreenDecision) -> Boolean = {
        it.reason != CallScreeningRepository.REASON_NO_ACTIVE_ACCOUNT
    },
) {
    fun screenIncomingCall(rawNumber: String?) {
        screenCall(rawNumber)
    }

    fun screenCall(rawNumber: String?) {
        val safeRaw = rawNumber.orEmpty()
        val responded = AtomicBoolean(false)
        val startedElapsed = elapsedMs()
        val evalFutureRef = AtomicReference<Future<*>?>(null)
        val timeoutFutureRef = AtomicReference<ScheduledFuture<*>?>(null)

        fun respondOnce(decision: CallScreenDecision, isTimeout: Boolean): Boolean {
            if (!responded.compareAndSet(false, true)) return false
            if (!isTimeout) {
                timeoutFutureRef.get()?.cancel(false)
            }
            try {
                respond(decision)
            } catch (error: Exception) {
                Log.w(TAG, "RESPOND_TO_CALL_FAILED: ${error.message}")
            }

            val latencyMs = maxOf(0L, elapsedMs() - startedElapsed)
            val logEntry = CallLogEntry(
                timestampMs = nowMs(),
                rawNumber = safeRaw,
                normalizedNumber = decision.normalizedNumber,
                action = if (decision is CallScreenDecision.Block) "BLOCKED" else "ALLOWED",
                reason = decision.reason,
                latencyMs = latencyMs,
            )
            val logAllowed = shouldLog(decision)
            val postResponseWork = Runnable {
                if (logAllowed) {
                    try {
                        appendLog(logEntry)
                    } catch (error: Exception) {
                        Log.w(TAG, "APPEND_LOG_FAILED: ${error.message}")
                    }
                }
                if (decision is CallScreenDecision.Block) {
                    try {
                        notifyBlocked(decision.normalizedNumber.ifEmpty { safeRaw })
                    } catch (error: Exception) {
                        Log.w(TAG, "NOTIFY_BLOCKED_FAILED: ${error.message}")
                    }
                }
            }
            if (isTimeout) {
                try {
                    executor.execute(postResponseWork)
                } catch (error: RejectedExecutionException) {
                    Log.w(TAG, "POST_TIMEOUT_LOG_DROPPED: ${error.message}")
                }
            } else {
                postResponseWork.run()
            }
            return true
        }

        val timeoutFuture = try {
            scheduler.schedule(
                {
                    val fallback = CallScreenDecision.Allow(
                        normalizedNumber = CallNumberMatcher.normalize(safeRaw),
                        reason = "db_timeout",
                    )
                    respondOnce(fallback, isTimeout = true)
                    evalFutureRef.get()?.cancel(true)
                },
                timeoutMs,
                TimeUnit.MILLISECONDS,
            )
        } catch (error: RejectedExecutionException) {
            Log.w(TAG, "SCREEN_TIMEOUT_SCHEDULE_REJECTED: ${error.message}")
            null
        }
        timeoutFutureRef.set(timeoutFuture)
        if (responded.get()) {
            timeoutFuture?.cancel(false)
        }

        try {
            val evalFuture = executor.submit {
                val decision = try {
                    evaluate(safeRaw)
                } catch (error: Exception) {
                    Log.w(TAG, "EVALUATE_CALL_FAILED: ${error.message}")
                    CallScreenDecision.Allow(
                        normalizedNumber = CallNumberMatcher.normalize(safeRaw),
                        reason = "db_error",
                    )
                }
                respondOnce(decision, isTimeout = false)
            }
            evalFutureRef.set(evalFuture)
            if (responded.get()) {
                evalFuture.cancel(true)
            }
        } catch (error: RejectedExecutionException) {
            Log.w(TAG, "SCREEN_EXECUTOR_REJECTED: ${error.message}")
            respondOnce(
                CallScreenDecision.Allow(
                    normalizedNumber = CallNumberMatcher.normalize(safeRaw),
                    reason = "executor_rejected",
                ),
                isTimeout = false,
            )
        }
    }

    companion object {
        private const val TAG = "ScamShieldCallScreen"
        const val DEFAULT_SCREENING_TIMEOUT_MS = 1_500L
    }
}
