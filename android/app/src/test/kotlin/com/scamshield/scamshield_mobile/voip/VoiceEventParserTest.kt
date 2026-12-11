package com.scamshield.scamshield_mobile.voip

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class VoiceEventParserTest {
    @Test
    fun parsesScamRiskEventWithEvidence() {
        val raw = """
            {
              "type": "verdict",
              "call_id": "call-001",
              "verdict": "SCAM_RISK",
              "scam_prob": 0.91,
              "reason": "Phat hien kich ban gia danh cong an",
              "evidence": ["công an", "chuyển tiền xác minh"],
              "tier1_latency_ms": 38.5,
              "server_ts_ms": 1796748000000
            }
        """.trimIndent()
        val event = VoiceEventParser.parse(raw)
        assertTrue(event != null)
        assertEquals("SCAM_RISK", event!!.verdict)
        assertTrue(event.isScamRisk())
        assertEquals(listOf("công an", "chuyển tiền xác minh"), event.evidence)
        assertEquals(38.5, event.tier1LatencyMs, 0.01)
    }

    @Test
    fun parsesLowRiskEventWithoutTriggeringScam() {
        val raw = """{"type":"verdict","call_id":"call-002","verdict":"LOW_RISK","scam_prob":0.12,"reason":"An toan","evidence":[]}"""
        val event = VoiceEventParser.parse(raw)
        assertTrue(event != null)
        assertFalse(event!!.isScamRisk())
    }

    @Test
    fun returnsNullOnMalformedOrEmptyPayload() {
        assertNull(VoiceEventParser.parse(""))
        assertNull(VoiceEventParser.parse("{not-json"))
        assertNull(VoiceEventParser.parse("""{"verdict":"SCAM_RISK"}"""))
    }
}
