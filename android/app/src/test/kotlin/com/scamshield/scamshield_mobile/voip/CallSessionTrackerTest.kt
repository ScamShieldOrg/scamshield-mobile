package com.scamshield.scamshield_mobile.voip

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class CallSessionTrackerTest {
    @Test
    fun deduplicatesVivoAndroid13RepeatedPhoneStateBroadcastsAndMarksIncomingDirection() {
        val sm = CallSessionStateMachine()
        val t1 = sm.onStateChanged("RINGING", null, 1_000L)
        val t2 = sm.onStateChanged("RINGING", "0782513469", 1_155L)
        val t3 = sm.onStateChanged("OFFHOOK", "0782513469", 5_800L)
        val t4 = sm.onStateChanged("OFFHOOK", "0782513469", 5_926L)
        val t5 = sm.onStateChanged("IDLE", "0782513469", 30_400L)
        val t6 = sm.onStateChanged("IDLE", null, 30_500L)

        assertTrue(t1 is CallStateTransition.Append)
        assertEquals("RINGING", (t1 as CallStateTransition.Append).entry.state)

        assertTrue(t2 is CallStateTransition.UpdateLatestNumber)
        assertEquals("0782513469", (t2 as CallStateTransition.UpdateLatestNumber).number)

        assertTrue(t3 is CallStateTransition.Append)
        assertEquals("ANSWERED", (t3 as CallStateTransition.Append).entry.state)

        assertEquals(CallStateTransition.Ignore, t4)

        assertTrue(t5 is CallStateTransition.Append)
        val endAppend = t5 as CallStateTransition.Append
        assertEquals("ENDED", endAppend.entry.state)
        assertEquals(24L, endAppend.entry.durationSec)
        assertEquals("0782513469", endAppend.endedTrigger?.callNumber)
        assertEquals(AnalyzedCallRecord.DIRECTION_INCOMING, endAppend.endedTrigger?.direction)
        assertEquals(5_800L, endAppend.endedTrigger?.callStartMs)
        assertEquals(30_400L, endAppend.endedTrigger?.callEndMs)
        assertEquals(24L, endAppend.endedTrigger?.durationSec)

        assertEquals(CallStateTransition.Ignore, t6)
    }

    @Test
    fun outgoingCallWithoutRingingMarksOutgoingDirection() {
        val sm = CallSessionStateMachine()
        val t1 = sm.onStateChanged("OFFHOOK", "0965035221", 10_000L) as CallStateTransition.Append
        val t2 = sm.onStateChanged("IDLE", "0965035221", 28_000L) as CallStateTransition.Append
        assertEquals("OUTGOING", t1.entry.state)
        assertEquals(AnalyzedCallRecord.DIRECTION_OUTGOING, t2.endedTrigger?.direction)
        assertEquals(18L, t2.endedTrigger?.durationSec)
    }

    @Test
    fun missedCallProducesNoEndedRecordingTrigger() {
        val sm = CallSessionStateMachine()
        sm.onStateChanged("RINGING", "0999888777", 5_000L)
        val end = sm.onStateChanged("IDLE", null, 9_000L) as CallStateTransition.Append
        assertEquals("MISSED_OR_REJECTED", end.entry.state)
        assertEquals(0L, end.entry.durationSec)
        assertNull(end.endedTrigger)
    }

    @Test
    fun recordingScannerSelectsNewestUnprocessedAudioWithinCallWindow() {
        val oldFile = RecordingCandidate("content://doc/1", "old.m4a", 50_000L, 1_000L)
        val alreadyDone = RecordingCandidate("content://doc/2", "done.m4a", 60_000L, 29_000L)
        val targetFile = RecordingCandidate("content://doc/3", "0782513469_call.amr", 45_000L, 31_000L)
        val nonAudio = RecordingCandidate("content://doc/4", "notes.txt", 1_000L, 32_000L)

        val picked = RecordingFolderScanner.selectMatchingRecording(
            candidates = listOf(oldFile, alreadyDone, targetFile, nonAudio),
            processedKeys = setOf(alreadyDone.dedupKey()),
            callStartMs = 5_800L,
            callEndMs = 30_400L,
        )
        assertEquals(targetFile, picked)
    }

    @Test
    fun mediaStoreModeAutoDetectsOemCallPathsAndIgnoresMusicOrRingtones() {
        val music = RecordingCandidate("content://media/1", "song.mp3", 3_000_000L, 50_000L, "Music/Pop/")
        val ringtone = RecordingCandidate("content://media/2", "ring.ogg", 90_000L, 55_000L, "Ringtones/")
        val vivoCall = RecordingCandidate(
            "content://media/3",
            "0947979716 2026-12-11 13-06-36.m4a",
            72_096L,
            45_000L,
            "Recordings/Record/Call/",
        )
        val picked = RecordingFolderScanner.selectMatchingRecording(
            candidates = listOf(music, ringtone, vivoCall),
            processedKeys = emptySet(),
            requireCallPath = true,
        )
        assertEquals(vivoCall, picked)
        assertEquals("0947979716", RecordingFolderScanner.extractPhoneFromFilename(vivoCall.displayName))
        assertTrue(RecordingFolderScanner.isLikelyCallRecordingPath("Recordings/Call/", "call.m4a"))
        assertTrue(RecordingFolderScanner.isLikelyCallRecordingPath("MIUI/sound_recorder/call_rec/", "rec.mp3"))
    }

    @Test
    fun analyzedCallStoreUpsertsInPlaceTransitionsAndDeletesCleanly() {
        val initial = AnalyzedCallRecord(
            id = "rec-1",
            callNumber = "0947979716",
            direction = AnalyzedCallRecord.DIRECTION_INCOMING,
            answeredAtMs = 100_000L,
            endedAtMs = 118_000L,
            durationSec = 18L,
            filename = "call1.m4a",
            audioUri = "content://media/1",
            status = AnalyzedCallRecord.STATUS_ANALYZING,
        )
        val list1 = AnalyzedCallStore.upsertRecordList(emptyList(), initial)
        assertEquals(1, list1.size)
        assertEquals(AnalyzedCallRecord.STATUS_ANALYZING, list1.first().status)

        val failed = initial.copy(status = AnalyzedCallRecord.STATUS_FAILED, errorMessage = "timeout")
        val list2 = AnalyzedCallStore.upsertRecordList(list1, failed)
        assertEquals(1, list2.size)
        assertEquals(AnalyzedCallRecord.STATUS_FAILED, list2.first().status)

        val completed = failed.copy(
            status = AnalyzedCallRecord.STATUS_COMPLETED,
            verdict = "SCAM_RISK",
            transcript = "A: Alo công an đây.\nB: Dạ vâng.",
            errorMessage = "",
        )
        val list3 = AnalyzedCallStore.upsertRecordList(list2, completed)
        assertEquals(1, list3.size)
        assertEquals(AnalyzedCallRecord.STATUS_COMPLETED, list3.first().status)
        assertEquals("SCAM_RISK", list3.first().verdict)

        val list4 = AnalyzedCallStore.deleteRecordFromList(list3, "rec-1")
        assertTrue(list4.isEmpty())
    }

    @Test
    fun resolvesCoreAudioEndpointsWithoutDoublingApiPrefix() {
        assertEquals(
            "http://10.0.2.2:8080/api/audio/recordings/analyze",
            PostCallConfigStore.resolveAudioEndpoint("http://10.0.2.2:8080/api", "/api/audio/recordings/analyze"),
        )
        assertEquals(
            "https://demo.ngrok-free.dev/api/audio/recordings",
            PostCallConfigStore.resolveAudioEndpoint("demo.ngrok-free.dev/", "/api/audio/recordings"),
        )
        assertEquals(
            "http://127.0.0.1:8080/api/audio/recordings/analyze",
            PostCallConfigStore.resolveAudioEndpoint("127.0.0.1:8080", "/api/audio/recordings/analyze"),
        )
        assertEquals(
            "https://example.ngrok-free.dev",
            PostCallConfigStore.resolveEffectiveBaseUrl(
                overrideUrl = null,
                syncedDefaultUrl = "https://example.ngrok-free.dev/api",
                fallbackUrl = "http://127.0.0.1:8080",
            ),
        )
        assertEquals(
            "http://172.16.1.50:8080",
            PostCallConfigStore.resolveEffectiveBaseUrl(
                overrideUrl = "http://172.16.1.50:8080/api",
                syncedDefaultUrl = "https://example.ngrok-free.dev/api",
                fallbackUrl = "http://127.0.0.1:8080",
            ),
        )
    }

    @Test
    fun retryPreservesClientRecordingIdAndParsesNullableCoreResponseFieldsSafely() {
        val base = AnalyzedCallRecord(
            id = "rec-2",
            clientRecordingId = "client-uuid-stable-1",
            callNumber = "Unknown",
            direction = AnalyzedCallRecord.DIRECTION_INCOMING,
            answeredAtMs = 100_000L,
            endedAtMs = 112_000L,
            durationSec = 12L,
            filename = "hidden.m4a",
            audioUri = "content://media/2",
            status = AnalyzedCallRecord.STATUS_ANALYZING,
        )
        val retried = base.copy(status = AnalyzedCallRecord.STATUS_ANALYZING, errorMessage = "")
        assertEquals("client-uuid-stable-1", retried.clientRecordingId)

        // Storage-only response (POST /api/audio/recordings) has null AI fields and null callerNumber
        val storageData = org.json.JSONObject()
            .put("recordingId", "srv-uuid-99")
            .put("callerNumber", org.json.JSONObject.NULL)
            .put("originalFilename", "hidden.m4a")
            .put("durationSeconds", 12)
            .put("transcript", "A: Xin chào\nB: Chào bạn")
            .put("verdict", org.json.JSONObject.NULL)
            .put("scamType", org.json.JSONObject.NULL)
            .put("summary", org.json.JSONObject.NULL)
            .put("riskScore", org.json.JSONObject.NULL)
            .put("tierExecuted", org.json.JSONObject.NULL)
            .put("evidence", org.json.JSONObject.NULL)

        val applied = PostCallAnalysisClient.applyCoreResponse(
            record = retried,
            data = storageData,
            resolvedUri = "content://media/2",
            existingTranscript = "A: Xin chào\nB: Chào bạn",
            nowMs = 120_000L,
        )
        assertEquals("srv-uuid-99", applied.serverRecordingId)
        assertEquals("Unknown", applied.callNumber)
        assertEquals("UNKNOWN", applied.verdict)
        assertEquals("", applied.scamType)
        assertEquals("", applied.summary)
        assertEquals(0.0, applied.riskScore, 0.001)
        assertEquals("A: Xin chào\nB: Chào bạn", applied.transcript)
        assertTrue(applied.evidence.isEmpty())
    }
}
