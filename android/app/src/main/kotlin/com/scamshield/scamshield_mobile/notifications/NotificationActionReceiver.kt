package com.scamshield.scamshield_mobile.notifications

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.widget.Toast
import com.scamshield.scamshield_mobile.call.CallBlockReadiness
import com.scamshield.scamshield_mobile.call.CallScreeningRepository
import com.scamshield.scamshield_mobile.watcher.SmsAnalysisRepository
import java.util.concurrent.Executor
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException

class NotificationActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.action ?: return
        if (action != ACTION_BLOCK_CALL_NUMBER && action != ACTION_UNWATCH_SMS_SENDER) {
            return
        }
        val appContext = context.applicationContext
        val pendingResult = goAsync()
        try {
            actionExecutor.execute {
                try {
                    handleActionBlocking(appContext, intent)
                } finally {
                    pendingResult?.finish()
                }
            }
        } catch (error: RejectedExecutionException) {
            Log.w(TAG, "NOTIFY_ACTION_REJECTED: ${error.message}")
            pendingResult?.finish()
        }
    }

    companion object {
        private const val TAG = "ScamShieldNotifyAction"
        const val ACTION_BLOCK_CALL_NUMBER = "com.scamshield.scamshield_mobile.action.BLOCK_CALL_NUMBER"
        const val ACTION_UNWATCH_SMS_SENDER = "com.scamshield.scamshield_mobile.action.UNWATCH_SMS_SENDER"

        const val EXTRA_PHONE_NUMBER = "phone_number"
        const val EXTRA_CANONICAL_SENDER = "canonical_sender"
        const val EXTRA_DISPLAY_SENDER = "display_sender"
        const val EXTRA_ACCOUNT_KEY = "account_key"
        const val EXTRA_NOTIFICATION_TAG = "notification_tag"
        const val EXTRA_NOTIFICATION_ID = "notification_id"

        private val mainHandler = Handler(Looper.getMainLooper())
        private val defaultExecutor: Executor = Executors.newSingleThreadExecutor { runnable ->
            Thread(runnable, "scamshield-notify-action").apply { isDaemon = true }
        }

        @Volatile
        internal var actionExecutor: Executor = defaultExecutor

        @Volatile
        internal var blockReadinessProvider: (Context) -> CallBlockReadiness = CallBlockReadiness::check

        internal fun resetExecutorForTesting() {
            actionExecutor = defaultExecutor
            blockReadinessProvider = CallBlockReadiness::check
        }

        internal fun handleActionBlocking(appContext: Context, intent: Intent) {
            when (intent.action) {
                ACTION_BLOCK_CALL_NUMBER -> handleBlockCallNumber(appContext, intent)
                ACTION_UNWATCH_SMS_SENDER -> handleUnwatchSmsSender(appContext, intent)
            }
        }

        private fun handleBlockCallNumber(appContext: Context, intent: Intent) {
            val phone = intent.getStringExtra(EXTRA_PHONE_NUMBER)?.trim().orEmpty()
            if (phone.isEmpty()) return
            val expectedAccountKey = intent.getStringExtra(EXTRA_ACCOUNT_KEY)
                ?.trim()
                ?.takeIf { it.isNotEmpty() }
            val repository = CallScreeningRepository.getInstance(appContext)
            val activeAccountKey = repository.getActiveAccountKey()
            if (activeAccountKey == null ||
                (expectedAccountKey != null && activeAccountKey != expectedAccountKey)
            ) {
                cancelAndRefreshNotification(appContext, intent)
                showToast(
                    appContext,
                    "Phiên đăng nhập đã thay đổi. Vui lòng thực hiện trong ScamShield.",
                )
                return
            }
            val blocked = try {
                repository.setNumberBlocked(
                    rawNumber = phone,
                    blocked = true,
                    enableScreening = true,
                    accountKey = activeAccountKey,
                ) == true
            } catch (error: Exception) {
                Log.w(TAG, "BLOCK_CALL_ACTION_FAILED: ${error.message}")
                false
            }
            if (blocked) {
                cancelAndRefreshNotification(appContext, intent)
                val formatted = WatcherAlertNotificationFormatter.formatSender(phone).ifEmpty { phone }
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
                showToast(appContext, message)
            } else {
                showToast(appContext, "Không thể chặn số này lúc này. Vui lòng thử lại trong ScamShield.")
            }
        }

        private fun handleUnwatchSmsSender(appContext: Context, intent: Intent) {
            val canonicalSender = intent.getStringExtra(EXTRA_CANONICAL_SENDER)?.trim().orEmpty()
            if (canonicalSender.isEmpty()) return
            val display = intent.getStringExtra(EXTRA_DISPLAY_SENDER)?.trim().orEmpty()
                .ifEmpty { WatcherAlertNotificationFormatter.formatSender(canonicalSender) }
                .ifEmpty { canonicalSender }
            val expectedAccountKey = intent.getStringExtra(EXTRA_ACCOUNT_KEY)
                ?.trim()
                ?.takeIf { it.isNotEmpty() }
            val repository = SmsAnalysisRepository.getInstance(appContext)
            val activeAccountKey = repository.getActiveAccountKey()
            if (activeAccountKey == null ||
                (expectedAccountKey != null && activeAccountKey != expectedAccountKey)
            ) {
                cancelAndRefreshNotification(appContext, intent)
                showToast(
                    appContext,
                    "Phiên đăng nhập đã thay đổi. Vui lòng thực hiện trong ScamShield.",
                )
                return
            }
            try {
                val removed = repository.removeWatchedSender(canonicalSender, activeAccountKey)
                if (removed) {
                    cancelAndRefreshNotification(appContext, intent)
                    showToast(appContext, "Đã bỏ theo dõi SMS từ $display.")
                } else if (repository.isWatchedSmsSender(canonicalSender, activeAccountKey) == null) {
                    cancelAndRefreshNotification(appContext, intent)
                    showToast(appContext, "Đầu số $display đã được bỏ theo dõi.")
                } else {
                    showToast(appContext, "Không thể bỏ theo dõi người gửi này lúc này.")
                }
            } catch (error: Exception) {
                Log.w(TAG, "UNWATCH_SMS_ACTION_FAILED: ${error.message}")
                showToast(appContext, "Không thể bỏ theo dõi người gửi này lúc này.")
            }
        }

        private fun cancelAndRefreshNotification(appContext: Context, intent: Intent) {
            val notificationId = intent.getIntExtra(EXTRA_NOTIFICATION_ID, 0)
            val tag = intent.getStringExtra(EXTRA_NOTIFICATION_TAG)
            if (notificationId != 0) {
                ScamShieldNotificationPublisher.cancelAndRefreshGroupSummary(
                    context = appContext,
                    tag = tag,
                    notificationId = notificationId,
                )
            } else {
                ScamShieldNotificationPublisher.refreshGroupSummary(appContext)
            }
        }

        private fun showToast(appContext: Context, message: String) {
            mainHandler.post {
                Toast.makeText(appContext, message, Toast.LENGTH_SHORT).show()
            }
        }
    }
}
