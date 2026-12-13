package com.scamshield.scamshield_mobile.voip

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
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

    @Test
    fun postCallNotificationFormatterFormatsScamRiskAndNeverLeaksTranscriptOrSummary() {
        val scamRecord = AnalyzedCallRecord(
            id = "rec-scam-1",
            callNumber = "0947979716",
            direction = AnalyzedCallRecord.DIRECTION_INCOMING,
            answeredAtMs = 100_000L,
            endedAtMs = 120_000L,
            durationSec = 20L,
            filename = "scam.m4a",
            audioUri = "content://media/10",
            status = AnalyzedCallRecord.STATUS_COMPLETED,
            verdict = "SCAM_RISK",
            riskScore = 0.94,
            tierExecuted = 2,
            summary = "Giả danh công an yêu cầu chuyển khoản",
            transcript = "A: Chuyển tiền ngay vào tài khoản mật.",
            evidence = listOf("Đe dọa bắt giữ", "Yêu cầu mã OTP"),
        )

        val formatted = PostCallNotificationFormatter.format(scamRecord)
        assertEquals("Cảnh báo cuộc gọi lừa đảo: 0947 979 716", formatted.title)
        assertEquals(
            "Đã phân tích xong cuộc gọi. Phát hiện nguy cơ lừa đảo. Chạm để xem chi tiết.",
            formatted.body,
        )
        assertEquals(0xFFBA1A1A.toInt(), formatted.accentColorArgb)
        assertTrue(formatted.isAlert)

        val combined = "${formatted.title}\n${formatted.body}"
        assertFalse(combined.contains("Chuyển tiền"))
        assertFalse(combined.contains("Giả danh công an"))
        assertFalse(combined.contains("Đe dọa bắt giữ"))
        assertFalse(combined.contains("OTP"))
        assertFalse(combined.contains("0.94"))

        val plus84Formatted = PostCallNotificationFormatter.format(
            scamRecord.copy(callNumber = "+84947979716", verdict = "high"),
        )
        assertEquals("Cảnh báo cuộc gọi lừa đảo: +84 947 979 716", plus84Formatted.title)
        assertTrue(plus84Formatted.isAlert)
    }

    @Test
    fun postCallNotificationFormatterFormatsLowRiskAndUnknownVerdicts() {
        val base = AnalyzedCallRecord(
            id = "rec-safe-1",
            callNumber = "02812345678",
            direction = AnalyzedCallRecord.DIRECTION_OUTGOING,
            answeredAtMs = 100_000L,
            endedAtMs = 130_000L,
            durationSec = 30L,
            filename = "safe.m4a",
            audioUri = "content://media/11",
            status = AnalyzedCallRecord.STATUS_COMPLETED,
            verdict = "LOW_RISK",
            summary = "Cuộc gọi giao hàng bình thường",
            transcript = "A: Anh ra nhận hàng nhé.",
        )

        val lowRisk = PostCallNotificationFormatter.format(base)
        assertEquals("Cuộc gọi an toàn: 0281 234 5678", lowRisk.title)
        assertEquals(
            "Đã phân tích xong cuộc gọi. Không phát hiện dấu hiệu lừa đảo. Chạm để xem chi tiết.",
            lowRisk.body,
        )
        assertEquals(0xFF047857.toInt(), lowRisk.accentColorArgb)
        assertFalse(lowRisk.isAlert)
        assertFalse(lowRisk.body.contains("giao hàng"))
        assertFalse(lowRisk.body.contains("nhận hàng"))

        val hamFormatted = PostCallNotificationFormatter.format(base.copy(verdict = "ham"))
        assertEquals(lowRisk, hamFormatted)

        val unknown = PostCallNotificationFormatter.format(
            base.copy(callNumber = "0782513469", verdict = "UNKNOWN"),
        )
        assertEquals("Đã phân tích cuộc gọi: 0782 513 469", unknown.title)
        assertEquals(
            "Đã phân tích xong cuộc gọi. Chạm để xem chi tiết kết quả.",
            unknown.body,
        )
        assertEquals(0xFF008CC7.toInt(), unknown.accentColorArgb)
        assertFalse(unknown.isAlert)
    }

    @Test
    fun postCallNotificationFormatterOmitsUnknownOrBlankPhoneFromTitle() {
        val base = AnalyzedCallRecord(
            id = "rec-anon-1",
            callNumber = "Unknown",
            direction = AnalyzedCallRecord.DIRECTION_INCOMING,
            answeredAtMs = 100_000L,
            endedAtMs = 110_000L,
            durationSec = 10L,
            filename = "anon.m4a",
            audioUri = "content://media/12",
            status = AnalyzedCallRecord.STATUS_COMPLETED,
            verdict = "SCAM_RISK",
        )

        assertEquals("Cảnh báo cuộc gọi lừa đảo", PostCallNotificationFormatter.format(base).title)
        assertEquals(
            "Cuộc gọi an toàn",
            PostCallNotificationFormatter.format(base.copy(callNumber = "  ", verdict = "SAFE")).title,
        )
        assertEquals(
            "Đã phân tích cuộc gọi",
            PostCallNotificationFormatter.format(base.copy(callNumber = "", verdict = "UNKNOWN")).title,
        )
    }

    @Test
    fun analyzedCallStoreNotifiesMultipleListenersAndIsolatesRemoval() {
        var firstCalls = 0
        var secondCalls = 0
        val firstListener: () -> Unit = { firstCalls += 1 }
        val secondListener: () -> Unit = { secondCalls += 1 }

        try {
            AnalyzedCallStore.addListener(firstListener)
            AnalyzedCallStore.addListener(firstListener)
            AnalyzedCallStore.addListener(secondListener)

            AnalyzedCallStore.notifyListeners()
            assertEquals(1, firstCalls)
            assertEquals(1, secondCalls)

            AnalyzedCallStore.removeListener(firstListener)
            AnalyzedCallStore.notifyListeners()
            assertEquals(1, firstCalls)
            assertEquals(2, secondCalls)

            AnalyzedCallStore.removeListener(secondListener)
            AnalyzedCallStore.notifyListeners()
            assertEquals(1, firstCalls)
            assertEquals(2, secondCalls)
        } finally {
            AnalyzedCallStore.removeListener(firstListener)
            AnalyzedCallStore.removeListener(secondListener)
        }
    }

    @Test
    fun stagedAnalysisProgressStepsThrough23_52_87_100BySecond() {
        assertEquals(23, StagedAnalysisProgress.percentForElapsedMs(0L, completed = false))
        assertEquals(23, StagedAnalysisProgress.percentForElapsedMs(999L, completed = false))
        assertEquals(52, StagedAnalysisProgress.percentForElapsedMs(1_000L, completed = false))
        assertEquals(87, StagedAnalysisProgress.percentForElapsedMs(2_000L, completed = false))
        assertEquals(87, StagedAnalysisProgress.percentForElapsedMs(12_000L, completed = false))
        assertEquals(100, StagedAnalysisProgress.percentForElapsedMs(500L, completed = true))
        assertEquals(100, StagedAnalysisProgress.percentForElapsedMs(3_000L, completed = true))
    }

    @Test
    fun duplicateIdleWithLateNumberDoesNotLeakIntoNextOutgoingCall() {
        val sm = CallSessionStateMachine()
        sm.onStateChanged("RINGING", "0911111111", 1_000L)
        sm.onStateChanged("OFFHOOK", "0911111111", 2_000L)
        // First IDLE closes the incoming call and resets activeNumber
        val end1 = sm.onStateChanged("IDLE", null, 12_000L) as CallStateTransition.Append
        assertEquals("0911111111", end1.endedTrigger?.callNumber)

        // Duplicate IDLE carries the old caller's number and must be ignored before mutating activeNumber
        val dupIdle = sm.onStateChanged("IDLE", "0911111111", 12_200L)
        assertEquals(CallStateTransition.Ignore, dupIdle)

        // Next outgoing call without number extra must NOT inherit 0911111111
        val outStart = sm.onStateChanged("OFFHOOK", null, 20_000L) as CallStateTransition.Append
        assertEquals("OUTGOING", outStart.entry.state)
        assertEquals("Unknown", outStart.entry.number)
        val outEnd = sm.onStateChanged("IDLE", null, 35_000L) as CallStateTransition.Append
        assertEquals("Unknown", outEnd.endedTrigger?.callNumber)
    }

    @Test
    fun recoverInterruptedRecordsMarksOrphanedAnalyzingRowsFailedAndPreservesClientRecordingId() {
        val orphan = AnalyzedCallRecord(
            id = "rec-orphan",
            clientRecordingId = "stable-client-id-1",
            callNumber = "0947979716",
            direction = AnalyzedCallRecord.DIRECTION_INCOMING,
            answeredAtMs = 100_000L,
            endedAtMs = 120_000L,
            durationSec = 20L,
            filename = "orphan.m4a",
            audioUri = "content://media/1",
            status = AnalyzedCallRecord.STATUS_ANALYZING,
            uploadProgress = 0.52,
        )
        val active = orphan.copy(id = "rec-active", clientRecordingId = "stable-client-id-2")
        val done = orphan.copy(
            id = "rec-done",
            clientRecordingId = "stable-client-id-3",
            status = AnalyzedCallRecord.STATUS_COMPLETED,
            uploadProgress = 1.0,
        )

        val (recovered, changed) = AnalyzedCallStore.recoverInterruptedRecords(
            existing = listOf(orphan, active, done),
            activeRecordIds = setOf("rec-active"),
            nowMs = 200_000L,
        )
        assertTrue(changed)
        val recoveredOrphan = recovered.first { it.id == "rec-orphan" }
        assertEquals(AnalyzedCallRecord.STATUS_FAILED, recoveredOrphan.status)
        assertEquals("stable-client-id-1", recoveredOrphan.clientRecordingId)
        assertEquals(0.0, recoveredOrphan.uploadProgress, 0.001)
        assertTrue(recoveredOrphan.errorMessage.isNotBlank())

        assertEquals(AnalyzedCallRecord.STATUS_ANALYZING, recovered.first { it.id == "rec-active" }.status)
        assertEquals(AnalyzedCallRecord.STATUS_COMPLETED, recovered.first { it.id == "rec-done" }.status)
    }

    @Test
    fun admitRecordToListRejectsEvictedOldRecordAndUpdateNeverRecreatesDeletedRow() {
        val newerRecords = (1..3).map { idx ->
            AnalyzedCallRecord(
                id = "new-$idx",
                callNumber = "090000000$idx",
                direction = AnalyzedCallRecord.DIRECTION_INCOMING,
                answeredAtMs = 1_000_000L + idx * 10_000L,
                endedAtMs = 1_005_000L + idx * 10_000L,
                durationSec = 5L,
                filename = "n$idx.m4a",
                audioUri = "content://media/$idx",
                status = AnalyzedCallRecord.STATUS_COMPLETED,
            )
        }
        val olderIncoming = AnalyzedCallRecord(
            id = "old-evicted",
            callNumber = "0988888888",
            direction = AnalyzedCallRecord.DIRECTION_INCOMING,
            answeredAtMs = 500_000L,
            endedAtMs = 510_000L,
            durationSec = 10L,
            filename = "old.m4a",
            audioUri = "content://media/99",
            status = AnalyzedCallRecord.STATUS_ANALYZING,
        )

        val (afterReject, admitted) = AnalyzedCallStore.admitRecordToList(
            existing = newerRecords,
            incoming = olderIncoming,
            maxEntries = 3,
        )
        assertFalse(admitted)
        assertEquals(3, afterReject.size)
        assertFalse(afterReject.any { it.id == "old-evicted" })

        // Deleting a record prevents progress/completion writes from resurrecting it
        val afterDelete = AnalyzedCallStore.deleteRecordFromList(newerRecords, "new-1")
        val (afterTick, updated) = AnalyzedCallStore.updateRecordInListIfPresent(
            existing = afterDelete,
            incoming = newerRecords.first().copy(uploadProgress = 0.87),
            maxEntries = 3,
        )
        assertFalse(updated)
        assertFalse(afterTick.any { it.id == "new-1" })
    }

    @Test
    fun formatUtcIsoTimestampProducesApi24SafeUtcIsoString() {
        assertEquals("2026-12-11T07:00:00.000Z", PostCallAnalysisClient.formatUtcIsoTimestamp(1796972400000L))
        assertEquals("1970-01-01T00:00:00.000Z", PostCallAnalysisClient.formatUtcIsoTimestamp(0L))
    }

    @Test
    fun validateAuthenticatedUploadUrlEnforcesTrustedHttpsOriginInRelease() {
        val trusted = "https://api.scamshield.vn/api"
        assertEquals(
            "https://api.scamshield.vn/api/audio/recordings/analyze",
            PostCallConfigStore.validateAuthenticatedUploadUrl(
                endpointUrl = "https://api.scamshield.vn/api/audio/recordings/analyze",
                trustedSyncedBaseUrl = trusted,
                allowDebugHttpAndOverrides = false,
            ),
        )

        // Release rejects HTTP and mismatched HTTPS origins
        var rejectedHttp = false
        try {
            PostCallConfigStore.validateAuthenticatedUploadUrl(
                endpointUrl = "http://api.scamshield.vn/api/audio/recordings/analyze",
                trustedSyncedBaseUrl = trusted,
                allowDebugHttpAndOverrides = false,
            )
        } catch (_: IllegalStateException) {
            rejectedHttp = true
        }
        assertTrue(rejectedHttp)

        var rejectedUntrustedOrigin = false
        try {
            PostCallConfigStore.validateAuthenticatedUploadUrl(
                endpointUrl = "https://evil.example.com/api/audio/recordings/analyze",
                trustedSyncedBaseUrl = trusted,
                allowDebugHttpAndOverrides = false,
            )
        } catch (_: IllegalStateException) {
            rejectedUntrustedOrigin = true
        }
        assertTrue(rejectedUntrustedOrigin)

        // Debug allows local HTTP emulator/adb-reverse override
        assertEquals(
            "http://10.0.2.2:8080/api/audio/recordings/analyze",
            PostCallConfigStore.validateAuthenticatedUploadUrl(
                endpointUrl = "http://10.0.2.2:8080/api/audio/recordings/analyze",
                trustedSyncedBaseUrl = trusted,
                allowDebugHttpAndOverrides = true,
            ),
        )
    }

    @Test
    fun recordingScannerRejectsVoiceMemosAndConflictingCallersAndFallsBackFromSafToMediaStore() {
        val voiceMemo = RecordingCandidate(
            uriString = "content://doc/memo",
            displayName = "voice_memo_001.m4a",
            sizeBytes = 60_000L,
            lastModifiedMs = 30_500L,
            relativePath = "primary:Recordings",
        )
        val otherCaller = RecordingCandidate(
            uriString = "content://doc/other",
            displayName = "0911111111_2026-12-11.m4a",
            sizeBytes = 60_000L,
            lastModifiedMs = 30_600L,
            relativePath = "primary:Recordings/Record/Call",
        )
        // Automatic SAF scan must NOT select a generic memo or another caller's recording by recency alone
        val autoRejected = RecordingFolderScanner.selectFromSources(
            safCandidates = listOf(voiceMemo, otherCaller),
            mediaStoreCandidates = { emptyList() },
            processedKeys = emptySet(),
            callStartMs = 10_000L,
            callEndMs = 30_000L,
            callNumber = "0947979716",
            isAutomatic = true,
        )
        assertNull(autoRejected.candidate)

        // When SAF contains only an already-processed recording, fall back to MediaStore
        val processedSaf = RecordingCandidate(
            uriString = "content://doc/done",
            displayName = "0947979716_old.m4a",
            sizeBytes = 50_000L,
            lastModifiedMs = 30_200L,
            relativePath = "primary:Recordings/Record/Call",
        )
        val freshMediaStore = RecordingCandidate(
            uriString = "content://media/fresh",
            displayName = "+84947979716 2026-12-11.m4a",
            sizeBytes = 75_000L,
            lastModifiedMs = 30_800L,
            relativePath = "Recordings/Record/Call/",
        )
        var mediaQueried = false
        val fallbackSelection = RecordingFolderScanner.selectFromSources(
            safCandidates = listOf(processedSaf),
            mediaStoreCandidates = {
                mediaQueried = true
                listOf(freshMediaStore)
            },
            processedKeys = setOf(processedSaf.dedupKey()),
            callStartMs = 10_000L,
            callEndMs = 30_000L,
            callNumber = "0947979716",
            isAutomatic = true,
        )
        assertTrue(mediaQueried)
        assertEquals("MEDIA_STORE", fallbackSelection.sourceMode)
        assertEquals(freshMediaStore, fallbackSelection.candidate)

        // When both SAF and MediaStore have qualifying recordings, newest across merged sources wins
        var mediaQueriedWhenSafMatches = false
        val mergedSelection = RecordingFolderScanner.selectFromSources(
            safCandidates = listOf(processedSaf),
            mediaStoreCandidates = {
                mediaQueriedWhenSafMatches = true
                listOf(freshMediaStore)
            },
            processedKeys = emptySet(),
            callStartMs = 10_000L,
            callEndMs = 30_000L,
            callNumber = "0947979716",
            isAutomatic = true,
        )
        assertTrue(mediaQueriedWhenSafMatches)
        assertEquals("MEDIA_STORE", mergedSelection.sourceMode)
        assertEquals(freshMediaStore, mergedSelection.candidate)

        // When SAF and MediaStore point to the same recording (near-identical timestamp), deduplication keeps SAF
        val duplicateInMedia = processedSaf.copy(
            uriString = "content://media/dup-saf",
            lastModifiedMs = processedSaf.lastModifiedMs - 500L,
            relativePath = "Recordings/Record/Call/",
        )
        val safDedupSelection = RecordingFolderScanner.selectFromSources(
            safCandidates = listOf(processedSaf),
            mediaStoreCandidates = { listOf(duplicateInMedia) },
            processedKeys = emptySet(),
            callStartMs = 10_000L,
            callEndMs = 30_000L,
            callNumber = "0947979716",
            isAutomatic = true,
        )
        assertEquals("SAF", safDedupSelection.sourceMode)
        assertEquals(processedSaf, safDedupSelection.candidate)
    }

    @Test
    fun analyzedCallRecordRoundTripsAiDetailsJsonAndDefaultsLegacyJsonToEmpty() {
        val rawAiDetails = """{"tierExecuted":2,"councilAudit":{"consensusRatio":"3/3","leadModel":"ForensicCouncil-v1.1"}}"""
        val original = AnalyzedCallRecord(
            id = "rec-ai-1",
            callNumber = "0947979716",
            direction = AnalyzedCallRecord.DIRECTION_INCOMING,
            answeredAtMs = 100_000L,
            endedAtMs = 120_000L,
            durationSec = 20L,
            filename = "call_ai.m4a",
            audioUri = "content://media/50",
            status = AnalyzedCallRecord.STATUS_COMPLETED,
            verdict = "SCAM_RISK",
            tierExecuted = 2,
            aiDetailsJson = rawAiDetails,
        )

        val map = original.toMap()
        assertEquals(rawAiDetails, map["aiDetailsJson"])

        val restored = AnalyzedCallRecord.fromJson(original.toJson())
        assertEquals(rawAiDetails, restored.aiDetailsJson)

        val legacyJson = original.toJson().apply { remove("aiDetailsJson") }
        val restoredLegacy = AnalyzedCallRecord.fromJson(legacyJson)
        assertEquals("", restoredLegacy.aiDetailsJson)
    }

    @Test
    fun applyCoreResponseCapturesAiDetailsJsonAndPreservesExistingWhenNull() {
        val base = AnalyzedCallRecord(
            id = "rec-ai-2",
            callNumber = "0947979716",
            direction = AnalyzedCallRecord.DIRECTION_INCOMING,
            answeredAtMs = 100_000L,
            endedAtMs = 115_000L,
            durationSec = 15L,
            filename = "call_ai_2.m4a",
            audioUri = "content://media/51",
            status = AnalyzedCallRecord.STATUS_ANALYZING,
        )
        val aiDetails = org.json.JSONObject()
            .put("tierExecuted", 2)
            .put(
                "councilAudit",
                org.json.JSONObject()
                    .put("consensusRatio", "3/3")
                    .put("leadModel", "ForensicCouncil-v1.1"),
            )
        val analyzeResponse = org.json.JSONObject()
            .put("recordingId", "srv-ai-1")
            .put("verdict", "SCAM_RISK")
            .put("tierExecuted", 2)
            .put("riskScore", 92.5)
            .put("summary", "Cảnh báo giả danh công an.")
            .put("aiDetails", aiDetails)

        val applied = PostCallAnalysisClient.applyCoreResponse(
            record = base,
            data = analyzeResponse,
            resolvedUri = "content://media/51",
            existingTranscript = null,
            nowMs = 120_000L,
        )
        val parsedDetails = org.json.JSONObject(applied.aiDetailsJson)
        assertEquals(2, parsedDetails.getInt("tierExecuted"))
        assertEquals("3/3", parsedDetails.getJSONObject("councilAudit").getString("consensusRatio"))

        val nullDetailsResponse = org.json.JSONObject()
            .put("recordingId", "srv-ai-1")
            .put("verdict", "SCAM_RISK")
            .put("aiDetails", org.json.JSONObject.NULL)
        val preserved = PostCallAnalysisClient.applyCoreResponse(
            record = applied,
            data = nullDetailsResponse,
            resolvedUri = "content://media/51",
            existingTranscript = null,
            nowMs = 125_000L,
        )
        assertEquals(applied.aiDetailsJson, preserved.aiDetailsJson)
    }

    @Test
    fun analyzedCallRecordRoundTripsErrorTypeAndRetryAttemptAndResetsOnCompletion() {
        val failedRecord = AnalyzedCallRecord(
            id = "rec-err-1",
            callNumber = "0947979716",
            direction = AnalyzedCallRecord.DIRECTION_INCOMING,
            answeredAtMs = 100_000L,
            endedAtMs = 120_000L,
            durationSec = 20L,
            filename = "call_err.m4a",
            audioUri = "content://media/60",
            status = AnalyzedCallRecord.STATUS_FAILED,
            errorMessage = "Lỗi đường truyền tới máy chủ phân tích sau khi đã tự động thử lại.",
            errorType = AnalyzedCallRecord.ERROR_TYPE_NETWORK,
            retryAttempt = 1,
        )

        val map = failedRecord.toMap()
        assertEquals(AnalyzedCallRecord.ERROR_TYPE_NETWORK, map["errorType"])
        assertEquals(1, map["retryAttempt"])

        val restored = AnalyzedCallRecord.fromJson(failedRecord.toJson())
        assertEquals(AnalyzedCallRecord.ERROR_TYPE_NETWORK, restored.errorType)
        assertEquals(1, restored.retryAttempt)

        val legacyJson = failedRecord.toJson().apply {
            remove("errorType")
            remove("retryAttempt")
        }
        val restoredLegacy = AnalyzedCallRecord.fromJson(legacyJson)
        assertEquals("", restoredLegacy.errorType)
        assertEquals(0, restoredLegacy.retryAttempt)

        val completed = PostCallAnalysisClient.applyCoreResponse(
            record = failedRecord,
            data = org.json.JSONObject()
                .put("recordingId", "srv-recovered-1")
                .put("verdict", "LOW_RISK"),
            resolvedUri = "content://media/60",
            existingTranscript = null,
            nowMs = 130_000L,
        )
        assertEquals(AnalyzedCallRecord.STATUS_COMPLETED, completed.status)
        assertEquals("", completed.errorMessage)
        assertEquals("", completed.errorType)
        assertEquals(0, completed.retryAttempt)
    }

    @Test
    fun recoverInterruptedRecordsDefaultsErrorTypeToAnalysisAndResetsRetryAttempt() {
        val orphan = AnalyzedCallRecord(
            id = "rec-orphan-retry",
            callNumber = "0947979716",
            direction = AnalyzedCallRecord.DIRECTION_INCOMING,
            answeredAtMs = 100_000L,
            endedAtMs = 120_000L,
            durationSec = 20L,
            filename = "orphan_retry.m4a",
            audioUri = "content://media/61",
            status = AnalyzedCallRecord.STATUS_ANALYZING,
            uploadProgress = 0.23,
            errorType = "",
            retryAttempt = 1,
        )

        val (recovered, changed) = AnalyzedCallStore.recoverInterruptedRecords(
            existing = listOf(orphan),
            activeRecordIds = emptySet(),
            nowMs = 200_000L,
        )
        assertTrue(changed)
        val item = recovered.single()
        assertEquals(AnalyzedCallRecord.STATUS_FAILED, item.status)
        assertEquals(AnalyzedCallRecord.ERROR_TYPE_ANALYSIS, item.errorType)
        assertEquals(0, item.retryAttempt)
    }

    @Test
    fun pruneExpiredRecordsRetainsRecentAndAnalyzingRowsAndClampsTtl() {
        val now = 1_750_000_000_000L
        val dayMs = 86_400_000L
        val fresh = AnalyzedCallRecord(
            id = "fresh",
            callNumber = "0947979716",
            direction = AnalyzedCallRecord.DIRECTION_INCOMING,
            answeredAtMs = now - 2L * dayMs,
            endedAtMs = now - 2L * dayMs,
            durationSec = 10L,
            filename = "fresh.m4a",
            audioUri = "content://media/1",
            status = AnalyzedCallRecord.STATUS_COMPLETED,
            updatedAtMs = now - 2L * dayMs,
        )
        val expired = fresh.copy(
            id = "expired",
            answeredAtMs = now - 11L * dayMs,
            endedAtMs = now - 11L * dayMs,
            updatedAtMs = now - 11L * dayMs,
        )
        val analyzing = fresh.copy(
            id = "analyzing",
            answeredAtMs = now - 20L * dayMs,
            endedAtMs = now - 20L * dayMs,
            status = AnalyzedCallRecord.STATUS_ANALYZING,
            updatedAtMs = now - 20L * dayMs,
        )

        val kept = AnalyzedCallStore.pruneExpiredRecords(
            existing = listOf(fresh, expired, analyzing),
            ttlDays = 10,
            nowMs = now,
        )
        assertEquals(listOf("fresh", "analyzing"), kept.map { it.id })

        val keptAtMin = AnalyzedCallStore.pruneExpiredRecords(
            existing = listOf(fresh, expired, analyzing),
            ttlDays = 0,
            nowMs = now,
        )
        assertEquals(listOf("analyzing"), keptAtMin.map { it.id })
    }
}
