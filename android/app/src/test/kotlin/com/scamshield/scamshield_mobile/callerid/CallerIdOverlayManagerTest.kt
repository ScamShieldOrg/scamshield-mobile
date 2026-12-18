package com.scamshield.scamshield_mobile.callerid

import android.animation.Animator
import android.animation.AnimatorSet
import android.animation.ObjectAnimator
import android.animation.ValueAnimator
import android.content.Context
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.TextView
import androidx.test.core.app.ApplicationProvider
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows
import org.robolectric.annotation.Config
import java.util.concurrent.atomic.AtomicInteger

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33])
class CallerIdOverlayManagerTest {
    private lateinit var context: Context
    private lateinit var windowManager: WindowManager

    @Before
    fun setUp() {
        CallerIdOverlayManager.resetForTesting()
        context = ApplicationProvider.getApplicationContext()
        windowManager = context.getSystemService(Context.WINDOW_SERVICE) as WindowManager
    }

    @After
    fun tearDown() {
        CallerIdOverlayManager.resetForTesting()
    }

    @Test
    fun resolveInitialOverlayY_unlockedStandardPhone_clearsBannerAndProportionalHeight() {
        val screenHeight = 2400
        val density = 3
        val statusBar = 28 * density
        val bannerClearance = 132 * density
        val lockedMinGap = 24 * density
        val bottomReserve = 120 * density
        val cardHeight = 240 * density

        val y = CallerIdOverlayManager.resolveInitialOverlayY(
            screenHeightPx = screenHeight,
            statusBarHeightPx = statusBar,
            isKeyguardLocked = false,
            unlockedBannerClearancePx = bannerClearance,
            lockedMinTopGapPx = lockedMinGap,
            bottomSafeReservePx = bottomReserve,
            estimatedCardHeightPx = cardHeight,
        )

        assertTrue("Expected y ($y) >= statusBar + 132dp (${statusBar + bannerClearance})", y >= statusBar + bannerClearance)
        assertTrue("Expected y ($y) >= 21% height (${(screenHeight * 0.21f).toInt()})", y >= (screenHeight * 0.21f).toInt())
        assertTrue("Expected card bottom (${y + cardHeight}) <= safe limit (${screenHeight - bottomReserve})", y + cardHeight <= screenHeight - bottomReserve)
    }

    @Test
    fun resolveInitialOverlayY_unlockedCompactPhone_clearsBannerAndProportionalHeight() {
        val screenHeight = 1280
        val density = 2
        val statusBar = 28 * density
        val bannerClearance = 132 * density
        val lockedMinGap = 24 * density
        val bottomReserve = 120 * density
        val cardHeight = 240 * density

        val y = CallerIdOverlayManager.resolveInitialOverlayY(
            screenHeightPx = screenHeight,
            statusBarHeightPx = statusBar,
            isKeyguardLocked = false,
            unlockedBannerClearancePx = bannerClearance,
            lockedMinTopGapPx = lockedMinGap,
            bottomSafeReservePx = bottomReserve,
            estimatedCardHeightPx = cardHeight,
        )

        assertTrue("Expected y ($y) >= statusBar + 132dp (${statusBar + bannerClearance})", y >= statusBar + bannerClearance)
        assertTrue("Expected y ($y) >= 21% height (${(screenHeight * 0.21f).toInt()})", y >= (screenHeight * 0.21f).toInt())
        assertTrue("Expected card bottom (${y + cardHeight}) <= safe limit (${screenHeight - bottomReserve})", y + cardHeight <= screenHeight - bottomReserve)
    }

