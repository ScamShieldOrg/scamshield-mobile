package com.scamshield.scamshield_mobile.callerid

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import android.widget.Toast
import com.scamshield.scamshield_mobile.call.CallBlockReadiness
import com.scamshield.scamshield_mobile.call.CallNumberMatcher
import com.scamshield.scamshield_mobile.call.CallScreenDecision
import com.scamshield.scamshield_mobile.call.CallScreeningRepository
import com.scamshield.scamshield_mobile.notifications.ScamShieldNotificationPublisher
import com.scamshield.scamshield_mobile.notifications.WatcherAlertNotificationFormatter
import com.scamshield.scamshield_mobile.voip.PostCallConfigStore
import java.util.concurrent.Executor
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.atomic.AtomicBoolean

object CallerIdCoordinator {
    internal sealed class RingingState {
        data object Idle : RingingState()
        data class Ringing(
            val sessionId: Long,
            val canonicalNumber: String,
            val rawNumber: String,
            val startedElapsedMs: Long,
            val notified: Boolean = false,
        ) : RingingState()
    }

    private const val TAG = "ScamShieldCallerId"
    const val MAX_RINGING_DEDUP_MS = 60_000L
    private val mainHandler = Handler(Looper.getMainLooper())
    private val stateLock = Any()
    private var state: RingingState = RingingState.Idle
    private var nextSessionId: Long = 0L

    private val defaultExecutor: Executor = Executors.newFixedThreadPool(2) { runnable ->
        Thread(runnable, "scamshield-callerid-coord").apply { isDaemon = true }
    }

    @Volatile
    internal var executor: Executor = defaultExecutor

    @Volatile
    internal var elapsedClockMs: () -> Long = SystemClock::elapsedRealtime

    @Volatile
    internal var overlayPresenter: (
        context: Context,
        content: CallerIdDisplayContent,
        onBlockClick: () -> Unit,
        onDismissClick: () -> Unit,
        shouldShow: () -> Boolean,
    ) -> Boolean = CallerIdOverlayManager::show

    @Volatile
    internal var overlayDismisser: (Context) -> Unit = CallerIdOverlayManager::dismiss

    @Volatile
    internal var notificationPoster: (
        context: Context,
        canonicalNumber: String,
        displayNumber: String,
        content: CallerIdDisplayContent,
        accountKey: String?,
    ) -> Unit = ScamShieldNotificationPublisher::postCallerId

    @Volatile
    internal var onlineLookup: ((apiBaseUrl: String, rawNumber: String) -> OnlineLookupOutcome)? = null

    @Volatile
    internal var blockReadinessProvider: (Context) -> CallBlockReadiness = CallBlockReadiness::check

    @Volatile
    internal var toastShower: (Context, String) -> Unit = ::showToastOnMain

    fun onIncomingCall(
        context: Context,
        rawNumber: String?,
        alreadyAllowedByScreening: Boolean = false,
        onComplete: (() -> Unit)? = null,
    ) {
        val completed = AtomicBoolean(false)
        val finishOnce = {
            if (completed.compareAndSet(false, true)) {
                try {
                    onComplete?.invoke()
                } catch (error: Exception) {
                    Log.w(TAG, "ON_COMPLETE_CALLBACK_FAILED: ${error.message}")
                }
            }
        }

        val appContext = context.applicationContext
        if (!CallerIdDirectoryStore.isEnabled(appContext)) {
            finishOnce()
            return
        }

        val trimmedRaw = rawNumber?.trim().orEmpty()
        val canonical = CallNumberMatcher.normalize(trimmedRaw)
        if (canonical.length < CallerIdDirectoryClient.MIN_CALLER_ID_DIGITS) {
            finishOnce()
            return
        }

        val nowElapsedMs = elapsedClockMs()
        var dismissPreviousOverlay = false
        var deduplicated = false
        val sessionId = synchronized(stateLock) {
            val current = state
            if (current is RingingState.Ringing) {
                val elapsedSinceStart = nowElapsedMs - current.startedElapsedMs
                if (current.canonicalNumber == canonical && elapsedSinceStart in 0L..MAX_RINGING_DEDUP_MS) {
                    deduplicated = true
                    0L
                } else {
                    dismissPreviousOverlay = true
                    val newId = ++nextSessionId
                    state = RingingState.Ringing(
                        sessionId = newId,
                        canonicalNumber = canonical,
                        rawNumber = trimmedRaw,
                        startedElapsedMs = nowElapsedMs,
                        notified = false,
                    )
                    newId
                }
            } else {
                val newId = ++nextSessionId
                state = RingingState.Ringing(
                    sessionId = newId,
                    canonicalNumber = canonical,
                    rawNumber = trimmedRaw,
                    startedElapsedMs = nowElapsedMs,
                    notified = false,
                )
                newId
            }
        }

        if (deduplicated) {
            finishOnce()
            return
        }

        if (dismissPreviousOverlay) {
            overlayDismisser(appContext)
        }

        try {
            executor.execute {
                try {
                    handleIncomingCallAsync(
                        appContext = appContext,
                        sessionId = sessionId,
                        canonical = canonical,
                        rawNumber = trimmedRaw,
                        alreadyAllowedByScreening = alreadyAllowedByScreening,
                    )
                } finally {
                    finishOnce()
                }
            }
        } catch (error: RejectedExecutionException) {
            Log.w(TAG, "LOOKUP_EXECUTOR_REJECTED: ${error.message}")
            finishOnce()
        } catch (error: RuntimeException) {
            Log.w(TAG, "LOOKUP_EXECUTOR_FAILED: ${error.message}")
            finishOnce()
        }
    }

