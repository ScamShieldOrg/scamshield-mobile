package com.scamshield.scamshield_mobile.voip

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import android.util.Log
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import androidx.core.app.NotificationCompat

object ScamAlertOverlay {
    private const val TAG = "ScamShieldVoip"
    private const val CHANNEL_ID = "scamshield_voip_alerts"
    private val mainHandler = Handler(Looper.getMainLooper())
    private var currentView: View? = null

    fun show(
        context: Context,
        event: VoiceAlertEvent,
        receivedElapsedMs: Long,
        onRendered: ((Long) -> Unit)? = null,
    ) {
        val appContext = context.applicationContext
        mainHandler.post {
            if (!Settings.canDrawOverlays(appContext)) {
                showFallbackNotification(appContext, event)
                val renderMs = maxOf(0L, SystemClock.elapsedRealtime() - receivedElapsedMs)
                Log.i(TAG, "OVERLAY_FALLBACK_NOTIF verdict=${event.verdict} render_latency_ms=$renderMs")
                onRendered?.invoke(renderMs)
                return@post
            }

            dismissInternal(appContext)
            val windowManager = appContext.getSystemService(Context.WINDOW_SERVICE) as WindowManager
            val banner = LinearLayout(appContext).apply {
                orientation = LinearLayout.VERTICAL
                setBackgroundColor(Color.parseColor("#C62828"))
                setPadding(40, 32, 40, 32)
                elevation = 16f
            }

            val title = TextView(appContext).apply {
                text = "CẢNH BÁO LỪA ĐẢO CUỘC GỌI (${event.verdict})"
                setTextColor(Color.WHITE)
                textSize = 16f
                setTypeface(typeface, Typeface.BOLD)
            }
            val evidenceText = if (event.evidence.isNotEmpty()) {
                "Dấu hiệu: ${event.evidence.joinToString(", ")}"
            } else {
                event.reason
            }
            val body = TextView(appContext).apply {
                text = "${event.reason}\n$evidenceText"
                setTextColor(Color.WHITE)
                textSize = 13f
                setPadding(0, 8, 0, 16)
            }
            val closeButton = Button(appContext).apply {
                text = "Đã hiểu (Ẩn cảnh báo)"
                setOnClickListener { dismiss(appContext) }
            }
            banner.addView(title)
            banner.addView(body)
            banner.addView(closeButton)

            val layoutType = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
            } else {
                @Suppress("DEPRECATION")
                WindowManager.LayoutParams.TYPE_PHONE
            }

            // Positioned at TOP with FLAG_NOT_FOCUSABLE | FLAG_NOT_TOUCH_MODAL so
            // the user can still tap the hang-up button on the call screen.
            val params = WindowManager.LayoutParams(
                WindowManager.LayoutParams.MATCH_PARENT,
                WindowManager.LayoutParams.WRAP_CONTENT,
                layoutType,
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL,
                PixelFormat.TRANSLUCENT,
            ).apply {
                gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
                y = 96
            }

            windowManager.addView(banner, params)
            currentView = banner
            banner.post {
                val renderMs = maxOf(0L, SystemClock.elapsedRealtime() - receivedElapsedMs)
                Log.i(
                    TAG,
                    "OVERLAY_RENDERED verdict=${event.verdict} evidence=${event.evidence.joinToString(",")} render_latency_ms=$renderMs",
                )
                onRendered?.invoke(renderMs)
            }
        }
    }

    fun dismiss(context: Context) {
        val appContext = context.applicationContext
        mainHandler.post { dismissInternal(appContext) }
    }

    fun isShowing(): Boolean = currentView != null

    private fun dismissInternal(context: Context) {
        val view = currentView ?: return
        currentView = null
        try {
            val wm = context.getSystemService(Context.WINDOW_SERVICE) as WindowManager
            wm.removeViewImmediate(view)
        } catch (_: Exception) {
        }
    }

    private fun showFallbackNotification(context: Context, event: VoiceAlertEvent) {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "ScamShield Canh bao cuoc goi thoi gian thuc",
                NotificationManager.IMPORTANCE_HIGH,
            )
            manager.createNotificationChannel(channel)
        }
        val notification = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.stat_sys_warning)
            .setContentTitle("Cảnh báo lừa đảo cuộc gọi: ${event.verdict}")
            .setContentText(event.reason)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .build()
        manager.notify(4109, notification)
    }
}
