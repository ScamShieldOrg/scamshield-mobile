package com.scamshield.scamshield_mobile.notifications

import android.app.NotificationManager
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

class NotificationActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.action ?: return
        if (action != ACTION_BLOCK_CALL_NUMBER && action != ACTION_UNWATCH_SMS_SENDER) {
            return
        }
        val appContext = context.applicationContext
        val pendingResult = goAsync()
        actionExecutor.execute {
            try {
                handleActionBlocking(appContext, intent)
            } finally {
                pendingResult?.finish()
            }
        }
    }

    companion object {
        private const val TAG = "ScamShieldNotifyAction"
        const val ACTION_BLOCK_CALL_NUMBER = "com.scamshield.scamshield_mobile.action.BLOCK_CALL_NUMBER"
        const val ACTION_UNWATCH_SMS_SENDER = "com.scamshield.scamshield_mobile.action.UNWATCH_SMS_SENDER"

        const val EXTRA_PHONE_NUMBER = "phone_number"
        const val EXTRA_CANONICAL_SENDER = "canonical_sender"
        const val EXTRA_DISPLAY_SENDER = "display_sender"
        const val EXTRA_NOTIFICATION_TAG = "notification_tag"
        const val EXTRA_NOTIFICATION_ID = "notification_id"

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
            val blocked = try {
                CallScreeningRepository.getInstance(appContext).setNumberBlocked(
                    rawNumber = phone,
                    blocked = true,
                    enableScreening = true,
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
            try {
                SmsAnalysisRepository.getInstance(appContext).removeWatchedSender(canonicalSender)
                cancelAndRefreshNotification(appContext, intent)
                showToast(appContext, "Đã bỏ theo dõi SMS từ $display.")
            } catch (error: Exception) {
                Log.w(TAG, "UNWATCH_SMS_ACTION_FAILED: ${error.message}")
                showToast(appContext, "Không thể bỏ theo dõi người gửi này lúc này.")
            }
        }

        private fun cancelAndRefreshNotification(appContext: Context, intent: Intent) {
            val notificationId = intent.getIntExtra(EXTRA_NOTIFICATION_ID, 0)
            if (notificationId != 0) {
                val tag = intent.getStringExtra(EXTRA_NOTIFICATION_TAG)
                val manager = appContext.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                manager.cancel(tag, notificationId)
            }
            ScamShieldNotificationPublisher.refreshGroupSummary(appContext)
        }

        private fun showToast(appContext: Context, message: String) {
            Handler(Looper.getMainLooper()).post {
                Toast.makeText(appContext, message, Toast.LENGTH_SHORT).show()
            }
        }
    }
}
