package com.scamshield.scamshield_mobile.voip

import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.provider.CallLog
import androidx.room.Room
import androidx.test.core.app.ApplicationProvider
import com.scamshield.scamshield_mobile.call.CallScreeningRepository
import com.scamshield.scamshield_mobile.call.db.CallScreeningDatabase
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.text.Normalizer

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class CallLogRecordingMatcherTest {
    private lateinit var context: Context
    private lateinit var database: CallScreeningDatabase
    private lateinit var repository: CallScreeningRepository

    @Before
    fun setUp() {
        context = ApplicationProvider.getApplicationContext()
        database = Room.inMemoryDatabaseBuilder(context, CallScreeningDatabase::class.java)
            .allowMainThreadQueries()
            .build()
        repository = CallScreeningRepository(
            context = context,
            database = database,
            legacyPrefsName = "test_matcher_legacy_prefs",
            legacyAnalyzedPrefsName = "test_matcher_analyzed_v3",
            legacyAnalyzedV2PrefsName = "test_matcher_analyzed_v2",
            clock = { 1_750_200_000_000L },
        )
        AnalyzedCallStore.setRepositoryForTesting(repository)
    }

    @After
    fun tearDown() {
        AnalyzedCallStore.setRepositoryForTesting(null)
        database.close()
    }

    @Test
    fun matchRecordingRespectsTimestampWindowBoundariesAndRejectsConflictingCallerNumber() {
        val log = CallLogEntry(
            number = "0947979716",
            cachedName = "Ku Hiếu",
            dateMs = 1_000_000L,
            durationSec = 30L, // endedAtMs = 1_030_000L
            direction = AnalyzedCallRecord.DIRECTION_OUTGOING,
        )
        val baseCandidate = RecordingCandidate(
            uriString = "content://media/1",
            displayName = "Ku Hiếu 2026-12-12 18-22-02.m4a",
            sizeBytes = 80_000L,
            lastModifiedMs = 1_030_000L,
            relativePath = "Recordings/Record/Call/",
        )

        assertEquals(log, CallLogRecordingMatcher.matchRecording(baseCandidate.copy(lastModifiedMs = 1_030_000L - 15_000L), listOf(log)))
        assertEquals(log, CallLogRecordingMatcher.matchRecording(baseCandidate.copy(lastModifiedMs = 1_030_000L + 45_000L), listOf(log)))
        assertNull(CallLogRecordingMatcher.matchRecording(baseCandidate.copy(lastModifiedMs = 1_030_000L - 15_001L), listOf(log)))
        assertNull(CallLogRecordingMatcher.matchRecording(baseCandidate.copy(lastModifiedMs = 1_030_000L + 45_001L), listOf(log)))

        val conflictingCandidate = baseCandidate.copy(displayName = "0911222333 2026-12-12 18-22-02.m4a")
        assertNull(CallLogRecordingMatcher.matchRecording(conflictingCandidate, listOf(log)))
    }

    @Test
    fun matchRecordingTieBreaksByPreferredNumberFilenameNumberContactNameThenDelta() {
        val candidateTime = 2_035_000L
        val preferredLog = CallLogEntry(
            number = "0947979716",
            cachedName = "Người A",
            dateMs = 2_000_000L,
            durationSec = 20L, // endedAtMs = 2_020_000L, delta = 15s
            direction = AnalyzedCallRecord.DIRECTION_INCOMING,
        )
        val closerContactLog = CallLogEntry(
            number = "0988777666",
            cachedName = "Ku Hiếu",
            dateMs = 2_000_000L,
            durationSec = 34L, // endedAtMs = 2_034_000L, delta = 1s
            direction = AnalyzedCallRecord.DIRECTION_OUTGOING,
        )
        val closestGenericLog = CallLogEntry(
            number = "0977666555",
            cachedName = "X", // length < 2 should be ignored
            dateMs = 2_000_000L,
            durationSec = 35L, // endedAtMs = 2_035_000L, delta = 0s
            direction = AnalyzedCallRecord.DIRECTION_INCOMING,
        )

        val nfdContactName = Normalizer.normalize("ku hiếu 2026-12-12.m4a", Normalizer.Form.NFD)
        val contactCandidate = RecordingCandidate(
            uriString = "content://media/2",
            displayName = nfdContactName,
            sizeBytes = 64_000L,
            lastModifiedMs = candidateTime,
            relativePath = "Recordings/Record/Call/",
        )

        // (1) preferredCallNumber wins over contact name and closer delta
        assertEquals(
            preferredLog,
            CallLogRecordingMatcher.matchRecording(
                candidate = contactCandidate,
                callLogs = listOf(closestGenericLog, closerContactLog, preferredLog),
                preferredCallNumber = "+84947979716",
            ),
        )

        // (3) Contact name match (case-insensitive, NFD/NFC safe) wins over closer delta and 1-char cachedName
        assertEquals(
            closerContactLog,
            CallLogRecordingMatcher.matchRecording(
                candidate = contactCandidate,
                callLogs = listOf(closestGenericLog, closerContactLog, preferredLog),
            ),
        )

        // (2) Filename number match beats contact name match
        val numberCandidate = contactCandidate.copy(displayName = "Ku Hiếu 0947979716.m4a")
        assertEquals(
            preferredLog,
            CallLogRecordingMatcher.matchRecording(
                candidate = numberCandidate,
                callLogs = listOf(closerContactLog, preferredLog),
            ),
        )

        // (4) Smallest abs(lastModifiedMs - endedAtMs) wins when nothing else differentiates
        val plainCandidate = contactCandidate.copy(displayName = "call_recording_01.m4a")
        assertEquals(
            closestGenericLog,
            CallLogRecordingMatcher.matchRecording(
                candidate = plainCandidate,
                callLogs = listOf(preferredLog, closerContactLog, closestGenericLog),
            ),
        )
    }

    @Test
    fun mergeAndDeduplicateSourcesPrefersSafOnExactAndNearDuplicates() {
        val safExact = RecordingCandidate("content://saf/1", "Call_0947979716.m4a", 50_000L, 100_000L, "primary:Recordings/Call")
        val mediaExact = RecordingCandidate("content://media/1", "Call_0947979716.m4a", 50_000L, 100_000L, "Recordings/Call/")

        val safMsPrecision = RecordingCandidate("content://saf/2", "Ku Hiếu.m4a", 70_000L, 200_750L, "primary:Recordings/Call")
        val mediaSecPrecision = RecordingCandidate("content://media/2", "ku hiếu.m4a", 70_000L, 200_000L, "Recordings/Call/")

        val mediaDistinctTime = RecordingCandidate("content://media/3", "ku hiếu.m4a", 70_000L, 203_000L, "Recordings/Call/")
        val mediaDistinctSize = RecordingCandidate("content://media/4", "ku hiếu.m4a", 71_000L, 200_500L, "Recordings/Call/")

        val merged = RecordingFolderScanner.mergeAndDeduplicateSources(
            safCandidates = listOf(safExact, safMsPrecision),
            mediaStoreCandidates = listOf(mediaExact, mediaSecPrecision, mediaDistinctTime, mediaDistinctSize),
        )

        assertEquals(4, merged.size)
        assertEquals(listOf("content://saf/1", "content://saf/2", "content://media/3", "content://media/4"), merged.map { it.candidate.uriString })
        assertTrue(merged[0].fromSaf)
        assertEquals("SAF", merged[0].sourceMode)
        assertTrue(merged[1].fromSaf)
        assertEquals("SAF", merged[1].sourceMode)
        assertFalse(merged[2].fromSaf)
        assertEquals("MEDIA_STORE", merged[2].sourceMode)
    }

    @Test
    fun buildPickerListMergesSortsResolvesCallLogsLazyDurationsAndExistingStates() {
        val nowMs = 1_750_000_000_000L
        val dayMs = 86_400_000L

        val safOlderCompleted = RecordingCandidate(
            uriString = "content://saf/completed",
            displayName = "0901111111_call.m4a",
            sizeBytes = 60_000L,
            lastModifiedMs = nowMs - 2L * dayMs,
            relativePath = "primary:CustomCalls",
        )
        val mediaNewestContact = RecordingCandidate(
            uriString = "content://media/contact",
            displayName = "Ku Hiếu 2026-12-12 18-22-02.m4a",
            sizeBytes = 82_000L,
            lastModifiedMs = nowMs - 10_000L,
            relativePath = "Recordings/Record/Call/",
        )
        val mediaMiddleFilenameOnly = RecordingCandidate(
            uriString = "content://media/filename",
            displayName = "+84988123456_2026.m4a",
            sizeBytes = 65_000L,
            lastModifiedMs = nowMs - 1L * dayMs,
            relativePath = "Recordings/Record/Call/",
        )
        val mediaPrunedByMaxItems = RecordingCandidate(
            uriString = "content://media/pruned",
            displayName = "0977000001_old.m4a",
            sizeBytes = 65_000L,
            lastModifiedMs = nowMs - 5L * dayMs,
            relativePath = "Recordings/Record/Call/",
        )
        val mediaTooOld = RecordingCandidate(
            uriString = "content://media/expired",
            displayName = "0977000002_ancient.m4a",
            sizeBytes = 65_000L,
            lastModifiedMs = nowMs - 31L * dayMs,
            relativePath = "Recordings/Record/Call/",
        )
        val mediaNoPhone = RecordingCandidate(
            uriString = "content://media/nophone",
            displayName = "call_unknown_speaker.m4a",
            sizeBytes = 55_000L,
            lastModifiedMs = nowMs - 3L * dayMs,
            relativePath = "Recordings/Record/Call/",
        )
        val mediaMusic = RecordingCandidate(
            uriString = "content://media/music",
            displayName = "0947979716_song.mp3",
            sizeBytes = 4_000_000L,
            lastModifiedMs = nowMs - 1_000L,
            relativePath = "Ringtones/",
        )
        val tinyCorrupt = RecordingCandidate(
            uriString = "content://saf/tiny",
            displayName = "0947979716_tiny.m4a",
            sizeBytes = 50L,
            lastModifiedMs = nowMs - 1_000L,
            relativePath = "primary:CustomCalls",
        )

        val contactLog = CallLogEntry(
            number = "0947979716",
            cachedName = "Ku Hiếu",
            dateMs = nowMs - 50_000L,
            durationSec = 38L, // endedAtMs = nowMs - 12_000L, delta = +2s
            direction = AnalyzedCallRecord.DIRECTION_OUTGOING,
        )

        val existingCompleted = AnalyzedCallRecord(
            id = safOlderCompleted.dedupKey(),
            callNumber = "0901111111",
            direction = AnalyzedCallRecord.DIRECTION_INCOMING,
            answeredAtMs = nowMs - 2L * dayMs - 20_000L,
            endedAtMs = nowMs - 2L * dayMs,
            durationSec = 20L,
            filename = safOlderCompleted.displayName,
            audioUri = safOlderCompleted.uriString,
            status = AnalyzedCallRecord.STATUS_COMPLETED,
            verdict = "SCAM_RISK",
        )
        val existingFailed = AnalyzedCallRecord(
            id = mediaMiddleFilenameOnly.dedupKey(),
            callNumber = "+84988123456",
            direction = AnalyzedCallRecord.DIRECTION_INCOMING,
            answeredAtMs = nowMs - 1L * dayMs - 30_000L,
            endedAtMs = nowMs - 1L * dayMs,
            durationSec = 30L,
            filename = mediaMiddleFilenameOnly.displayName,
            audioUri = mediaMiddleFilenameOnly.uriString,
            status = AnalyzedCallRecord.STATUS_FAILED,
        )

        val resolvedDurationUris = ArrayList<String>()
        val result = RecordingFolderScanner.buildPickerList(
            safCandidates = listOf(safOlderCompleted, tinyCorrupt),
            mediaStoreCandidates = listOf(
                mediaNewestContact,
                mediaMiddleFilenameOnly,
                mediaPrunedByMaxItems,
                mediaTooOld,
                mediaNoPhone,
                mediaMusic,
            ),
            callLogs = listOf(contactLog),
            existingById = mapOf(
                existingCompleted.id to existingCompleted,
                existingFailed.id to existingFailed,
            ),
            callLogPermissionGranted = true,
            nowMs = nowMs,
            maxItems = 3,
            maxAgeDays = 30,
            durationResolver = { uri ->
                resolvedDurationUris.add(uri)
                if (uri == mediaMiddleFilenameOnly.uriString) 42L else 15L
            },
        )

        assertEquals(3, result.items.size)
        assertEquals(1, result.skippedWithoutPhoneCount)
        assertTrue(result.callLogPermissionGranted)

        // Item 0: newest MediaStore contact-named recording beats older SAF recording
        val first = result.items[0]
        assertEquals(mediaNewestContact.dedupKey(), first.id)
        assertEquals("MEDIA_STORE", first.sourceMode)
        assertEquals("0947979716", first.callNumber)
        assertEquals("Ku Hiếu", first.contactName)
        assertEquals(AnalyzedCallRecord.DIRECTION_OUTGOING, first.direction)
        assertEquals(contactLog.dateMs, first.callTimestampMs)
        assertEquals(contactLog.endedAtMs, first.endedAtMs)
        assertEquals(38L, first.durationSec)
        assertEquals("UNANALYZED", first.analysisState)
        assertEquals("", first.existingRecordId)
        assertEquals("", first.verdict)

        // Item 1: filename-only recording gets duration from durationResolver and back-computes callTimestampMs
        val second = result.items[1]
        assertEquals(mediaMiddleFilenameOnly.dedupKey(), second.id)
        assertEquals("+84988123456", second.callNumber)
        assertEquals("", second.contactName)
        assertEquals(AnalyzedCallRecord.DIRECTION_INCOMING, second.direction)
        assertEquals(42L, second.durationSec)
        assertEquals(mediaMiddleFilenameOnly.lastModifiedMs, second.endedAtMs)
        assertEquals(mediaMiddleFilenameOnly.lastModifiedMs - 42_000L, second.callTimestampMs)
        assertEquals("FAILED", second.analysisState)
        assertEquals(existingFailed.id, second.existingRecordId)
        assertEquals("", second.verdict)

        // Item 2: SAF recording with COMPLETED status and verdict
        val third = result.items[2]
        assertEquals(safOlderCompleted.dedupKey(), third.id)
        assertEquals("SAF", third.sourceMode)
        assertEquals("COMPLETED", third.analysisState)
        assertEquals(existingCompleted.id, third.existingRecordId)
        assertEquals("SCAM_RISK", third.verdict)

        // durationResolver MUST NOT be called for CallLog-matched item or items pruned beyond maxItems
        assertEquals(listOf(mediaMiddleFilenameOnly.uriString, safOlderCompleted.uriString), resolvedDurationUris)

        // Wire map contract verification
        val resultMap = result.toMap()
        assertEquals(setOf("items", "skippedWithoutPhoneCount", "callLogPermissionGranted"), resultMap.keys)
        @Suppress("UNCHECKED_CAST")
        val firstMap = (resultMap["items"] as List<Map<String, Any?>>).first()
        assertEquals(
            setOf(
                "id", "audioUri", "displayName", "sizeBytes", "lastModifiedMs",
                "relativePath", "sourceMode", "callNumber", "contactName", "direction",
                "callTimestampMs", "endedAtMs", "durationSec", "analysisState",
                "existingRecordId", "verdict",
            ),
            firstMap.keys,
        )
    }

    @Test
    fun automaticPostCallScanResolvesContactNamedRecordingViaCallLog() {
        val contactRecording = RecordingCandidate(
            uriString = "content://media/contact-auto",
            displayName = "Ku Hiếu 2026-12-12 18-22-02.m4a",
            sizeBytes = 75_000L,
            lastModifiedMs = 132_000L,
            relativePath = "Recordings/Record/Call/",
        )
        val callLog = CallLogEntry(
            number = "0947979716",
            cachedName = "Ku Hiếu",
            dateMs = 100_000L,
            durationSec = 30L,
            direction = AnalyzedCallRecord.DIRECTION_OUTGOING,
        )

        val selected = RecordingFolderScanner.selectFromSources(
            safCandidates = emptyList(),
            mediaStoreCandidates = { listOf(contactRecording) },
            processedKeys = emptySet(),
            callStartMs = 100_000L,
            callEndMs = 130_000L,
            callNumber = "Unknown",
            isAutomatic = true,
            callLogs = listOf(callLog),
        )

        assertEquals("MEDIA_STORE", selected.sourceMode)
        assertNotNull(selected.match)
        assertEquals("0947979716", selected.match?.callNumber)
        assertEquals(AnalyzedCallRecord.DIRECTION_OUTGOING, selected.match?.direction)
        assertEquals(100_000L, selected.match?.callStartMs)
        assertEquals(130_000L, selected.match?.callEndMs)
        assertEquals(30L, selected.match?.durationSec)

        // Processed key exclusion still holds for automatic scan
        val skippedProcessed = RecordingFolderScanner.selectFromSources(
            safCandidates = emptyList(),
            mediaStoreCandidates = { listOf(contactRecording) },
            processedKeys = setOf(contactRecording.dedupKey()),
            callStartMs = 100_000L,
            callEndMs = 130_000L,
            callNumber = "Unknown",
            isAutomatic = true,
            callLogs = listOf(callLog),
        )
        assertNull(skippedProcessed.match)
    }

    @Test
    fun queryRecentCallsFiltersRowsAndHandlesSecurityExceptionGracefully() {
        val fakeProvider = Robolectric.setupContentProvider(FakeCallLogProvider::class.java, CallLog.AUTHORITY)
        fakeProvider.throwSecurityException = true
        assertTrue(CallLogRecordingMatcher.queryRecentCalls(context, minTimestampMs = 0L).isEmpty())

        fakeProvider.throwSecurityException = false
        fakeProvider.rows = listOf(
            arrayOf("0947979716", "Ku Hiếu", 500_000L, 45L, CallLog.Calls.OUTGOING_TYPE),
            arrayOf("+84912345678", "  Anh Bình  ", 400_000L, 12L, CallLog.Calls.INCOMING_TYPE),
            arrayOf("0900000001", "Missed", 350_000L, 0L, CallLog.Calls.INCOMING_TYPE),
            arrayOf("0900000002", "MissedType", 340_000L, 10L, CallLog.Calls.MISSED_TYPE),
            arrayOf("Unknown", "InvalidNum", 330_000L, 20L, CallLog.Calls.INCOMING_TYPE),
        )

        val entries = CallLogRecordingMatcher.queryRecentCalls(context, minTimestampMs = 100_000L, limit = 10)
        assertEquals(2, entries.size)
        assertEquals("0947979716", entries[0].number)
        assertEquals("Ku Hiếu", entries[0].cachedName)
        assertEquals(AnalyzedCallRecord.DIRECTION_OUTGOING, entries[0].direction)
        assertEquals(545_000L, entries[0].endedAtMs)

        assertEquals("+84912345678", entries[1].number)
        assertEquals("Anh Bình", entries[1].cachedName)
        assertEquals(AnalyzedCallRecord.DIRECTION_INCOMING, entries[1].direction)
    }

    @Test
    fun admitAndAnalyzeSelectedRecordingValidatesAccountPhoneDuplicatesEvictionAndAdmits() {
        val sampleInput = SelectedRecordingInput(
            audioUri = "content://media/100",
            displayName = "Ku Hiếu 2026-12-12 18-22-02.m4a",
            sizeBytes = 90_000L,
            lastModifiedMs = 1_750_000_000_000L,
            relativePath = "Recordings/Record/Call/",
            sourceMode = "MEDIA_STORE",
            callNumber = "0947979716",
            direction = AnalyzedCallRecord.DIRECTION_OUTGOING,
            answeredAtMs = 0L,
            endedAtMs = 0L,
            durationSec = 0L,
        )
        var dispatched = 0

        // 1. No active account
        val noAccount = PostCallAnalysisClient.admitAndAnalyzeSelectedRecording(
            appContext = context,
            selection = sampleInput,
            nowMs = 1_750_000_005_000L,
            durationResolver = { 25L },
            dispatch = { dispatched += 1 },
        )
        assertFalse(noAccount.ok)
        assertEquals("no_account", noAccount.code)
        assertEquals("Vui lòng đăng nhập để phân tích cuộc gọi.", noAccount.message)
        assertEquals(0, dispatched)

        // Activate account
        assertTrue(repository.setActiveAccount("user:picker"))

        // 2. Invalid phone number
        val invalidPhone = PostCallAnalysisClient.admitAndAnalyzeSelectedRecording(
            appContext = context,
            selection = sampleInput.copy(callNumber = "Unknown"),
            nowMs = 1_750_000_005_000L,
            durationResolver = { 25L },
            dispatch = { dispatched += 1 },
        )
        assertFalse(invalidPhone.ok)
        assertEquals("invalid_phone", invalidPhone.code)
        assertEquals("Bản ghi âm không có số điện thoại hợp lệ.", invalidPhone.message)
        assertEquals(0, dispatched)

        // 3. First valid admission resolves duration & timestamps and dispatches analysis
        val admitted = PostCallAnalysisClient.admitAndAnalyzeSelectedRecording(
            appContext = context,
            selection = sampleInput,
            nowMs = 1_750_000_005_000L,
            durationResolver = { 25L },
            dispatch = { dispatched += 1 },
        )
        assertTrue(admitted.ok)
        assertFalse(admitted.alreadyExists)
        val expectedId = "${sampleInput.displayName}|${sampleInput.sizeBytes}|${sampleInput.lastModifiedMs}"
        assertEquals(expectedId, admitted.recordId)
        assertEquals(1, dispatched)
        assertEquals(25L, admitted.record?.get("durationSec"))
        assertEquals(sampleInput.lastModifiedMs, admitted.record?.get("endedAtMs"))
        assertEquals(sampleInput.lastModifiedMs - 25_000L, admitted.record?.get("answeredAtMs"))
        assertEquals(AnalyzedCallRecord.STATUS_ANALYZING, admitted.record?.get("status"))

        // Verify readAllRecords helper returns the newly admitted record
        val records = AnalyzedCallStore.readAllRecords(context, "user:picker")
        assertEquals(1, records.size)
        assertEquals(expectedId, records.single().id)

        // 4. Re-selecting same recording returns alreadyExists=true without re-dispatching
        val duplicate = PostCallAnalysisClient.admitAndAnalyzeSelectedRecording(
            appContext = context,
            selection = sampleInput,
            nowMs = 1_750_000_006_000L,
            durationResolver = { 25L },
            dispatch = { dispatched += 1 },
        )
        assertTrue(duplicate.ok)
        assertTrue(duplicate.alreadyExists)
        assertEquals(expectedId, duplicate.recordId)
        assertEquals(1, dispatched)

        // 5. Eviction when store already holds 60 newer records
        val baseTs = 1_750_100_000_000L
        for (i in 1..CallScreeningRepository.MAX_ANALYZED_CALLS) {
            AnalyzedCallStore.upsert(
                context = context,
                accountKey = "user:picker",
                record = AnalyzedCallRecord(
                    id = "newer-$i",
                    callNumber = "09000000${i.toString().padStart(2, '0')}",
                    direction = AnalyzedCallRecord.DIRECTION_INCOMING,
                    answeredAtMs = baseTs + i * 1_000L,
                    endedAtMs = baseTs + i * 1_000L + 500L,
                    durationSec = 10L,
                    filename = "newer_$i.m4a",
                    audioUri = "content://media/$i",
                    status = AnalyzedCallRecord.STATUS_COMPLETED,
                    updatedAtMs = baseTs + i * 1_000L,
                ),
            )
        }
        val evicted = PostCallAnalysisClient.admitAndAnalyzeSelectedRecording(
            appContext = context,
            selection = sampleInput.copy(
                displayName = "very_old_call.m4a",
                lastModifiedMs = 1_749_000_000_000L,
                answeredAtMs = 1_749_000_000_000L - 10_000L,
                endedAtMs = 1_749_000_000_000L,
                durationSec = 10L,
            ),
            nowMs = 1_750_200_000_000L,
            durationResolver = { 10L },
            dispatch = { dispatched += 1 },
        )
        assertFalse(evicted.ok)
        assertEquals("store_evicted", evicted.code)
        assertEquals(
            "Bản ghi âm này cũ hơn 60 cuộc gọi đang lưu trong lịch sử nên không thể thêm vào danh sách.",
            evicted.message,
        )
        assertEquals(1, dispatched)
    }

    class FakeCallLogProvider : ContentProvider() {
        var throwSecurityException: Boolean = false
        var rows: List<Array<Any?>> = emptyList()

        override fun onCreate(): Boolean = true

        override fun query(
            uri: Uri,
            projection: Array<out String>?,
            selection: String?,
            selectionArgs: Array<out String>?,
            sortOrder: String?,
        ): Cursor {
            if (throwSecurityException) {
                throw SecurityException("READ_CALL_LOG denied")
            }
            val cursor = MatrixCursor(
                arrayOf(
                    CallLog.Calls.NUMBER,
                    CallLog.Calls.CACHED_NAME,
                    CallLog.Calls.DATE,
                    CallLog.Calls.DURATION,
                    CallLog.Calls.TYPE,
                ),
            )
            for (row in rows) {
                cursor.addRow(row)
            }
            return cursor
        }

        override fun getType(uri: Uri): String? = null
        override fun insert(uri: Uri, values: ContentValues?): Uri? = null
        override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int = 0
        override fun update(uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<out String>?): Int = 0
    }
}
