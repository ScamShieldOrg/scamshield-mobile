package com.scamshield.scamshield_mobile.callerid

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class CallerIdDisplayFormatterTest {
    @Test
    fun formatsBlacklistWithCategoryAndReportCountForLoggedInUser() {
        val match = CallerIdMatch.Blacklist(
            canonicalNumber = "0901234567",
            displayNumber = "+84901234567",
            categoryName = "Giả mạo công an",
            severityLabel = "Cao",
            warningCount = 14L,
            description = "Yêu cầu chuyển tiền xác minh",
        )

        val content = CallerIdDisplayFormatter.format(match, canBlock = true)

        assertTrue(content.isBlacklist)
        assertEquals("Nhận diện bởi ScamShield", content.brandBadge)
        assertEquals("Số điện thoại có nguy cơ lừa đảo", content.statusHeadline)
        assertEquals("Số điện thoại có nguy cơ lừa đảo", content.primaryTitle)
        assertEquals("Giả mạo công an · 14 báo cáo", content.subtitleLine)
        assertEquals("0901 234 567", content.formattedNumber)
        assertEquals("Số điện thoại có nguy cơ lừa đảo", content.notificationTitle)
        assertEquals(
            "0901 234 567 · Giả mạo công an · 14 báo cáo · Nhận diện bởi ScamShield",
            content.notificationBody,
        )
        assertTrue(content.showBlockAction)
        assertEquals(0xFFB91C1C.toInt(), content.accentColorArgb)
    }

    @Test
    fun formatsBlacklistFallbacksAndHidesBlockActionForGuest() {
        val noMetaMatch = CallerIdMatch.Blacklist(
            canonicalNumber = "0988777666",
            displayNumber = "0988777666",
            categoryName = "   ",
            warningCount = 0L,
        )

        val guestContent = CallerIdDisplayFormatter.format(noMetaMatch, canBlock = false)

        assertTrue(guestContent.isBlacklist)
        assertEquals("Cảnh báo từ danh sách đen ScamShield", guestContent.subtitleLine)
        assertEquals(
            "0988 777 666 · Cảnh báo từ danh sách đen ScamShield · Nhận diện bởi ScamShield",
            guestContent.notificationBody,
        )
        assertFalse(guestContent.showBlockAction)

        val countOnlyMatch = noMetaMatch.copy(warningCount = 3L)
        assertEquals("3 báo cáo", CallerIdDisplayFormatter.format(countOnlyMatch, canBlock = true).subtitleLine)

        val categoryOnlyMatch = noMetaMatch.copy(categoryName = "Lừa đảo đầu tư")
        assertEquals("Lừa đảo đầu tư", CallerIdDisplayFormatter.format(categoryOnlyMatch, canBlock = true).subtitleLine)
    }

    @Test
    fun formatsWhitelistWithNavyBlueAccentAndNeverShowsBlockAction() {
        val withDistinctBrand = CallerIdMatch.Whitelist(
            canonicalNumber = "1900545413",
            displayNumber = "1900545413",
            organizationName = "Ngân hàng TMCP Ngoại thương Việt Nam",
            brandName = "Vietcombank",
            verificationReason = "Xác minh hotline chính thức",
        )

        val content = CallerIdDisplayFormatter.format(withDistinctBrand, canBlock = true)

        assertFalse(content.isBlacklist)
        assertEquals("Nhận diện bởi ScamShield", content.brandBadge)
        assertEquals("Đã xác minh", content.statusHeadline)
        assertEquals("Ngân hàng TMCP Ngoại thương Việt Nam", content.primaryTitle)
        assertEquals("Đã xác minh · Vietcombank", content.subtitleLine)
        assertEquals("1900545413", content.formattedNumber)
        assertEquals("Đã xác minh: Ngân hàng TMCP Ngoại thương Việt Nam", content.notificationTitle)
        assertEquals(
            "1900545413 · Đã xác minh · Nhận diện bởi ScamShield",
            content.notificationBody,
        )
        assertFalse(content.showBlockAction)
        assertEquals(0xFF1E3A8A.toInt(), content.accentColorArgb)
        assertNotEquals(0xFF047857.toInt(), content.accentColorArgb)
    }

    @Test
    fun formatsWhitelistFallbacksWhenBrandMatchesOrgOrNamesAreBlank() {
        val sameBrand = CallerIdMatch.Whitelist(
            canonicalNumber = "02438243524",
            displayNumber = "02438243524",
            organizationName = "Vietcombank",
            brandName = "vietcombank",
        )
        val sameBrandContent = CallerIdDisplayFormatter.format(sameBrand, canBlock = false)
        assertEquals("Vietcombank", sameBrandContent.primaryTitle)
        assertEquals("Đã xác minh · Số điện thoại chính thức", sameBrandContent.subtitleLine)
        assertEquals("Đã xác minh: Vietcombank", sameBrandContent.notificationTitle)

        val brandOnly = CallerIdMatch.Whitelist(
            canonicalNumber = "18001090",
            displayNumber = "18001090",
            organizationName = "  ",
            brandName = "MobiFone",
        )
        val brandOnlyContent = CallerIdDisplayFormatter.format(brandOnly, canBlock = false)
        assertEquals("MobiFone", brandOnlyContent.primaryTitle)
        assertEquals("Đã xác minh · Số điện thoại chính thức", brandOnlyContent.subtitleLine)
        assertEquals("Đã xác minh: MobiFone", brandOnlyContent.notificationTitle)

        val blankBoth = CallerIdMatch.Whitelist(
            canonicalNumber = "19001234",
            displayNumber = "19001234",
            organizationName = "",
            brandName = "",
        )
        val blankBothContent = CallerIdDisplayFormatter.format(blankBoth, canBlock = true)
        assertEquals("Đã xác minh", blankBothContent.primaryTitle)
        assertEquals("Cuộc gọi đã xác minh", blankBothContent.notificationTitle)
        assertEquals("Đã xác minh · Số điện thoại chính thức", blankBothContent.subtitleLine)
        assertFalse(blankBothContent.showBlockAction)
    }
}
