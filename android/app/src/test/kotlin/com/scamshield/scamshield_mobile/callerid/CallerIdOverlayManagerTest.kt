package com.scamshield.scamshield_mobile.callerid

import android.content.Context
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.TextView
import androidx.test.core.app.ApplicationProvider
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.util.concurrent.atomic.AtomicInteger

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33])
class CallerIdOverlayManagerTest {
    private lateinit var context: Context
    private lateinit var windowManager: WindowManager

    @Before
    fun setUp() {
        context = ApplicationProvider.getApplicationContext()
        windowManager = context.getSystemService(Context.WINDOW_SERVICE) as WindowManager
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