    @Test
    fun resolveInitialOverlayY_lockedScreen_placesInMiddleBandWithoutBottomCollision() {
        val screenHeight = 2400
        val density = 3
        val statusBar = 28 * density
        val bannerClearance = 132 * density
        val lockedMinGap = 24 * density
        val bottomReserve = 120 * density
        val cardHeight = 240 * density

        val y = CallerIdOverlayManager.resolveInitialOverlayY(
            screenHeightPx = screenHeight,
            statusBarHeightPx = statusBar,
            isKeyguardLocked = true,
            unlockedBannerClearancePx = bannerClearance,
            lockedMinTopGapPx = lockedMinGap,
            bottomSafeReservePx = bottomReserve,
            estimatedCardHeightPx = cardHeight,
        )

        val expectedMiddleY = (screenHeight * 0.36f).toInt()
        assertEquals(expectedMiddleY, y)
        assertTrue("Expected card bottom (${y + cardHeight}) <= safe limit (${screenHeight - bottomReserve})", y + cardHeight <= screenHeight - bottomReserve)

        // Compact locked screen clamps safely above bottom call buttons
        val compactHeight = 960
        val compactDensity = 2
        val compactStatusBar = 28 * compactDensity
        val compactBottomReserve = 120 * compactDensity
        val compactCardHeight = 240 * compactDensity
        val compactY = CallerIdOverlayManager.resolveInitialOverlayY(
            screenHeightPx = compactHeight,
            statusBarHeightPx = compactStatusBar,
            isKeyguardLocked = true,
            unlockedBannerClearancePx = 132 * compactDensity,
            lockedMinTopGapPx = 24 * compactDensity,
            bottomSafeReservePx = compactBottomReserve,
            estimatedCardHeightPx = compactCardHeight,
        )
        val compactMaxSafeY = (compactHeight - compactCardHeight - compactBottomReserve).coerceAtLeast(compactStatusBar)
        assertTrue("Expected compact locked y ($compactY) <= maxSafeY ($compactMaxSafeY)", compactY <= compactMaxSafeY)
    }

    @Test
    fun buildOverlayView_blacklistLoggedIn_centeredStackWithPhoneAtTopAndNoCloseX() {
        val content = CallerIdDisplayFormatter.format(
            match = CallerIdMatch.Blacklist(
                canonicalNumber = "+84912345678",
                displayNumber = "0912345678",
                categoryName = "Giả danh công an",
                severityLabel = "Nguy cơ cao",
                warningCount = 12L,
            ),
            canBlock = true,
        )
        val blockClicks = AtomicInteger(0)
        val dismissClicks = AtomicInteger(0)

        val root = CallerIdOverlayManager.buildOverlayView(
            context = context,
            content = content,
            windowManager = windowManager,
            params = WindowManager.LayoutParams(),
            onBlockClick = { blockClicks.incrementAndGet() },
            onDismissClick = { dismissClicks.incrementAndGet() },
        )

        val textViews = collectTextViews(root)
        assertNull("Close '✕' button must not exist", textViews.firstOrNull { it.text?.toString() == "✕" })

        val phoneIndex = textViews.indexOfFirst { it.text?.toString() == content.formattedNumber }
        val titleIndex = textViews.indexOfFirst { it.text?.toString() == content.primaryTitle }
        val subtitleIndex = textViews.indexOfFirst { it.text?.toString() == content.subtitleLine }

        assertTrue("Phone number TextView should exist", phoneIndex >= 0)
        assertTrue("Primary title TextView should exist", titleIndex >= 0)
        assertTrue("Subtitle TextView should exist", subtitleIndex >= 0)
        assertTrue("Phone number ($phoneIndex) must appear before primaryTitle ($titleIndex)", phoneIndex < titleIndex)

        val phoneView = textViews[phoneIndex]
        val titleView = textViews[titleIndex]
        val subtitleView = textViews[subtitleIndex]

        assertTrue(
            "Phone number textSize (${phoneView.textSize}) must be strictly larger than primaryTitle (${titleView.textSize})",
            phoneView.textSize > titleView.textSize,
        )

        assertEquals(Gravity.CENTER_HORIZONTAL, phoneView.gravity and Gravity.HORIZONTAL_GRAVITY_MASK)
        assertEquals(Gravity.CENTER_HORIZONTAL, titleView.gravity and Gravity.HORIZONTAL_GRAVITY_MASK)
        assertEquals(Gravity.CENTER_HORIZONTAL, subtitleView.gravity and Gravity.HORIZONTAL_GRAVITY_MASK)

        val blockButton = textViews.firstOrNull { it.text?.toString() == "Chặn số này" }
        val dismissButton = textViews.firstOrNull { it.text?.toString() == "Đóng" }
        assertNotNull("Expected 'Chặn số này' button", blockButton)
        assertNotNull("Expected 'Đóng' button", dismissButton)

        blockButton!!.performClick()
        dismissButton!!.performClick()
        assertEquals(1, blockClicks.get())
        assertEquals(1, dismissClicks.get())
    }

