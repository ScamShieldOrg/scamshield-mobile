package com.scamshield.scamshield_mobile.call

import org.junit.Assert.assertEquals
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
    fun blocksBlacklistedNumbersAcrossFormats() {
        val decision1 = CallNumberMatcher.evaluate("+84999888777", config)
        val decision2 = CallNumberMatcher.evaluate("0999111222", config)
        assertTrue(decision1 is CallScreenDecision.Block)
        assertTrue(decision2 is CallScreenDecision.Block)
    }

    @Test
    fun allowsCleanNumberOrWhenDisabled() {
        val clean = CallNumberMatcher.evaluate("0912345678", config)
        val disabled = CallNumberMatcher.evaluate("0999888777", config.copy(enabled = false))
        assertEquals(CallScreenDecision.Allow("0912345678", "clean_number"), clean)
        assertEquals(CallScreenDecision.Allow("0999888777", "screening_disabled"), disabled)
    }
}