    fun onCallNoLongerRinging(context: Context) {
        val appContext = context.applicationContext
        synchronized(stateLock) {
            state = RingingState.Idle
        }
        overlayDismisser(appContext)
    }

    fun onBlockActionFromOverlay(
        context: Context,
        canonicalNumber: String,
        rawNumber: String,
        expectedAccountKey: String?,
    ) {
        val appContext = context.applicationContext
        overlayDismisser(appContext)
        val trimmedRaw = rawNumber.trim()
        val normalizedCanonical = CallNumberMatcher.normalize(canonicalNumber)
            .ifEmpty { CallNumberMatcher.normalize(trimmedRaw) }
        val targetNumber = trimmedRaw.ifEmpty { normalizedCanonical }
        if (targetNumber.isEmpty()) return
        val normalizedExpectedAccount = expectedAccountKey?.trim()?.takeIf { it.isNotEmpty() }

        try {
            executor.execute {
                handleBlockActionBlocking(
                    appContext = appContext,
                    canonicalNumber = normalizedCanonical,
                    rawNumber = targetNumber,
                    expectedAccountKey = normalizedExpectedAccount,
                )
            }
        } catch (error: RejectedExecutionException) {
            Log.w(TAG, "BLOCK_ACTION_REJECTED: ${error.message}")
        }
    }

    internal fun currentStateForTesting(): RingingState = synchronized(stateLock) { state }

    internal fun resetForTesting() {
        synchronized(stateLock) {
            state = RingingState.Idle
            nextSessionId = 0L
        }
        executor = defaultExecutor
        elapsedClockMs = SystemClock::elapsedRealtime
        overlayPresenter = CallerIdOverlayManager::show
        overlayDismisser = CallerIdOverlayManager::dismiss
        notificationPoster = ScamShieldNotificationPublisher::postCallerId
        onlineLookup = null
        blockReadinessProvider = CallBlockReadiness::check
        toastShower = ::showToastOnMain
    }

    private fun handleIncomingCallAsync(
        appContext: Context,
        sessionId: Long,
        canonical: String,
        rawNumber: String,
        alreadyAllowedByScreening: Boolean,
    ) {
        if (!isSessionActive(sessionId)) return

        val repository = CallScreeningRepository.getInstance(appContext)
        val accountKey = try {
            repository.getActiveAccountKey()
        } catch (error: Exception) {
            Log.w(TAG, "ACCOUNT_READ_FAILED: ${error.message}")
            null
        }
        val willBeBlockedByScreening = if (!alreadyAllowedByScreening && accountKey != null) {
            try {
                blockReadinessProvider(appContext) == CallBlockReadiness.READY &&
                    repository.evaluateIncomingCall(rawNumber) is CallScreenDecision.Block
            } catch (error: Exception) {
                Log.w(TAG, "BLOCKLIST_CHECK_FAILED: ${error.message}")
                false
            }
        } else {
            false
        }
        if (willBeBlockedByScreening) {
            synchronized(stateLock) {
                val current = state as? RingingState.Ringing
                if (current != null && current.sessionId == sessionId) {
                    state = RingingState.Idle
                }
            }
            return
        }

        val canBlock = accountKey != null
        when (val local = CallerIdDirectoryStore.lookupLocal(appContext, rawNumber)) {
            is LocalLookupResult.CacheHit -> {
                if (!markNotifiedIfStillRinging(sessionId)) return
                val content = CallerIdDisplayFormatter.format(local.match, canBlock = canBlock)
                val displayNumber = local.match.displayNumber.ifBlank { rawNumber }
                notificationPoster(
                    appContext,
                    local.match.canonicalNumber,
                    displayNumber,
                    content,
                    accountKey,
                )
                presentOverlayIfStillRinging(
                    appContext = appContext,
                    sessionId = sessionId,
                    content = content,
                    canonicalNumber = local.match.canonicalNumber,
                    displayNumber = displayNumber,
                    expectedAccountKey = accountKey,
                )
            }

            LocalLookupResult.CachedMiss -> Unit

            LocalLookupResult.NotCached -> {
                val apiBaseUrl = CallerIdDirectoryStore.resolveApiBaseUrl(appContext)
                val outcome = try {
                    val override = onlineLookup
                    if (override != null) {
                        override(apiBaseUrl, rawNumber)
                    } else {
                        CallerIdDirectoryClient.lookupOnlineWithOutcome(
                            apiBaseUrl = apiBaseUrl,
                            rawNumber = rawNumber,
                            allowCleartext = PostCallConfigStore.isDebuggable(appContext),
                        )
                    }
                } catch (error: Exception) {
                    Log.w(TAG, "ONLINE_LOOKUP_FAILED: ${error.message}")
                    OnlineLookupOutcome.Failed
                }
                when (outcome) {
                    is OnlineLookupOutcome.Matched -> {
                        val match = outcome.match
                        CallerIdDirectoryStore.cacheLiveLookup(canonical, match)
                        val content = CallerIdDisplayFormatter.format(match, canBlock = canBlock)
                        val displayNumber = match.displayNumber.ifBlank { rawNumber }
                        notificationPoster(
                            appContext,
                            match.canonicalNumber,
                            displayNumber,
                            content,
                            accountKey,
                        )
                        if (markNotifiedIfStillRinging(sessionId)) {
                            presentOverlayIfStillRinging(
                                appContext = appContext,
                                sessionId = sessionId,
                                content = content,
                                canonicalNumber = match.canonicalNumber,
                                displayNumber = displayNumber,
                                expectedAccountKey = accountKey,
                            )
                        }
                    }

                    OnlineLookupOutcome.NotFound -> {
                        CallerIdDirectoryStore.cacheLiveLookup(canonical, null)
                    }

                    OnlineLookupOutcome.Failed -> Unit
                }
            }
        }
    }

