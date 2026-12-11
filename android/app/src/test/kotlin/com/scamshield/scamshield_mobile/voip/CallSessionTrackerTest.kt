package com.scamshield.scamshield_mobile.voip

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class CallSessionTrackerTest {
    @Test
    fun tracksIncomingAnsweredAndEndedCallDuration() {
        val sm = CallSessionStateMachine()
        val ring = sm.onStateChanged("RINGING", "0912345678", 1_000L)
        val answer = sm.onStateChanged("OFFHOOK", null, 3_000L)
        val end = sm.onStateChanged("IDLE", null, 15_000L)

        assertEquals("RINGING", ring?.state)
        assertEquals("0912345678", ring?.number)
        assertEquals("ANSWERED", answer?.state)
        assertEquals("ENDED", end?.state)
        assertEquals(12L, end?.durationSec)
        assertEquals("0912345678", end?.number)
    }

    @Test
    fun tracksMissedOrRejectedCallWithZeroDuration() {
        val sm = CallSessionStateMachine()
        sm.onStateChanged("RINGING", "0999888777", 5_000L)
        val end = sm.onStateChanged("IDLE", null, 9_000L)
        assertEquals("MISSED_OR_REJECTED", end?.state)
        assertEquals(0L, end?.durationSec)
        assertNull(sm.onStateChanged("IDLE", null, 10_000L))
    }
}
