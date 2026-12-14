package com.scamshield.scamshield_mobile.callerid

import android.app.KeyguardManager
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.text.TextUtils
import android.util.Log
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import java.util.concurrent.atomic.AtomicLong
import kotlin.math.abs

object CallerIdOverlayManager {
    private const val TAG = "ScamShieldCallerId"
    const val AUTO_DISMISS_DELAY_MS = 60_000L
    private const val MAX_OVERLAY_WIDTH_DP = 460
    private const val FALLBACK_STATUS_BAR_DP = 28
    private const val UNLOCKED_BANNER_CLEARANCE_DP = 132
    private const val LOCKED_MIN_TOP_GAP_DP = 24
    private const val BOTTOM_SAFE_RESERVE_DP = 120
    private const val ESTIMATED_CARD_HEIGHT_DP = 240
    private const val BLACKLIST_START_COLOR = 0xFFB91C1C.toInt()
    private const val BLACKLIST_END_COLOR = 0xFF7F1D1D.toInt()
    private const val BLACKLIST_PILL_COLOR = 0xFFEF4444.toInt()
    private const val WHITELIST_START_COLOR = 0xFF1E3A8A.toInt()
    private const val WHITELIST_END_COLOR = 0xFF0F172A.toInt()
    private const val WHITELIST_PILL_COLOR = 0xFF2563EB.toInt()
    private const val TRANSLUCENT_WHITE_15 = 0x26FFFFFF
    private const val TRANSLUCENT_WHITE_20 = 0x33FFFFFF
    private const val TRANSLUCENT_WHITE_30 = 0x4DFFFFFF
    private const val MUTED_TEXT_COLOR = 0xFFE2E8F0.toInt()

    private val mainHandler = Handler(Looper.getMainLooper())
    private val overlayGeneration = AtomicLong(0L)
    private var activeOverlayView: View? = null
    private var pendingAutoDismissRunnable: Runnable? = null