    @Test
    fun buildOverlayView_whitelist_omitsCloseXAndBlockButtonAndInvokesDismiss() {
        val content = CallerIdDisplayFormatter.format(
            match = CallerIdMatch.Whitelist(
                canonicalNumber = "+842838234567",
                displayNumber = "02838234567",
                organizationName = "Ngân hàng TMCP Ngoại thương Việt Nam",
                brandName = "Vietcombank",
            ),
            canBlock = true,
        )
        val blockClicks = AtomicInteger(0)
        val dismissClicks = AtomicInteger(0)

        val root = CallerIdOverlayManager.buildOverlayView(
            context = context,
            content = content,
            windowManager = windowManager,
            params = WindowManager.LayoutParams(),
            onBlockClick = { blockClicks.incrementAndGet() },
            onDismissClick = { dismissClicks.incrementAndGet() },
        )

        val textViews = collectTextViews(root)
        assertNull("Close '✕' button must not exist", textViews.firstOrNull { it.text?.toString() == "✕" })
        assertNull("'Chặn số này' button must not exist on whitelist", textViews.firstOrNull { it.text?.toString() == "Chặn số này" })

        val dismissButton = textViews.firstOrNull { it.text?.toString() == "Đóng" }
        assertNotNull("Expected 'Đóng' button", dismissButton)
        dismissButton!!.performClick()
        assertEquals(0, blockClicks.get())
        assertEquals(1, dismissClicks.get())
    }

    @Test
    fun startEntranceAnimations_blacklist_initializesPreEntranceIncludesInfinitePulseAndShakeAndCancelsCleanly() {
        CallerIdOverlayManager.animatorsEnabledProvider = { true }
        val parts = buildParts(blacklistContent())

        val animators = CallerIdOverlayManager.startEntranceAnimations(
            context = context,
            parts = parts,
            isBlacklist = true,
        )

        assertEquals(0f, parts.cardView.alpha, 0.001f)
        assertTrue("Expected negative translationY, got ${parts.cardView.translationY}", parts.cardView.translationY < 0f)
        assertTrue("Expected scaleX < 1f, got ${parts.cardView.scaleX}", parts.cardView.scaleX < 1f)
        assertTrue("Expected scaleY < 1f, got ${parts.cardView.scaleY}", parts.cardView.scaleY < 1f)

        val leafAnimators = flattenAnimators(animators)
        val hasInfinitePulse = leafAnimators.any { animator ->
            animator is ObjectAnimator &&
                animator.target === parts.pulseRingView &&
                isInfiniteRepeat(animator)
        }
        val hasShieldShake = leafAnimators.any { animator ->
            animator is ObjectAnimator &&
                animator.target === parts.iconBadge &&
                animator.propertyName == View.ROTATION.name
        }
        assertTrue("Expected infinite pulse animator on pulseRingView", hasInfinitePulse)
        assertTrue("Expected shield shake rotation animator on iconBadge", hasShieldShake)

        animators.forEach { it.cancel() }
        assertTrue(
            "Expected all animators stopped after cancel",
            animators.none { it.isRunning || it.isStarted },
        )
    }

    @Test
    fun startEntranceAnimations_whitelist_initializesPreEntranceAndHasOnlyFiniteAnimators() {
        CallerIdOverlayManager.animatorsEnabledProvider = { true }
        val parts = buildParts(whitelistContent())

        val animators = CallerIdOverlayManager.startEntranceAnimations(
            context = context,
            parts = parts,
            isBlacklist = false,
        )

        assertEquals(0f, parts.cardView.alpha, 0.001f)
        assertTrue("Expected negative translationY, got ${parts.cardView.translationY}", parts.cardView.translationY < 0f)
        assertTrue("Expected scaleX < 1f, got ${parts.cardView.scaleX}", parts.cardView.scaleX < 1f)
        assertTrue("Expected scaleY < 1f, got ${parts.cardView.scaleY}", parts.cardView.scaleY < 1f)
        assertTrue("Expected non-empty whitelist animators", animators.isNotEmpty())

        val leafAnimators = flattenAnimators(animators)
        val hasInfinite = leafAnimators.any { animator ->
            animator is ValueAnimator && isInfiniteRepeat(animator)
        }
        assertFalse("Whitelist entrance must not contain infinite looping animators", hasInfinite)

        animators.forEach { it.cancel() }
        assertTrue(
            "Expected all whitelist animators stopped after cancel",
            animators.none { it.isRunning || it.isStarted },
        )
    }