    private fun handleBlockActionBlocking(
        appContext: Context,
        canonicalNumber: String,
        rawNumber: String,
        expectedAccountKey: String?,
    ) {
        val repository = CallScreeningRepository.getInstance(appContext)
        val activeAccountKey = repository.getActiveAccountKey()
        if (activeAccountKey == null ||
            (expectedAccountKey != null && activeAccountKey != expectedAccountKey)
        ) {
            val tagCanonical = canonicalNumber.ifEmpty { CallNumberMatcher.normalize(rawNumber) }
            if (tagCanonical.isNotEmpty()) {
                ScamShieldNotificationPublisher.cancelAndRefreshGroupSummary(
                    context = appContext,
                    tag = "caller_id:$tagCanonical",
                    notificationId = ScamShieldNotificationPublisher.ID_CALLER_ID,
                )
            }
            toastShower(
                appContext,
                "Phiên đăng nhập đã thay đổi. Vui lòng thực hiện trong ScamShield.",
            )
            return
        }
        val blocked = try {
            repository.setNumberBlocked(
                rawNumber = rawNumber,
                blocked = true,
                enableScreening = true,
                accountKey = activeAccountKey,
            ) == true
        } catch (error: Exception) {
            Log.w(TAG, "OVERLAY_BLOCK_FAILED: ${error.message}")
            false
        }
        if (blocked) {
            val tagCanonical = canonicalNumber.ifEmpty { CallNumberMatcher.normalize(rawNumber) }
            if (tagCanonical.isNotEmpty()) {
                ScamShieldNotificationPublisher.cancelAndRefreshGroupSummary(
                    context = appContext,
                    tag = "caller_id:$tagCanonical",
                    notificationId = ScamShieldNotificationPublisher.ID_CALLER_ID,
                )
            }
            val formatted = WatcherAlertNotificationFormatter.formatSender(rawNumber).ifEmpty { rawNumber }
            toastShower(appContext, blockReadinessProvider(appContext).formatBlockedToast(formatted))
        } else {
            toastShower(appContext, "Không thể chặn số này lúc này. Vui lòng thử lại trong ScamShield.")
        }
    }

    private fun isSessionActive(sessionId: Long): Boolean = synchronized(stateLock) {
        val current = state as? RingingState.Ringing
        current != null && current.sessionId == sessionId
    }

    private fun markNotifiedIfStillRinging(sessionId: Long): Boolean = synchronized(stateLock) {
        val current = state as? RingingState.Ringing
        if (current != null && current.sessionId == sessionId) {
            state = current.copy(notified = true)
            true
        } else {
            false
        }
    }

    private fun presentOverlayIfStillRinging(
        appContext: Context,
        sessionId: Long,
        content: CallerIdDisplayContent,
        canonicalNumber: String,
        displayNumber: String,
        expectedAccountKey: String?,
    ) {
        if (!isSessionActive(sessionId)) return
        overlayPresenter(
            appContext,
            content,
            {
                onBlockActionFromOverlay(
                    context = appContext,
                    canonicalNumber = canonicalNumber,
                    rawNumber = displayNumber,
                    expectedAccountKey = expectedAccountKey,
                )
            },
            { overlayDismisser(appContext) },
            { isSessionActive(sessionId) },
        )
    }

    private fun showToastOnMain(appContext: Context, message: String) {
        mainHandler.post {
            Toast.makeText(appContext, message, Toast.LENGTH_SHORT).show()
        }
    }
}