    fun canDrawOverlays(context: Context): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            Settings.canDrawOverlays(context.applicationContext)
        } else {
            true
        }
    }

    fun show(
        context: Context,
        content: CallerIdDisplayContent,
        onBlockClick: () -> Unit,
        onDismissClick: () -> Unit,
        shouldShow: () -> Boolean = { true },
    ): Boolean {
        val appContext = context.applicationContext
        if (!canDrawOverlays(appContext)) {
            Log.i(TAG, "OVERLAY_SKIPPED_NO_PERMISSION")
            return false
        }
        val generation = overlayGeneration.incrementAndGet()
        runOnMain {
            if (overlayGeneration.get() != generation || !shouldShow()) {
                return@runOnMain
            }
            if (!canDrawOverlays(appContext)) {
                return@runOnMain
            }
            val windowManager = appContext.getSystemService(Context.WINDOW_SERVICE) as? WindowManager
                ?: return@runOnMain

            val params = createLayoutParams(appContext)
            val rootView = buildOverlayView(
                context = appContext,
                content = content,
                windowManager = windowManager,
                params = params,
                onBlockClick = onBlockClick,
                onDismissClick = onDismissClick,
            )
            if (overlayGeneration.get() != generation || !shouldShow()) {
                return@runOnMain
            }
            removeActiveViewOnMain(windowManager)
            try {
                windowManager.addView(rootView, params)
                activeOverlayView = rootView
                scheduleAutoDismissOnMain(appContext, generation)
            } catch (error: Exception) {
                Log.w(TAG, "OVERLAY_ADD_FAILED: ${error.message}")
                activeOverlayView = null
            }
        }
        return true
    }

    fun dismiss(context: Context) {
        val appContext = context.applicationContext
        overlayGeneration.incrementAndGet()
        runOnMain {
            cancelPendingAutoDismissOnMain()
            val windowManager = appContext.getSystemService(Context.WINDOW_SERVICE) as? WindowManager
                ?: return@runOnMain
            removeActiveViewOnMain(windowManager)
        }
    }

    private fun cancelPendingAutoDismissOnMain() {
        val existing = pendingAutoDismissRunnable ?: return
        pendingAutoDismissRunnable = null
        mainHandler.removeCallbacks(existing)
    }

    private fun scheduleAutoDismissOnMain(appContext: Context, generation: Long) {
        cancelPendingAutoDismissOnMain()
        val runnable = Runnable {
            pendingAutoDismissRunnable = null
            if (overlayGeneration.get() != generation) {
                return@Runnable
            }
            val windowManager = appContext.getSystemService(Context.WINDOW_SERVICE) as? WindowManager
                ?: return@Runnable
            removeActiveViewOnMain(windowManager)
        }
        pendingAutoDismissRunnable = runnable
        mainHandler.postDelayed(runnable, AUTO_DISMISS_DELAY_MS)
    }

    private fun removeActiveViewOnMain(windowManager: WindowManager) {
        cancelPendingAutoDismissOnMain()
        val view = activeOverlayView ?: return
        activeOverlayView = null
        try {
            windowManager.removeViewImmediate(view)
        } catch (error: Exception) {
            try {
                windowManager.removeView(view)
            } catch (_: Exception) {
                Log.w(TAG, "OVERLAY_REMOVE_FAILED: ${error.message}")
            }
        }
    }

    internal fun resolveInitialOverlayY(
        screenHeightPx: Int,
        statusBarHeightPx: Int,
        isKeyguardLocked: Boolean,
        unlockedBannerClearancePx: Int,
        lockedMinTopGapPx: Int,
        bottomSafeReservePx: Int,
        estimatedCardHeightPx: Int,
    ): Int {
        if (screenHeightPx <= 0) {
            return statusBarHeightPx + unlockedBannerClearancePx
        }
        val maxSafeY = (screenHeightPx - estimatedCardHeightPx - bottomSafeReservePx)
            .coerceAtLeast(statusBarHeightPx)
        return if (isKeyguardLocked) {
            val desiredY = (screenHeightPx * 0.36f).toInt()
            val minY = statusBarHeightPx + lockedMinTopGapPx
            desiredY.coerceIn(minOf(minY, maxSafeY), maxSafeY)
        } else {
            val minBannerClearanceY = statusBarHeightPx + unlockedBannerClearancePx
            val proportionalY = (screenHeightPx * 0.21f).toInt()
            val desiredY = maxOf(minBannerClearanceY, proportionalY)
            desiredY.coerceAtMost(maxSafeY).coerceAtLeast(minOf(minBannerClearanceY, maxSafeY))
        }
    }

    private fun isKeyguardLocked(context: Context): Boolean {
        return (context.getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager)
            ?.isKeyguardLocked == true
    }

    @Suppress("DEPRECATION")
    private fun createLayoutParams(context: Context): WindowManager.LayoutParams {
        val windowType = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        } else {
            WindowManager.LayoutParams.TYPE_PHONE
        }
        val flags = WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
            WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or
            WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
            WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON
        val displayMetrics = context.resources.displayMetrics
        val screenWidth = displayMetrics.widthPixels
        val cappedWidth = if (screenWidth > 0) {
            minOf(screenWidth, dp(context, MAX_OVERLAY_WIDTH_DP))
        } else {
            WindowManager.LayoutParams.MATCH_PARENT
        }
        val initialY = resolveInitialOverlayY(
            screenHeightPx = displayMetrics.heightPixels,
            statusBarHeightPx = resolveStatusBarHeight(context),
            isKeyguardLocked = isKeyguardLocked(context),
            unlockedBannerClearancePx = dp(context, UNLOCKED_BANNER_CLEARANCE_DP),
            lockedMinTopGapPx = dp(context, LOCKED_MIN_TOP_GAP_DP),
            bottomSafeReservePx = dp(context, BOTTOM_SAFE_RESERVE_DP),
            estimatedCardHeightPx = dp(context, ESTIMATED_CARD_HEIGHT_DP),
        )
        return WindowManager.LayoutParams(
            cappedWidth,
            WindowManager.LayoutParams.WRAP_CONTENT,
            windowType,
            flags,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
            y = initialY
        }
    }

    internal fun buildOverlayView(
        context: Context,
        content: CallerIdDisplayContent,
        windowManager: WindowManager,
        params: WindowManager.LayoutParams,
        onBlockClick: () -> Unit,
        onDismissClick: () -> Unit,
    ): View {
        val horizontalMargin = dp(context, 16)
        val verticalPadding = dp(context, 6)
        val root = FrameLayout(context).apply {
            setPadding(horizontalMargin, verticalPadding, horizontalMargin, verticalPadding)
            clipToPadding = false
            clipChildren = false
        }

        val startColor = if (content.isBlacklist) BLACKLIST_START_COLOR else WHITELIST_START_COLOR
        val endColor = if (content.isBlacklist) BLACKLIST_END_COLOR else WHITELIST_END_COLOR
        val pillColor = if (content.isBlacklist) BLACKLIST_PILL_COLOR else WHITELIST_PILL_COLOR

        val cardBackground = GradientDrawable(
            GradientDrawable.Orientation.TL_BR,
            intArrayOf(startColor, endColor),
        ).apply {
            cornerRadius = dp(context, 20).toFloat()
            setStroke(dp(context, 1), TRANSLUCENT_WHITE_20)
        }

        val card = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            background = cardBackground
            elevation = dp(context, 12).toFloat()
            accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
            val horizontalPad = dp(context, 20)
            val verticalPad = dp(context, 16)
            setPadding(horizontalPad, verticalPad, horizontalPad, verticalPad)
            layoutParams = FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
            )
        }

        val brandHeaderRow = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                gravity = Gravity.CENTER_HORIZONTAL
            }
        }

        val badgeSize = dp(context, 24)
        val iconBadge = FrameLayout(context).apply {
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(TRANSLUCENT_WHITE_15)
                setStroke(dp(context, 1), TRANSLUCENT_WHITE_30)
            }
            layoutParams = LinearLayout.LayoutParams(badgeSize, badgeSize)
        }
        val shieldIconSize = dp(context, 14)
        iconBadge.addView(
            ShieldGlyphView(context, isWarning = content.isBlacklist).apply {
                layoutParams = FrameLayout.LayoutParams(
                    shieldIconSize,
                    shieldIconSize,
                    Gravity.CENTER,
                )
            },
        )

        val brandLabel = TextView(context).apply {
            text = "ScamShield"
            setTextColor(MUTED_TEXT_COLOR)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f)
            typeface = Typeface.DEFAULT_BOLD
            letterSpacing = 0.04f
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                marginStart = dp(context, 7)
            }
        }

        brandHeaderRow.addView(iconBadge)
        brandHeaderRow.addView(brandLabel)
        card.addView(brandHeaderRow)

        if (content.formattedNumber.isNotEmpty()) {
            val numberView = TextView(context).apply {
                text = content.formattedNumber
                setTextColor(Color.WHITE)
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 23f)
                typeface = Typeface.DEFAULT_BOLD
                letterSpacing = 0.02f
                gravity = Gravity.CENTER_HORIZONTAL
                textAlignment = View.TEXT_ALIGNMENT_CENTER
                maxLines = 1
                ellipsize = TextUtils.TruncateAt.END
                layoutParams = LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                ).apply {
                    topMargin = dp(context, 10)
                }
            }
            card.addView(numberView)
        }

        val titleView = TextView(context).apply {
            text = content.primaryTitle
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 15.5f)
            typeface = Typeface.DEFAULT_BOLD
            gravity = Gravity.CENTER_HORIZONTAL
            textAlignment = View.TEXT_ALIGNMENT_CENTER
            maxLines = 2
            ellipsize = TextUtils.TruncateAt.END
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                topMargin = dp(context, 6)
            }
        }
        card.addView(titleView)

        val pillView = TextView(context).apply {
            text = content.brandBadge
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 11.5f)
            typeface = Typeface.DEFAULT_BOLD
            gravity = Gravity.CENTER
            background = GradientDrawable().apply {
                cornerRadius = dp(context, 999).toFloat()
                setColor(pillColor)
            }
            setPadding(dp(context, 12), dp(context, 4), dp(context, 12), dp(context, 4))
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                gravity = Gravity.CENTER_HORIZONTAL
                topMargin = dp(context, 8)
            }
        }
        card.addView(pillView)

        val subtitleView = TextView(context).apply {
            text = content.subtitleLine
            setTextColor(MUTED_TEXT_COLOR)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f)
            gravity = Gravity.CENTER_HORIZONTAL
            textAlignment = View.TEXT_ALIGNMENT_CENTER
            maxLines = 2
            ellipsize = TextUtils.TruncateAt.END
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                topMargin = dp(context, 6)
            }
        }
        card.addView(subtitleView)

        val divider = View(context).apply {
            setBackgroundColor(TRANSLUCENT_WHITE_15)
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                dp(context, 1),
            ).apply {
                topMargin = dp(context, 14)
            }
        }
        card.addView(divider)

        val actionRow = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                topMargin = dp(context, 12)
            }
        }

        if (content.showBlockAction) {
            val blockButton = TextView(context).apply {
                text = "Chặn số này"
                setTextColor(BLACKLIST_START_COLOR)
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 13.5f)
                typeface = Typeface.DEFAULT_BOLD
                gravity = Gravity.CENTER
                background = GradientDrawable().apply {
                    cornerRadius = dp(context, 12).toFloat()
                    setColor(Color.WHITE)
                }
                setPadding(dp(context, 12), dp(context, 10), dp(context, 12), dp(context, 10))
                layoutParams = LinearLayout.LayoutParams(
                    0,
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                    1f,
                ).apply {
                    marginEnd = dp(context, 10)
                }
                setOnClickListener { onBlockClick() }
            }
            val dismissButton = TextView(context).apply {
                text = "Đóng"
                setTextColor(Color.WHITE)
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 13.5f)
                typeface = Typeface.DEFAULT_BOLD
                gravity = Gravity.CENTER
                background = GradientDrawable().apply {
                    cornerRadius = dp(context, 12).toFloat()
                    setColor(TRANSLUCENT_WHITE_15)
                    setStroke(dp(context, 1), TRANSLUCENT_WHITE_30)
                }
                setPadding(dp(context, 12), dp(context, 10), dp(context, 12), dp(context, 10))
                layoutParams = LinearLayout.LayoutParams(
                    0,
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                    1f,
                )
                setOnClickListener { onDismissClick() }
            }
            actionRow.addView(blockButton)
            actionRow.addView(dismissButton)
        } else {
            val dismissButton = TextView(context).apply {
                text = "Đóng"
                setTextColor(Color.WHITE)
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 13.5f)
                typeface = Typeface.DEFAULT_BOLD
                gravity = Gravity.CENTER
                minWidth = dp(context, 148)
                background = GradientDrawable().apply {
                    cornerRadius = dp(context, 12).toFloat()
                    setColor(TRANSLUCENT_WHITE_15)
                    setStroke(dp(context, 1), TRANSLUCENT_WHITE_30)
                }
                setPadding(dp(context, 24), dp(context, 10), dp(context, 24), dp(context, 10))
                layoutParams = LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                )
                setOnClickListener { onDismissClick() }
            }
            actionRow.addView(dismissButton)
        }
        card.addView(actionRow)

        attachVerticalDragListener(
            context = context,
            dragHandle = card,
            overlayRoot = root,
            windowManager = windowManager,
            params = params,
        )

        root.addView(card)
        return root
    }

    private fun attachVerticalDragListener(
        context: Context,
        dragHandle: View,
        overlayRoot: View,
        windowManager: WindowManager,
        params: WindowManager.LayoutParams,
    ) {
        val touchSlop = ViewConfiguration.get(context).scaledTouchSlop
        val minY = resolveStatusBarHeight(context)
        var initialY = 0
        var initialTouchY = 0f
        var dragging = false

        dragHandle.setOnTouchListener { v, event ->
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    initialY = params.y
                    initialTouchY = event.rawY
                    dragging = false
                    true
                }

                MotionEvent.ACTION_MOVE -> {
                    val deltaY = (event.rawY - initialTouchY).toInt()
                    if (!dragging && abs(deltaY) > touchSlop) {
                        dragging = true
                    }
                    if (dragging) {
                        val overlayHeight = overlayRoot.height.takeIf { it > 0 }
                            ?: dp(context, ESTIMATED_CARD_HEIGHT_DP)
                        val maxY = (overlayRoot.resources.displayMetrics.heightPixels - overlayHeight)
                            .coerceAtLeast(minY)
                        params.y = (initialY + deltaY).coerceIn(minY, maxY)
                        try {
                            windowManager.updateViewLayout(overlayRoot, params)
                        } catch (_: Exception) {
                        }
                    }
                    true
                }

                MotionEvent.ACTION_UP -> {
                    if (!dragging) {
                        v.performClick()
                    }
                    dragging
                }

                MotionEvent.ACTION_CANCEL -> {
                    dragging
                }

                else -> false
            }
        }
    }

    private fun resolveStatusBarHeight(context: Context): Int {
        val resourceId = context.resources.getIdentifier("status_bar_height", "dimen", "android")
        val height = if (resourceId > 0) context.resources.getDimensionPixelSize(resourceId) else 0
        return if (height > 0) height else dp(context, FALLBACK_STATUS_BAR_DP)
    }

    private fun runOnMain(block: () -> Unit) {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            block()
        } else {
            mainHandler.post(block)
        }
    }

    private fun dp(context: Context, value: Int): Int {
        return TypedValue.applyDimension(
            TypedValue.COMPLEX_UNIT_DIP,
            value.toFloat(),
            context.resources.displayMetrics,
        ).toInt()
    }

    private class ShieldGlyphView(
        context: Context,
        private val isWarning: Boolean,
    ) : View(context) {
        private val strokePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.WHITE
            style = Paint.Style.STROKE
            strokeCap = Paint.Cap.ROUND
            strokeJoin = Paint.Join.ROUND
        }
        private val fillPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.WHITE
            style = Paint.Style.FILL
        }
        private val shieldPath = Path()
        private val checkPath = Path()

        override fun onDraw(canvas: Canvas) {
            super.onDraw(canvas)
            val w = width.toFloat()
            val h = height.toFloat()
            if (w <= 0f || h <= 0f) return

            strokePaint.strokeWidth = w * 0.09f
            shieldPath.reset()
            shieldPath.moveTo(w * 0.50f, h * 0.08f)
            shieldPath.lineTo(w * 0.86f, h * 0.22f)
            shieldPath.lineTo(w * 0.86f, h * 0.52f)
            shieldPath.cubicTo(w * 0.86f, h * 0.74f, w * 0.68f, h * 0.86f, w * 0.50f, h * 0.94f)
            shieldPath.cubicTo(w * 0.32f, h * 0.86f, w * 0.14f, h * 0.74f, w * 0.14f, h * 0.52f)
            shieldPath.lineTo(w * 0.14f, h * 0.22f)
            shieldPath.close()
            canvas.drawPath(shieldPath, strokePaint)

            if (isWarning) {
                canvas.drawLine(w * 0.50f, h * 0.32f, w * 0.50f, h * 0.57f, strokePaint)
                canvas.drawCircle(w * 0.50f, h * 0.70f, w * 0.055f, fillPaint)
            } else {
                checkPath.reset()
                checkPath.moveTo(w * 0.33f, h * 0.51f)
                checkPath.lineTo(w * 0.45f, h * 0.64f)
                checkPath.lineTo(w * 0.69f, h * 0.38f)
                canvas.drawPath(checkPath, strokePaint)
            }
        }
    }
}
