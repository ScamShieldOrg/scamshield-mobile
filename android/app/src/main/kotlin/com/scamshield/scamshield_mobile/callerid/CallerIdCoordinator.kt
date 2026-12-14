package com.scamshield.scamshield_mobile.callerid

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.widget.Toast
import com.scamshield.scamshield_mobile.call.CallBlockReadiness
import com.scamshield.scamshield_mobile.call.CallNumberMatcher
import com.scamshield.scamshield_mobile.call.CallScreeningRepository
import com.scamshield.scamshield_mobile.notifications.ScamShieldNotificationPublisher
import com.scamshield.scamshield_mobile.notifications.WatcherAlertNotificationFormatter
import java.util.concurrent.Executor
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException

object CallerIdCoordinator {
    internal sealed class RingingState {
        data object Idle : RingingState()
        data class Ringing(
            val sessionId: Long,
            val canonicalNumber: String,
            val rawNumber: String,
            val notified: Boolean = false,
        ) : RingingState()
    }

    private const val TAG = "ScamShieldCallerId"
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
    internal var overlayPresenter: (
        context: Context,
        content: CallerIdDisplayContent,
        onBlockClick: () -> Unit,
        onDismissClick: () -> Unit,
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
    internal var onlineLookup: (apiBaseUrl: String, rawNumber: String) -> OnlineLookupOutcome = { baseUrl, number ->
        CallerIdDirectoryClient.lookupOnlineWithOutcome(baseUrl, number)
    }

    @Volatile
    internal var blockReadinessProvider: (Context) -> CallBlockReadiness = CallBlockReadiness::check

    @Volatile
    internal var toastShower: (Context, String) -> Unit = ::showToastOnMain

    fun onIncomingCall(context: Context, rawNumber: String?) {
        val appContext = context.applicationContext
        if (!CallerIdDirectoryStore.isEnabled(appContext)) return

        val trimmedRaw = rawNumber?.trim().orEmpty()
        val canonical = CallNumberMatcher.normalize(trimmedRaw)
        if (canonical.length < CallerIdDirectoryClient.MIN_CALLER_ID_DIGITS) return

        var dismissPreviousOverlay = false
        val sessionId = synchronized(stateLock) {
            val current = state
            if (current is RingingState.Ringing) {
                if (current.canonicalNumber == canonical) {
                    return
                }
                dismissPreviousOverlay = true
            }
            val newId = ++nextSessionId
            state = RingingState.Ringing(
                sessionId = newId,
                canonicalNumber = canonical,
                rawNumber = trimmedRaw,
                notified = false,
            )
            newId
        }

        if (dismissPreviousOverlay) {
            overlayDismisser(appContext)
        }

        try {
            executor.execute {
                handleIncomingCallAsync(
                    appContext = appContext,
                    sessionId = sessionId,
                    canonical = canonical,
                    rawNumber = trimmedRaw,
                )
            }
        } catch (error: RejectedExecutionException) {
            Log.w(TAG, "LOOKUP_EXECUTOR_REJECTED: ${error.message}")
        }
    }

    fun onCallNoLongerRinging(context: Context) {
        val appContext = context.applicationContext
        synchronized(stateLock) {
            state = RingingState.Idle
        }
        overlayDismisser(appContext)
    }

    fun onBlockActionFromOverlay(context: Context, rawNumber: String) {
        val appContext = context.applicationContext
        overlayDismisser(appContext)
        val trimmed = rawNumber.trim()
        if (trimmed.isEmpty()) return

        try {
            executor.execute {
                handleBlockActionBlocking(appContext, trimmed)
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
        overlayPresenter = CallerIdOverlayManager::show
        overlayDismisser = CallerIdOverlayManager::dismiss
        notificationPoster = ScamShieldNotificationPublisher::postCallerId
        onlineLookup = { baseUrl, number -> CallerIdDirectoryClient.lookupOnlineWithOutcome(baseUrl, number) }
        blockReadinessProvider = CallBlockReadiness::check
        toastShower = ::showToastOnMain
    }

    private fun handleIncomingCallAsync(
        appContext: Context,
        sessionId: Long,
        canonical: String,
        rawNumber: String,
    ) {
        if (!isSessionActive(sessionId)) return

        val repository = CallScreeningRepository.getInstance(appContext)
        val accountKey = try {
            repository.getActiveAccountKey()
        } catch (error: Exception) {
            Log.w(TAG, "ACCOUNT_READ_FAILED: ${error.message}")
            null
        }
        val personallyBlocked = if (accountKey != null) {
            try {
                repository.isNumberBlocked(rawNumber, accountKey)
            } catch (error: Exception) {
                Log.w(TAG, "BLOCKLIST_CHECK_FAILED: ${error.message}")
                false
            }
        } else {
            false
        }
        if (personallyBlocked) {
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
                presentOverlayIfStillRinging(appContext, sessionId, content, displayNumber)
            }

            LocalLookupResult.CachedMiss -> Unit

            LocalLookupResult.NotCached -> {
                val apiBaseUrl = CallerIdDirectoryStore.resolveApiBaseUrl(appContext)
                val outcome = try {
                    onlineLookup(apiBaseUrl, rawNumber)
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
                            presentOverlayIfStillRinging(appContext, sessionId, content, displayNumber)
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

    private fun handleBlockActionBlocking(appContext: Context, rawNumber: String) {
        val repository = CallScreeningRepository.getInstance(appContext)
        val activeAccountKey = repository.getActiveAccountKey()
        if (activeAccountKey == null) {
            toastShower(appContext, "Vui lòng đăng nhập ScamShield để chặn số điện thoại.")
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
            val canonical = CallNumberMatcher.normalize(rawNumber)
            if (canonical.isNotEmpty()) {
                ScamShieldNotificationPublisher.cancelAndRefreshGroupSummary(
                    context = appContext,
                    tag = "caller_id:$canonical",
                    notificationId = ScamShieldNotificationPublisher.ID_CALLER_ID,
                )
            }
            val formatted = WatcherAlertNotificationFormatter.formatSender(rawNumber).ifEmpty { rawNumber }
            val message = when (blockReadinessProvider(appContext)) {
                CallBlockReadiness.READY ->
                    "Đã chặn số $formatted trong ScamShield."
                CallBlockReadiness.MISSING_SCREENING_ROLE ->
                    "Đã thêm $formatted vào danh sách chặn. Hãy bật quyền Chặn cuộc gọi trong ScamShield."
                CallBlockReadiness.MISSING_CONTACTS_PERMISSION ->
                    "Đã chặn số $formatted. Cấp quyền Danh bạ trong ScamShield để chặn cả số đã lưu."
                CallBlockReadiness.UNAVAILABLE ->
                    "Đã lưu $formatted vào danh sách chặn. Thiết bị này chưa hỗ trợ tự động chặn cuộc gọi."
            }
            toastShower(appContext, message)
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
        displayNumber: String,
    ) {
        if (!isSessionActive(sessionId)) return
        overlayPresenter(
            appContext,
            content,
            { onBlockActionFromOverlay(appContext, displayNumber) },
            { overlayDismisser(appContext) },
        )
    }

    private fun showToastOnMain(appContext: Context, message: String) {
        mainHandler.post {
            Toast.makeText(appContext, message, Toast.LENGTH_SHORT).show()
        }
    }
}
