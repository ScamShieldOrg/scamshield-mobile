package com.scamshield.scamshield_mobile.voip

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class CallSessionTrackerTest {
    @Test
    fun deduplicatesVivoAndroid13RepeatedPhoneStateBroadcasts() {
        val sm = CallSessionStateMachine()
        // Exact sequence observed on Vivo V2110 (Android 13)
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
        assertEquals(24L, endAppend.endedTrigger?.durationSec)

        assertEquals(CallStateTransition.Ignore, t6)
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
}