    @Test
    fun startEntranceAnimations_reduceMotion_returnsEmptyAndLeavesCardImmediatelyVisible() {
        CallerIdOverlayManager.animatorsEnabledProvider = { false }
        val parts = buildParts(blacklistContent())

        val animators = CallerIdOverlayManager.startEntranceAnimations(
            context = context,
            parts = parts,
            isBlacklist = true,
        )

        assertTrue("Expected no animators when reduce motion is enabled", animators.isEmpty())
        assertEquals(1f, parts.cardView.alpha, 0.001f)
        assertEquals(0f, parts.cardView.translationY, 0.001f)
        assertEquals(1f, parts.cardView.scaleX, 0.001f)
        assertEquals(1f, parts.cardView.scaleY, 0.001f)
    }

    @Test
    fun startExitAnimation_animated_invokesOnFinishedExactlyOnceOnEndAndOnCancel() {
        CallerIdOverlayManager.animatorsEnabledProvider = { true }
        val partsForEnd = buildParts(blacklistContent())
        val endCount = AtomicInteger(0)

        val endAnimator = CallerIdOverlayManager.startExitAnimation(
            context = context,
            parts = partsForEnd,
            animated = true,
            onFinished = { endCount.incrementAndGet() },
        )
        assertNotNull("Expected exit animator when animated=true", endAnimator)
        endAnimator!!.end()
        assertEquals(1, endCount.get())

        val partsForCancel = buildParts(whitelistContent())
        val cancelCount = AtomicInteger(0)
        val cancelAnimator = CallerIdOverlayManager.startExitAnimation(
            context = context,
            parts = partsForCancel,
            animated = true,
            onFinished = { cancelCount.incrementAndGet() },
        )
        assertNotNull("Expected exit animator when animated=true", cancelAnimator)
        cancelAnimator!!.cancel()
        assertEquals(1, cancelCount.get())
    }

    @Test
    fun startExitAnimation_reduceMotion_invokesOnFinishedImmediatelyWithoutAnimator() {
        CallerIdOverlayManager.animatorsEnabledProvider = { false }
        val parts = buildParts(blacklistContent())
        val finishCount = AtomicInteger(0)

        val animator = CallerIdOverlayManager.startExitAnimation(
            context = context,
            parts = parts,
            animated = false,
            onFinished = { finishCount.incrementAndGet() },
        )

        assertNull("Expected null animator when animated=false", animator)
        assertEquals(1, finishCount.get())
    }

    private fun blacklistContent(): CallerIdDisplayContent {
        return CallerIdDisplayFormatter.format(
            match = CallerIdMatch.Blacklist(
                canonicalNumber = "+84912345678",
                displayNumber = "0912345678",
                categoryName = "Giả danh công an",
                severityLabel = "Nguy cơ cao",
                warningCount = 12L,
            ),
            canBlock = true,
        )
    }

    private fun whitelistContent(): CallerIdDisplayContent {
        return CallerIdDisplayFormatter.format(
            match = CallerIdMatch.Whitelist(
                canonicalNumber = "+842838234567",
                displayNumber = "02838234567",
                organizationName = "Ngân hàng TMCP Ngoại thương Việt Nam",
                brandName = "Vietcombank",
            ),
            canBlock = true,
        )
    }

    private fun buildParts(content: CallerIdDisplayContent): CallerIdOverlayManager.OverlayViewParts {
        return CallerIdOverlayManager.buildOverlayParts(
            context = context,
            content = content,
            windowManager = windowManager,
            params = WindowManager.LayoutParams(),
            onBlockClick = {},
            onDismissClick = {},
        )
    }

    private fun isInfiniteRepeat(animator: ValueAnimator): Boolean {
        return animator.repeatCount == ValueAnimator.INFINITE ||
            Shadows.shadowOf(animator).actualRepeatCount == ValueAnimator.INFINITE
    }

    private fun flattenAnimators(animators: List<Animator>): List<Animator> {
        val result = mutableListOf<Animator>()
        fun collect(animator: Animator) {
            if (animator is AnimatorSet) {
                animator.childAnimations.forEach { collect(it) }
            } else {
                result.add(animator)
            }
        }
        animators.forEach { collect(it) }
        return result
    }

    private fun collectTextViews(root: View): List<TextView> {
        val result = mutableListOf<TextView>()
        fun traverse(view: View) {
            if (view is TextView) {
                result.add(view)
            }
            if (view is ViewGroup) {
                for (index in 0 until view.childCount) {
                    traverse(view.getChildAt(index))
                }
            }
        }
        traverse(root)
        return result
    }
}
