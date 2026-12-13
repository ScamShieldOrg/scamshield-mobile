package com.scamshield.scamshield_mobile.call

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class CallNumberMatcherTest {
    private val config = CallScreenConfig(
        enabled = true,
        blacklist = listOf("0999888777", "+84 999-111-222"),
    )

    @Test
    fun normalizesVietnamesePlus84AndFormatting() {
        assertEquals("0999888777", CallNumberMatcher.normalize("+84 999 888 777"))
        assertEquals("0999111222", CallNumberMatcher.normalize("84-999-111-222"))
        assertEquals("0912345678", CallNumberMatcher.normalize(" (0912) 345-678 "))
    }

    @Test
    fun normalizesVolteImsUrisInternationalPrefixesAndUnknown() {
        assertEquals(
            "0947979716",
            CallNumberMatcher.normalize("tel:+84947979716;phone-context=+84"),
        )
        assertEquals(
            "0947979716",
            CallNumberMatcher.normalize("SIP:+84947979716@ims.example.com;user=phone"),
        )
        assertEquals(
            "0947979716",
            CallNumberMatcher.normalize("tel:+84947979716?cpc=ordinary"),
        )
        assertEquals("0947979716", CallNumberMatcher.normalize("0084947979716"))
        assertEquals("0947979716", CallNumberMatcher.normalize("00840947979716"))
        assertEquals("0947979716", CallNumberMatcher.normalize("+840947979716"))
        assertEquals("", CallNumberMatcher.normalize("Unknown"))
        assertEquals("", CallNumberMatcher.normalize("   "))
    }

    @Test
    fun blocksBlacklistedNumbersAcrossFormats() {
        val decision1 = CallNumberMatcher.evaluate("+84999888777", config)
        val decision2 = CallNumberMatcher.evaluate("0999111222", config)
        val decision3 = CallNumberMatcher.evaluate("tel:+84999888777;phone-context=+84", config)
        assertTrue(decision1 is CallScreenDecision.Block)
        assertTrue(decision2 is CallScreenDecision.Block)
        assertTrue(decision3 is CallScreenDecision.Block)
    }

    @Test
    fun allowsCleanNumberOrWhenDisabled() {
        val clean = CallNumberMatcher.evaluate("0912345678", config)
        val disabled = CallNumberMatcher.evaluate("0999888777", config.copy(enabled = false))
        assertEquals(CallScreenDecision.Allow("0912345678", "clean_number"), clean)
        assertEquals(CallScreenDecision.Allow("0999888777", "screening_disabled"), disabled)
    }

    @Test
    fun setBlockedIsIdempotentAndDeduplicatesMixedFormats() {
        val (firstAdd, blocked1) = CallNumberMatcher.setBlocked(
            listOf("0999888777"),
            "+84 901-234-567",
            blocked = true,
        )
        assertTrue(blocked1)
        assertEquals(listOf("0999888777", "0901234567"), firstAdd)

        val (secondAdd, blocked2) = CallNumberMatcher.setBlocked(
            listOf("0999888777", "+84901234567", "0901234567"),
            "0901 234 567",
            blocked = true,
        )
        assertTrue(blocked2)
        assertEquals(listOf("0999888777", "0901234567"), secondAdd)

        val (afterUnblock, blocked3) = CallNumberMatcher.setBlocked(
            listOf("0901234567", "+84901234567", "0999888777"),
            "0084901234567",
            blocked = false,
        )
        assertFalse(blocked3)
        assertEquals(listOf("0999888777"), afterUnblock)

        val (afterInvalidAdd, invalidAddResult) = CallNumberMatcher.setBlocked(
            afterUnblock,
            "Unknown",
            blocked = true,
        )
        assertFalse(invalidAddResult)
        assertEquals(afterUnblock, afterInvalidAdd)
    }
}
