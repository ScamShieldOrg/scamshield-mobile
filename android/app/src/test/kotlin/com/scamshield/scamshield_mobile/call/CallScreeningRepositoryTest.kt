package com.scamshield.scamshield_mobile.call

import android.app.Notification
import android.app.NotificationManager
import android.content.Context
import androidx.room.Room
import androidx.test.core.app.ApplicationProvider
import com.scamshield.scamshield_mobile.call.db.CallScreeningDatabase
import com.scamshield.scamshield_mobile.call.db.CallScreeningSettingsEntity
import com.scamshield.scamshield_mobile.notifications.ScamShieldNotificationPublisher
import com.scamshield.scamshield_mobile.voip.AnalyzedCallRecord
import com.scamshield.scamshield_mobile.voip.AnalyzedCallStore
import com.scamshield.scamshield_mobile.voip.PostCallAnalysisClient
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class CallScreeningRepositoryTest {
    private lateinit var context: Context
    private lateinit var database: CallScreeningDatabase
    private lateinit var repository: CallScreeningRepository
    private val nowMs = AtomicLong(1_750_000_000_000L)
    private var skipTearDownOnDeadlock = false
    private val isolatedLegacyPrefs = "test_repo_isolated_legacy_prefs"
    private val isolatedAnalyzedV3Prefs = "test_repo_isolated_analyzed_v3"
    private val isolatedAnalyzedV2Prefs = "test_repo_isolated_analyzed_v2"

    @Before
    fun setUp() {
        context = ApplicationProvider.getApplicationContext()
        clearPrefs()
        database = Room.inMemoryDatabaseBuilder(context, CallScreeningDatabase::class.java)
            .allowMainThreadQueries()
            .build()
        repository = CallScreeningRepository(
            context = context,
            database = database,
            legacyPrefsName = isolatedLegacyPrefs,
            legacyAnalyzedPrefsName = isolatedAnalyzedV3Prefs,
            legacyAnalyzedV2PrefsName = isolatedAnalyzedV2Prefs,
            clock = { nowMs.get() },
        )
        AnalyzedCallStore.setRepositoryForTesting(repository)
        assertTrue(repository.setActiveAccount("user:1"))
    }

    @After
    fun tearDown() {
        if (!skipTearDownOnDeadlock) {
            AnalyzedCallStore.setRepositoryForTesting(null)
            database.close()
        }
        skipTearDownOnDeadlock = false
        clearPrefs()
    }

    private fun clearPrefs() {
        context.getSharedPreferences(isolatedLegacyPrefs, Context.MODE_PRIVATE).edit().clear().commit()
        context.getSharedPreferences(isolatedAnalyzedV3Prefs, Context.MODE_PRIVATE).edit().clear().commit()
        context.getSharedPreferences(isolatedAnalyzedV2Prefs, Context.MODE_PRIVATE).edit().clear().commit()
    }

    private fun sampleRecord(
        id: String,
        timestampMs: Long,
        status: String = AnalyzedCallRecord.STATUS_COMPLETED,
        callNumber: String = "0947979716",
    ): AnalyzedCallRecord {
        return AnalyzedCallRecord(
            id = id,
            callNumber = callNumber,
            direction = AnalyzedCallRecord.DIRECTION_INCOMING,
            answeredAtMs = timestampMs,
            endedAtMs = timestampMs + 10_000L,
            durationSec = 10L,
            filename = "$id.m4a",
            audioUri = "content://media/$id",
            status = status,
            verdict = if (status == AnalyzedCallRecord.STATUS_COMPLETED) "SCAM_RISK" else "",
            updatedAtMs = timestampMs,
        )
    }

    @Test
    fun roomExportsVersion2SchemaJson() {
        val candidates = listOf(
            File("schemas/com.scamshield.scamshield_mobile.call.db.CallScreeningDatabase/2.json"),
            File("app/schemas/com.scamshield.scamshield_mobile.call.db.CallScreeningDatabase/2.json"),
        )
        val schemaFile = candidates.firstOrNull { it.isFile && it.length() > 0L }
        assertTrue(
            "Expected Room exported schema 2.json in ${candidates.map { it.absolutePath }}",
            schemaFile != null,
        )
    }

    @Test
    fun canonicalFormatsCollapseToSinglePrimaryKeyRow() {
        val variants = listOf(
            "+84 947 979 716",
            "0084947979716",
            "tel:+84947979716;phone-context=+84",
            "0947-979-716",
        )
        for (variant in variants) {
            assertEquals(true, repository.setNumberBlocked(variant, blocked = true))
        }

        val config = repository.loadConfig()
        assertTrue(config.enabled)
        assertEquals(listOf("0947979716"), config.blacklist)

        for (variant in variants) {
            assertEquals(
                CallScreenDecision.Block("0947979716", "blacklist_exact_match"),
                repository.evaluateIncomingCall(variant),
            )
        }
    }

    @Test
    fun saveConfigDeduplicatesVariantsIntoSingleRowAndPreservesHistoryTtl() {
        assertTrue(repository.setAnalyzedHistoryTtlDays(21))
        val saved = repository.saveConfig(
            enabled = true,
            blacklist = listOf(
                "+84901234567",
                "0084901234567",
                "tel:+84901234567;phone-context=+84",
                "0901 234 567",
                "Unknown",
                "   ",
            ),
        )
        assertTrue(saved)
        assertEquals(listOf("0901234567"), repository.loadConfig().blacklist)
        assertTrue(database.callScreeningDao().isNumberBlocked("user:1", "0901234567"))
        assertEquals(21, repository.getAnalyzedHistoryTtlDays())
    }

    @Test
    fun repeatedBlockAndUnblockIsIdempotentAndInvalidInputReturnsNull() {
        assertNull(repository.setNumberBlocked("Unknown", blocked = true))
        assertNull(repository.setNumberBlocked("   ", blocked = false))

        assertEquals(true, repository.setNumberBlocked("+84999888777", blocked = true))
        assertEquals(true, repository.setNumberBlocked("0999 888 777", blocked = true))
        assertEquals(listOf("0999888777"), repository.loadConfig().blacklist)

        assertEquals(false, repository.setNumberBlocked("0084999888777", blocked = false))
        assertEquals(false, repository.setNumberBlocked("0999888777", blocked = false))
        assertTrue(repository.loadConfig().blacklist.isEmpty())
    }

    @Test
    fun listenerFiresStrictlyAfterCommitAndNeverOnFailure() {
        val notifications = AtomicInteger(0)
        val observedBlacklistInsideListener = ArrayList<List<String>>()
        val listener: () -> Unit = {
            notifications.incrementAndGet()
            assertFalse(database.inTransaction())
            observedBlacklistInsideListener.add(database.callScreeningDao().getAllBlockedNumbers("user:1"))
        }
        repository.addListener(listener)

        assertEquals(true, repository.setNumberBlocked("0911222333", blocked = true))
        assertEquals(1, notifications.get())
        assertEquals(listOf(listOf("0911222333")), observedBlacklistInsideListener)

        val sqliteDb = database.openHelper.writableDatabase
        sqliteDb.execSQL(
            """
            CREATE TRIGGER abort_block_write
            BEFORE INSERT ON blocked_numbers
            BEGIN
                SELECT RAISE(ABORT, 'simulated db failure');
            END;
            """.trimIndent(),
        )

        assertNull(repository.setNumberBlocked("0944555666", blocked = true))
        assertFalse(repository.saveConfig(enabled = false, blacklist = listOf("0944555666")))
        assertEquals(1, notifications.get())
        assertEquals(listOf("0911222333"), repository.loadConfig().blacklist)
        assertTrue(repository.loadConfig().enabled)

        sqliteDb.execSQL("DROP TRIGGER abort_block_write;")
        database.close()

        assertNull(repository.setNumberBlocked("0977888999", blocked = true))
        assertFalse(repository.saveConfig(enabled = false, blacklist = listOf("0977888999")))
        assertEquals(1, notifications.get())

        repository.removeListener(listener)
    }

    @Test
    fun accountsIsolateBlockedNumbersLogsAndLogoutStopsBlockingWithoutLogging() {
        assertEquals(true, repository.setNumberBlocked("+84947979716", blocked = true))
        assertTrue(
            repository.appendLog(
                CallLogEntry(
                    timestampMs = nowMs.get(),
                    rawNumber = "+84947979716",
                    normalizedNumber = "0947979716",
                    action = "BLOCKED",
                    reason = "blacklist_exact_match",
                    latencyMs = 9L,
                ),
            ),
        )
        assertEquals(
            CallScreenDecision.Block("0947979716", "blacklist_exact_match"),
            repository.evaluateIncomingCall("0947979716"),
        )

        assertTrue(repository.setActiveAccount(null))
        assertNull(repository.getActiveAccountKey())
        assertFalse(repository.loadConfig().enabled)
        assertTrue(repository.loadConfig().blacklist.isEmpty())
        assertTrue(repository.readLogs().isEmpty())
        assertFalse(repository.saveConfig(enabled = true, blacklist = listOf("0911222333")))
        assertNull(repository.setNumberBlocked("0911222333", blocked = true))
        assertFalse(repository.setAnalyzedHistoryTtlDays(5))
        assertFalse(repository.clearLogs())
        assertEquals(
            CallScreenDecision.Allow("0947979716", CallScreeningRepository.REASON_NO_ACTIVE_ACCOUNT),
            repository.evaluateIncomingCall("0947979716"),
        )
        assertFalse(
            repository.appendLog(
                CallLogEntry(
                    timestampMs = nowMs.get() + 1_000L,
                    rawNumber = "0947979716",
                    normalizedNumber = "0947979716",
                    action = "ALLOWED",
                    reason = CallScreeningRepository.REASON_NO_ACTIVE_ACCOUNT,
                    latencyMs = 2L,
                ),
            ),
        )

        assertTrue(repository.setActiveAccount("user:2"))
        assertTrue(repository.loadConfig().enabled)
        assertTrue(repository.loadConfig().blacklist.isEmpty())
        assertTrue(repository.readLogs().isEmpty())
        assertEquals(
            CallScreenDecision.Allow("0947979716", "clean_number"),
            repository.evaluateIncomingCall("0947979716"),
        )
        assertEquals(true, repository.setNumberBlocked("0911222333", blocked = true))
        assertEquals(
            CallScreenDecision.Block("0911222333", "blacklist_exact_match"),
            repository.evaluateIncomingCall("0911222333"),
        )

        assertTrue(repository.setActiveAccount("user:1"))
        assertEquals(listOf("0947979716"), repository.loadConfig().blacklist)
        assertEquals(1, repository.readLogs().size)
        assertEquals(
            CallScreenDecision.Block("0947979716", "blacklist_exact_match"),
            repository.evaluateIncomingCall("0947979716"),
        )
        assertEquals(
            CallScreenDecision.Allow("0911222333", "clean_number"),
            repository.evaluateIncomingCall("0911222333"),
        )
    }

    @Test
    fun appendLogCapsAtFiftyPerAccountWithoutTouchingOtherAccounts() {
        assertTrue(repository.setActiveAccount("user:2"))
        assertTrue(
            repository.appendLog(
                CallLogEntry(
                    timestampMs = 1_700_000_000_500L,
                    rawNumber = "0911222333",
                    normalizedNumber = "0911222333",
                    action = "ALLOWED",
                    reason = "clean_number",
                    latencyMs = 5L,
                ),
            ),
        )

        assertTrue(repository.setActiveAccount("user:1"))
        for (i in 1..60) {
            val ok = repository.appendLog(
                CallLogEntry(
                    timestampMs = 1_700_000_000_000L + i * 1_000L,
                    rawNumber = "+84988000${i.toString().padStart(2, '0')}",
                    normalizedNumber = "0988000${i.toString().padStart(2, '0')}",
                    action = "BLOCKED",
                    reason = "blacklist_exact_match",
                    latencyMs = i.toLong(),
                ),
            )
            assertTrue(ok)
        }

        val acc1Logs = repository.readLogs()
        assertEquals(CallScreeningRepository.MAX_LOGS, acc1Logs.size)
        assertEquals(1_700_000_060_000L, acc1Logs.first()["timestampMs"])
        assertEquals(1_700_000_011_000L, acc1Logs.last()["timestampMs"])

        assertTrue(repository.clearLogs())
        assertTrue(repository.readLogs().isEmpty())

        assertTrue(repository.setActiveAccount("user:2"))
        val acc2Logs = repository.readLogs()
        assertEquals(1, acc2Logs.size)
        assertEquals("0911222333", acc2Logs.single()["normalizedNumber"])
    }

    @Test
    fun allowedLogsDoNotEvictBlockedLogsBlockedCapsAtFiveHundredAndIsolatesAccounts() {
        assertTrue(repository.setActiveAccount("user:2"))
        assertTrue(
            repository.appendLog(
                CallLogEntry(
                    timestampMs = 1_700_000_000_100L,
                    rawNumber = "+84911222333",
                    normalizedNumber = "",
                    action = CallScreeningRepository.ACTION_BLOCKED,
                    reason = "blacklist_exact_match",
                    latencyMs = 4L,
                ),
            ),
        )

        assertTrue(repository.setActiveAccount("user:1"))
        for (i in 1..3) {
            assertTrue(
                repository.appendLog(
                    CallLogEntry(
                        timestampMs = 1_700_000_000_000L + i * 1_000L,
                        rawNumber = "+8494797971$i",
                        normalizedNumber = "",
                        action = CallScreeningRepository.ACTION_BLOCKED,
                        reason = "blacklist_exact_match",
                        latencyMs = 6L,
                    ),
                ),
            )
        }

        for (i in 1..60) {
            assertTrue(
                repository.appendLog(
                    CallLogEntry(
                        timestampMs = 1_700_000_100_000L + i * 1_000L,
                        rawNumber = "09000000${i.toString().padStart(2, '0')}",
                        normalizedNumber = "09000000${i.toString().padStart(2, '0')}",
                        action = "ALLOWED",
                        reason = "clean_number",
                        latencyMs = 3L,
                    ),
                ),
            )
        }

        val blockedAfterAllowedBurst = repository.readBlockedLogs()
        assertEquals(3, blockedAfterAllowedBurst.size)
        assertEquals(
            listOf("0947979713", "0947979712", "0947979711"),
            blockedAfterAllowedBurst.map { it["normalizedNumber"] },
        )
        assertEquals(
            setOf("id", "timestampMs", "rawNumber", "normalizedNumber", "reason"),
            blockedAfterAllowedBurst.first().keys,
        )
        assertEquals(
            CallScreeningRepository.MAX_LOGS,
            database.callScreeningDao().getRecentLogs("user:1", 200).count { it.action != CallScreeningRepository.ACTION_BLOCKED },
        )

        for (i in 4..505) {
            assertTrue(
                repository.appendLog(
                    CallLogEntry(
                        timestampMs = 1_700_001_000_000L + i * 1_000L,
                        rawNumber = "+8498800${i.toString().padStart(4, '0')}",
                        normalizedNumber = "098800${i.toString().padStart(4, '0')}",
                        action = CallScreeningRepository.ACTION_BLOCKED,
                        reason = "blacklist_exact_match",
                        latencyMs = 5L,
                    ),
                ),
            )
        }

        val acc1Blocked = repository.readBlockedLogs()
        assertEquals(CallScreeningRepository.MAX_BLOCKED_LOGS, acc1Blocked.size)
        assertEquals(1_700_001_505_000L, acc1Blocked.first()["timestampMs"])
        assertEquals(1_700_001_006_000L, acc1Blocked.last()["timestampMs"])
        assertEquals(
            CallScreeningRepository.MAX_LOGS,
            database.callScreeningDao().getRecentLogs("user:1", 600).count { it.action != CallScreeningRepository.ACTION_BLOCKED },
        )

        assertTrue(repository.setActiveAccount("user:2"))
        val acc2Blocked = repository.readBlockedLogs()
        assertEquals(1, acc2Blocked.size)
        assertEquals("0911222333", acc2Blocked.single()["normalizedNumber"])

        assertTrue(repository.setActiveAccount(null))
        assertTrue(repository.readBlockedLogs().isEmpty())
        assertFalse(repository.deleteBlockedLogsForNumber("0911222333"))
        assertFalse(repository.clearBlockedLogs())
    }

    @Test
    fun deleteBlockedLogsForNumberMatchesCanonicalFormatPreservesBlacklistAndOtherLogsAndNotifiesAfterCommit() {
        assertEquals(true, repository.setNumberBlocked("0947979716", blocked = true))
        assertEquals(true, repository.setNumberBlocked("0911222333", blocked = true))

        assertTrue(
            repository.appendLog(
                CallLogEntry(
                    timestampMs = 1_700_000_001_000L,
                    rawNumber = "+84947979716",
                    normalizedNumber = "0947979716",
                    action = CallScreeningRepository.ACTION_BLOCKED,
                    reason = "blacklist_exact_match",
                    latencyMs = 5L,
                ),
            ),
        )
        assertTrue(
            repository.appendLog(
                CallLogEntry(
                    timestampMs = 1_700_000_002_000L,
                    rawNumber = "0084 947 979 716",
                    normalizedNumber = "",
                    action = CallScreeningRepository.ACTION_BLOCKED,
                    reason = "blacklist_exact_match",
                    latencyMs = 6L,
                ),
            ),
        )
        assertTrue(
            repository.appendLog(
                CallLogEntry(
                    timestampMs = 1_700_000_003_000L,
                    rawNumber = "0947-979-716",
                    normalizedNumber = "0947979716",
                    action = "ALLOWED",
                    reason = "screening_disabled",
                    latencyMs = 2L,
                ),
            ),
        )
        assertTrue(
            repository.appendLog(
                CallLogEntry(
                    timestampMs = 1_700_000_004_000L,
                    rawNumber = "0911222333",
                    normalizedNumber = "0911222333",
                    action = CallScreeningRepository.ACTION_BLOCKED,
                    reason = "blacklist_exact_match",
                    latencyMs = 4L,
                ),
            ),
        )
        assertTrue(
            repository.appendLog(
                CallLogEntry(
                    timestampMs = 1_700_000_005_000L,
                    rawNumber = "0947979716",
                    normalizedNumber = "0947979716",
                    action = CallScreeningRepository.ACTION_BLOCKED,
                    reason = "blacklist_exact_match",
                    latencyMs = 4L,
                ),
                explicitAccountKey = "user:2",
            ),
        )

        val notifications = AtomicInteger(0)
        val observedRemaining = ArrayList<List<String>>()
        val listener: () -> Unit = {
            notifications.incrementAndGet()
            assertFalse(database.inTransaction())
            observedRemaining.add(
                repository.readBlockedLogs("user:1").map { it["normalizedNumber"].toString() },
            )
        }
        repository.addListener(listener)

        assertFalse(repository.deleteBlockedLogsForNumber("Unknown"))
        assertFalse(repository.deleteBlockedLogsForNumber("   "))
        assertEquals(0, notifications.get())

        assertTrue(repository.deleteBlockedLogsForNumber("tel:+84947-979-716;phone-context=+84"))
        assertEquals(1, notifications.get())
        assertEquals(listOf(listOf("0911222333")), observedRemaining)

        assertTrue(repository.deleteBlockedLogsForNumber("0947979716"))
        assertEquals(1, notifications.get())

        assertEquals(listOf("0911222333", "0947979716"), repository.loadConfig().blacklist)
        val remainingLogs = repository.readLogs()
        assertEquals(2, remainingLogs.size)
        assertEquals("BLOCKED", remainingLogs[0]["action"])
        assertEquals("0911222333", remainingLogs[0]["normalizedNumber"])
        assertEquals("ALLOWED", remainingLogs[1]["action"])
        assertEquals("0947979716", remainingLogs[1]["normalizedNumber"])

        val acc2Blocked = repository.readBlockedLogs("user:2")
        assertEquals(1, acc2Blocked.size)
        assertEquals("0947979716", acc2Blocked.single()["normalizedNumber"])

        repository.removeListener(listener)
    }

    @Test
    fun clearBlockedLogsRemovesOnlyBlockedLogsPreservesAllowedAndBlacklistAndNotifiesAfterCommit() {
        assertEquals(true, repository.setNumberBlocked("0947979716", blocked = true))
        assertTrue(
            repository.appendLog(
                CallLogEntry(
                    timestampMs = 1_700_000_001_000L,
                    rawNumber = "0947979716",
                    normalizedNumber = "0947979716",
                    action = CallScreeningRepository.ACTION_BLOCKED,
                    reason = "blacklist_exact_match",
                    latencyMs = 5L,
                ),
            ),
        )
        assertTrue(
            repository.appendLog(
                CallLogEntry(
                    timestampMs = 1_700_000_002_000L,
                    rawNumber = "0911222333",
                    normalizedNumber = "0911222333",
                    action = "ALLOWED",
                    reason = "clean_number",
                    latencyMs = 2L,
                ),
            ),
        )
        assertTrue(
            repository.appendLog(
                CallLogEntry(
                    timestampMs = 1_700_000_003_000L,
                    rawNumber = "0988777666",
                    normalizedNumber = "0988777666",
                    action = CallScreeningRepository.ACTION_BLOCKED,
                    reason = "blacklist_exact_match",
                    latencyMs = 3L,
                ),
                explicitAccountKey = "user:2",
            ),
        )

        val notifications = AtomicInteger(0)
        val observedCounts = ArrayList<Int>()
        val listener: () -> Unit = {
            notifications.incrementAndGet()
            assertFalse(database.inTransaction())
            observedCounts.add(repository.readBlockedLogs("user:1").size)
        }
        repository.addListener(listener)

        assertTrue(repository.clearBlockedLogs())
        assertEquals(1, notifications.get())
        assertEquals(listOf(0), observedCounts)
        assertTrue(repository.readBlockedLogs().isEmpty())

        assertTrue(repository.clearBlockedLogs())
        assertEquals(1, notifications.get())

        val remainingAcc1Logs = repository.readLogs()
        assertEquals(1, remainingAcc1Logs.size)
        assertEquals("ALLOWED", remainingAcc1Logs.single()["action"])
        assertEquals("0911222333", remainingAcc1Logs.single()["normalizedNumber"])
        assertEquals(listOf("0947979716"), repository.loadConfig().blacklist)

        assertEquals(1, repository.readBlockedLogs("user:2").size)

        repository.removeListener(listener)
    }

    @Test
    fun appendLogNotifiesAfterCommitAndNeverOnFailureOrNoActiveAccount() {
        val notifications = AtomicInteger(0)
        val observedBlockedCounts = ArrayList<Int>()
        val listener: () -> Unit = {
            notifications.incrementAndGet()
            assertFalse(database.inTransaction())
            observedBlockedCounts.add(repository.readBlockedLogs("user:1").size)
        }
        repository.addListener(listener)

        assertTrue(
            repository.appendLog(
                CallLogEntry(
                    timestampMs = 1_700_000_001_000L,
                    rawNumber = "+84947979716",
                    normalizedNumber = "0947979716",
                    action = CallScreeningRepository.ACTION_BLOCKED,
                    reason = "blacklist_exact_match",
                    latencyMs = 8L,
                ),
            ),
        )
        assertEquals(1, notifications.get())
        assertEquals(listOf(1), observedBlockedCounts)

        assertFalse(
            repository.appendLog(
                CallLogEntry(
                    timestampMs = 1_700_000_002_000L,
                    rawNumber = "0947979716",
                    normalizedNumber = "0947979716",
                    action = "ALLOWED",
                    reason = CallScreeningRepository.REASON_NO_ACTIVE_ACCOUNT,
                    latencyMs = 1L,
                ),
            ),
        )
        assertEquals(1, notifications.get())

        val sqliteDb = database.openHelper.writableDatabase
        sqliteDb.execSQL(
            """
            CREATE TRIGGER abort_log_insert
            BEFORE INSERT ON call_screening_logs
            BEGIN
                SELECT RAISE(ABORT, 'simulated log write failure');
            END;
            """.trimIndent(),
        )
        assertFalse(
            repository.appendLog(
                CallLogEntry(
                    timestampMs = 1_700_000_003_000L,
                    rawNumber = "0911222333",
                    normalizedNumber = "0911222333",
                    action = CallScreeningRepository.ACTION_BLOCKED,
                    reason = "blacklist_exact_match",
                    latencyMs = 4L,
                ),
            ),
        )
        assertEquals(1, notifications.get())
        assertEquals(1, repository.readBlockedLogs().size)
        sqliteDb.execSQL("DROP TRIGGER abort_log_insert;")

        assertTrue(repository.setActiveAccount(null))
        val countAfterLogout = notifications.get()
        assertFalse(
            repository.appendLog(
                CallLogEntry(
                    timestampMs = 1_700_000_004_000L,
                    rawNumber = "0911222333",
                    normalizedNumber = "0911222333",
                    action = CallScreeningRepository.ACTION_BLOCKED,
                    reason = "blacklist_exact_match",
                    latencyMs = 4L,
                ),
            ),
        )
        assertEquals(countAfterLogout, notifications.get())

        repository.removeListener(listener)
    }

    @Test
    fun analyzedCallTtlDefaultsToTenClampsBoundsIsolatesPerAccountAndPreservesAnalyzingAndProcessedKeys() {
        val currentNow = nowMs.get()
        val dayMs = CallScreeningRepository.MILLIS_PER_DAY

        assertEquals(
            CallScreeningSettingsEntity.DEFAULT_ANALYZED_HISTORY_TTL_DAYS,
            repository.getAnalyzedHistoryTtlDays(),
        )
        assertTrue(repository.setAnalyzedHistoryTtlDays(0))
        assertEquals(1, repository.getAnalyzedHistoryTtlDays())
        assertTrue(repository.setAnalyzedHistoryTtlDays(-10))
        assertEquals(1, repository.getAnalyzedHistoryTtlDays())
        assertTrue(repository.setAnalyzedHistoryTtlDays(99))
        assertEquals(30, repository.getAnalyzedHistoryTtlDays())

        assertTrue(repository.setAnalyzedHistoryTtlDays(10))

        val freshRec = sampleRecord("rec-fresh", currentNow - 3L * dayMs)
        val midRec = sampleRecord("rec-mid", currentNow - 7L * dayMs)
        val expiredRec = sampleRecord("rec-expired", currentNow - 12L * dayMs)
        val analyzingOldRec = sampleRecord(
            "rec-analyzing-old",
            currentNow - 20L * dayMs,
            status = AnalyzedCallRecord.STATUS_ANALYZING,
        )

        assertTrue(
            AnalyzedCallStore.admitForAnalysis(
                context,
                "user:1",
                freshRec.copy(status = AnalyzedCallRecord.STATUS_ANALYZING),
                "key-fresh",
                "att-fresh",
            ),
        )
        assertTrue(AnalyzedCallStore.completeIfOwned(context, "user:1", freshRec, "att-fresh"))
        assertTrue(
            AnalyzedCallStore.admitForAnalysis(
                context,
                "user:1",
                midRec.copy(status = AnalyzedCallRecord.STATUS_ANALYZING),
                "key-mid",
                "att-mid",
            ),
        )
        assertTrue(AnalyzedCallStore.completeIfOwned(context, "user:1", midRec, "att-mid"))
        assertTrue(
            AnalyzedCallStore.admitForAnalysis(
                context,
                "user:1",
                expiredRec.copy(status = AnalyzedCallRecord.STATUS_ANALYZING),
                "key-expired",
                "att-exp",
            ),
        )
        assertTrue(AnalyzedCallStore.completeIfOwned(context, "user:1", expiredRec, "att-exp"))
        assertTrue(
            AnalyzedCallStore.admitForAnalysis(
                context,
                "user:1",
                analyzingOldRec,
                "key-analyzing",
                "att-analyzing",
            ),
        )

        val afterDefaultTtl = AnalyzedCallStore.readAll(context)
        val idsAfterDefault = afterDefaultTtl.map { it["id"] }.toSet()
        assertEquals(setOf("rec-fresh", "rec-mid", "rec-analyzing-old"), idsAfterDefault)
        assertTrue("key-expired" in AnalyzedCallStore.loadProcessedKeys(context, "user:1"))

        assertTrue(repository.setAnalyzedHistoryTtlDays(5))
        val idsAfterLowerTtl = AnalyzedCallStore.readAll(context).map { it["id"] }.toSet()
        assertEquals(setOf("rec-fresh", "rec-analyzing-old"), idsAfterLowerTtl)
        assertTrue("key-mid" in AnalyzedCallStore.loadProcessedKeys(context, "user:1"))

        assertTrue(repository.setActiveAccount("user:2"))
        assertEquals(10, repository.getAnalyzedHistoryTtlDays())
        assertTrue(AnalyzedCallStore.readAll(context).isEmpty())
        assertTrue(AnalyzedCallStore.loadProcessedKeys(context, "user:2").isEmpty())
    }

    @Test
    fun analyzedCallStoreCapsAtSixtyPerAccount() {
        val base = nowMs.get()
        for (i in 1..65) {
            AnalyzedCallStore.upsert(context, "user:1", sampleRecord("rec-$i", base - (100 - i) * 1_000L))
        }
        val acc1 = AnalyzedCallStore.readAll(context)
        assertEquals(CallScreeningRepository.MAX_ANALYZED_CALLS, acc1.size)
        assertEquals("rec-65", acc1.first()["id"])
        assertEquals("rec-6", acc1.last()["id"])

        assertTrue(repository.setActiveAccount("user:2"))
        AnalyzedCallStore.upsert(context, "user:2", sampleRecord("acc2-rec", base))
        assertEquals(1, AnalyzedCallStore.readAll(context).size)

        assertTrue(repository.setActiveAccount("user:1"))
        assertEquals(CallScreeningRepository.MAX_ANALYZED_CALLS, AnalyzedCallStore.readAll(context).size)
    }

    @Test
    fun accountSwitchAbortsPreviousActiveAttemptsAndMarksAnalyzingFailedWhileSameAccountIsIdempotent() {
        val currentNow = nowMs.get()
        val analyzing = sampleRecord(
            id = "rec-in-flight",
            timestampMs = currentNow,
            status = AnalyzedCallRecord.STATUS_ANALYZING,
        )
        assertTrue(
            AnalyzedCallStore.admitForAnalysis(
                context = context,
                accountKey = "user:1",
                record = analyzing,
                processedKey = "key-in-flight",
                attemptId = "attempt-1",
            ),
        )
        assertTrue(AnalyzedCallStore.isAttemptOwned("user:1", "rec-in-flight", "attempt-1"))

        assertTrue(repository.setActiveAccount("user:1"))
        assertTrue(AnalyzedCallStore.isAttemptOwned("user:1", "rec-in-flight", "attempt-1"))
        assertEquals(
            AnalyzedCallRecord.STATUS_ANALYZING,
            AnalyzedCallStore.findById(context, "user:1", "rec-in-flight")?.status,
        )

        assertTrue(repository.setActiveAccount("user:2"))
        assertFalse(AnalyzedCallStore.isAttemptOwned("user:1", "rec-in-flight", "attempt-1"))
        assertFalse(
            AnalyzedCallStore.updateIfOwned(
                context,
                "user:1",
                analyzing.copy(uploadProgress = 0.87),
                "attempt-1",
            ),
        )
        assertFalse(
            AnalyzedCallStore.completeIfOwned(
                context,
                "user:1",
                analyzing.copy(status = AnalyzedCallRecord.STATUS_COMPLETED),
                "attempt-1",
            ),
        )
        assertTrue(AnalyzedCallStore.readAll(context).isEmpty())

        assertTrue(repository.setActiveAccount("user:1"))
        val failed = AnalyzedCallStore.findById(context, "user:1", "rec-in-flight")
        assertNotNull(failed)
        assertEquals(AnalyzedCallRecord.STATUS_FAILED, failed!!.status)
        assertEquals(AnalyzedCallStore.ACCOUNT_SWITCH_ABORT_MESSAGE, failed.errorMessage)
    }

    @Test
    fun legacyAnalyzedV3PrefsImportedAndClaimedOnceByFirstAuthenticatedAccount() {
        val freshDb = Room.inMemoryDatabaseBuilder(context, CallScreeningDatabase::class.java)
            .allowMainThreadQueries()
            .build()
        try {
            val currentNow = nowMs.get()
            val legacyRecord = sampleRecord("legacy-rec-1", currentNow - 2 * CallScreeningRepository.MILLIS_PER_DAY)
            context.getSharedPreferences(isolatedAnalyzedV3Prefs, Context.MODE_PRIVATE)
                .edit()
                .putString("records", JSONArray().put(legacyRecord.toJson()).toString())
                .putStringSet("processed_keys", setOf("legacy-key-1"))
                .putBoolean("migrated_from_v2", true)
                .commit()

            val freshRepo = CallScreeningRepository(
                context = context,
                database = freshDb,
                legacyPrefsName = isolatedLegacyPrefs,
                legacyAnalyzedPrefsName = isolatedAnalyzedV3Prefs,
                legacyAnalyzedV2PrefsName = isolatedAnalyzedV2Prefs,
                clock = { currentNow },
            )
            AnalyzedCallStore.setRepositoryForTesting(freshRepo)

            assertTrue(AnalyzedCallStore.readAll(context).isEmpty())

            assertTrue(freshRepo.setActiveAccount("user:10"))
            val claimed = AnalyzedCallStore.readAll(context)
            assertEquals(1, claimed.size)
            assertEquals("legacy-rec-1", claimed.single()["id"])
            assertEquals(setOf("legacy-key-1"), AnalyzedCallStore.loadProcessedKeys(context, "user:10"))

            assertTrue(freshRepo.setActiveAccount("user:20"))
            assertTrue(AnalyzedCallStore.readAll(context).isEmpty())
            assertTrue(AnalyzedCallStore.loadProcessedKeys(context, "user:20").isEmpty())
        } finally {
            AnalyzedCallStore.setRepositoryForTesting(repository)
            freshDb.close()
        }
    }

    @Test
    fun legacyAnalyzedV2FallbackImportsWhenV3IsAbsent() {
        val freshDb = Room.inMemoryDatabaseBuilder(context, CallScreeningDatabase::class.java)
            .allowMainThreadQueries()
            .build()
        try {
            val currentNow = nowMs.get()
            val v2Entry = JSONObject().apply {
                put("timestampMs", currentNow - CallScreeningRepository.MILLIS_PER_DAY)
                put("durationSec", 15L)
                put("filename", "old_call.m4a")
                put("callNumber", "0947979716")
                put("verdict", "SCAM_RISK")
                put("summary", "Legacy summary")
            }
            context.getSharedPreferences(isolatedAnalyzedV2Prefs, Context.MODE_PRIVATE)
                .edit()
                .putString("transcripts", JSONArray().put(v2Entry).toString())
                .putStringSet("processed_keys", setOf("v2-key-1"))
                .commit()

            val freshRepo = CallScreeningRepository(
                context = context,
                database = freshDb,
                legacyPrefsName = isolatedLegacyPrefs,
                legacyAnalyzedPrefsName = isolatedAnalyzedV3Prefs,
                legacyAnalyzedV2PrefsName = isolatedAnalyzedV2Prefs,
                clock = { currentNow },
            )
            AnalyzedCallStore.setRepositoryForTesting(freshRepo)

            assertTrue(freshRepo.setActiveAccount("user:30"))
            val claimed = AnalyzedCallStore.readAll(context)
            assertEquals(1, claimed.size)
            assertEquals("old_call.m4a", claimed.single()["filename"])
            assertEquals(setOf("v2-key-1"), AnalyzedCallStore.loadProcessedKeys(context, "user:30"))
        } finally {
            AnalyzedCallStore.setRepositoryForTesting(repository)
            freshDb.close()
        }
    }

    @Test
    fun concurrentSetActiveAccountAndAnalyzedCallOperationsNeverDeadlock() {
        val iterations = 150
        val startGate = CountDownLatch(1)
        val doneGate = CountDownLatch(2)
        val failure = AtomicReference<Throwable?>(null)
        val pool = Executors.newFixedThreadPool(2) { runnable ->
            Thread(runnable, "repo-deadlock-test").apply { isDaemon = true }
        }
        try {
            pool.submit {
                try {
                    startGate.await(5, TimeUnit.SECONDS)
                    for (i in 0 until iterations) {
                        val nextAccount = if (i % 2 == 0) "user:1" else "user:2"
                        repository.setActiveAccount(nextAccount)
                    }
                } catch (error: Throwable) {
                    failure.compareAndSet(null, error)
                } finally {
                    doneGate.countDown()
                }
            }
            pool.submit {
                try {
                    startGate.await(5, TimeUnit.SECONDS)
                    for (i in 0 until iterations) {
                        val account = if (i % 2 == 0) "user:1" else "user:2"
                        val id = "concurrent-rec-$i"
                        val record = sampleRecord(
                            id = id,
                            timestampMs = nowMs.get() + i,
                            status = AnalyzedCallRecord.STATUS_ANALYZING,
                        )
                        val admitted = AnalyzedCallStore.admitForAnalysis(
                            context = context,
                            accountKey = account,
                            record = record,
                            processedKey = "pk-$id",
                            attemptId = "attempt-$i",
                        )
                        if (admitted) {
                            AnalyzedCallStore.updateIfOwned(
                                context = context,
                                accountKey = account,
                                attemptId = "attempt-$i",
                                record = record.copy(uploadProgress = 0.52),
                            )
                            AnalyzedCallStore.completeIfOwned(
                                context = context,
                                accountKey = account,
                                attemptId = "attempt-$i",
                                record = record.copy(
                                    status = AnalyzedCallRecord.STATUS_COMPLETED,
                                    uploadProgress = 1.0,
                                ),
                            )
                        }
                        AnalyzedCallStore.readAll(context, account)
                    }
                } catch (error: Throwable) {
                    failure.compareAndSet(null, error)
                } finally {
                    doneGate.countDown()
                }
            }
            startGate.countDown()
            val finished = doneGate.await(8, TimeUnit.SECONDS)
            if (!finished) {
                skipTearDownOnDeadlock = true
            }
            assertTrue("Deadlock detected between setActiveAccount and AnalyzedCallStore", finished)
            assertNull("Unexpected failure: ${failure.get()}", failure.get())
        } finally {
            pool.shutdownNow()
        }
    }

    @Test
    fun evaluateOutgoingCallBlocksBlacklistedNumbersAndRespectsAccountAndEnabledState() {
        assertTrue(repository.setActiveAccount(null))
        val noAccountDecision = repository.evaluateOutgoingCall("+84901234567")
        assertTrue(noAccountDecision is CallScreenDecision.Allow)
        assertEquals(CallScreeningRepository.REASON_NO_ACTIVE_ACCOUNT, noAccountDecision.reason)

        assertTrue(repository.setActiveAccount("user:outgoing"))
        assertEquals(true, repository.setNumberBlocked("0901234567", blocked = true))

        val (accountKey, blockedDecision) = repository.evaluateOutgoingCallWithAccount("+84 901 234 567")
        assertEquals("user:outgoing", accountKey)
        assertTrue(blockedDecision is CallScreenDecision.Block)
        assertEquals("0901234567", blockedDecision.normalizedNumber)
        assertEquals("outgoing_blacklist_exact_match", blockedDecision.reason)

        val cleanDecision = repository.evaluateOutgoingCall("0988777666")
        assertTrue(cleanDecision is CallScreenDecision.Allow)
        assertEquals("clean_number", cleanDecision.reason)

        assertTrue(repository.saveConfig(enabled = false, blacklist = listOf("0901234567")))
        val disabledDecision = repository.evaluateOutgoingCall("0901234567")
        assertTrue(disabledDecision is CallScreenDecision.Allow)
        assertEquals("screening_disabled", disabledDecision.reason)
    }

    @Test
    fun ttlPruningNotifiesExactDeletedCountAndConfiguredDays() {
        val prunedEvents = mutableListOf<Pair<Int, Int>>()
        val notifyingRepo = CallScreeningRepository(
            context = context,
            database = database,
            legacyPrefsName = isolatedLegacyPrefs,
            legacyAnalyzedPrefsName = isolatedAnalyzedV3Prefs,
            legacyAnalyzedV2PrefsName = isolatedAnalyzedV2Prefs,
            clock = { nowMs.get() },
            onExpiredAnalyzedCallsPruned = { count, days -> prunedEvents.add(count to days) },
        )
        assertTrue(notifyingRepo.setActiveAccount("user:ttl-notify"))
        val oldTs = nowMs.get() - 8L * 86_400_000L
        notifyingRepo.upsertAnalyzedCall(
            "user:ttl-notify",
            AnalyzedCallRecord(
                id = "old-1",
                callNumber = "0901111111",
                direction = "INCOMING",
                answeredAtMs = oldTs,
                endedAtMs = oldTs + 10_000L,
                durationSec = 10,
                filename = "old1.m4a",
                audioUri = "",
                status = AnalyzedCallRecord.STATUS_COMPLETED,
                verdict = "LOW_RISK",
                riskScore = 0.1,
                tierExecuted = 1,
                scamType = "",
                summary = "ok",
                transcript = "",
                evidence = emptyList(),
                sttLatencyMs = 0.0,
                aiLatencyMs = 0.0,
                errorMessage = "",
                updatedAtMs = oldTs,
            ),
        )
        notifyingRepo.upsertAnalyzedCall(
            "user:ttl-notify",
            AnalyzedCallRecord(
                id = "old-2",
                callNumber = "0902222222",
                direction = "INCOMING",
                answeredAtMs = oldTs,
                endedAtMs = oldTs + 10_000L,
                durationSec = 10,
                filename = "old2.m4a",
                audioUri = "",
                status = AnalyzedCallRecord.STATUS_COMPLETED,
                verdict = "LOW_RISK",
                riskScore = 0.1,
                tierExecuted = 1,
                scamType = "",
                summary = "ok",
                transcript = "",
                evidence = emptyList(),
                sttLatencyMs = 0.0,
                aiLatencyMs = 0.0,
                errorMessage = "",
                updatedAtMs = oldTs,
            ),
        )

        assertTrue(notifyingRepo.setAnalyzedHistoryTtlDays(5, "user:ttl-notify"))
        assertEquals(listOf(2 to 5), prunedEvents)

        // Second prune with no expired rows should not notify again
        assertTrue(notifyingRepo.readAnalyzedCalls("user:ttl-notify").isEmpty())
        assertEquals(listOf(2 to 5), prunedEvents)
    }

    @Test
    fun setNumbersBlockedAppliesBatchAtomicallyNotifiesOnceAndDeduplicatesVariants() {
        val notifications = AtomicInteger(0)
        val observedBlacklists = ArrayList<List<String>>()
        val listener: () -> Unit = {
            notifications.incrementAndGet()
            assertFalse(database.inTransaction())
            observedBlacklists.add(repository.loadConfig().blacklist)
        }
        repository.addListener(listener)

        val blocked = repository.setNumbersBlocked(
            rawNumbers = listOf(
                "+84 912 345 678",
                "0912345678",
                "1900 1234",
                "   ",
                "Unknown",
                "0988777666",
            ),
            blocked = true,
        )

        assertEquals(listOf("0912345678", "19001234", "0988777666"), blocked)
        assertEquals(1, notifications.get())
        assertEquals(
            setOf("0912345678", "19001234", "0988777666"),
            observedBlacklists.single().toSet(),
        )
        assertTrue(repository.loadConfig().enabled)

        val unblocked = repository.setNumbersBlocked(
            rawNumbers = listOf("0084912345678", "0988-777-666"),
            blocked = false,
        )
        assertEquals(listOf("0912345678", "0988777666"), unblocked)
        assertEquals(2, notifications.get())
        assertEquals(listOf("19001234"), repository.loadConfig().blacklist)

        assertTrue(repository.setNumbersBlocked(listOf("   ", "Unknown"), blocked = true).isEmpty())
        assertEquals(2, notifications.get())

        assertTrue(repository.setActiveAccount(null))
        val countBeforeLogoutWrite = notifications.get()
        assertTrue(repository.setNumbersBlocked(listOf("0911222333"), blocked = true).isEmpty())
        assertEquals(countBeforeLogoutWrite, notifications.get())

        repository.removeListener(listener)
    }

    @Test
    fun deleteBlockedLogsForNumberRespectsRecordIdsAndTimestampCutoff() {
        assertTrue(
            repository.appendLog(
                CallLogEntry(
                    timestampMs = 1_700_000_001_000L,
                    rawNumber = "0947979716",
                    normalizedNumber = "0947979716",
                    action = CallScreeningRepository.ACTION_BLOCKED,
                    reason = "blacklist_exact_match",
                    latencyMs = 5L,
                ),
            ),
        )
        assertTrue(
            repository.appendLog(
                CallLogEntry(
                    timestampMs = 1_700_000_002_000L,
                    rawNumber = "0947979716",
                    normalizedNumber = "0947979716",
                    action = CallScreeningRepository.ACTION_BLOCKED,
                    reason = "blacklist_exact_match",
                    latencyMs = 5L,
                ),
            ),
        )
        assertTrue(
            repository.appendLog(
                CallLogEntry(
                    timestampMs = 1_700_000_003_000L,
                    rawNumber = "0947979716",
                    normalizedNumber = "0947979716",
                    action = CallScreeningRepository.ACTION_BLOCKED,
                    reason = "blacklist_exact_match",
                    latencyMs = 5L,
                ),
            ),
        )

        val initialLogs = repository.readBlockedLogs()
        assertEquals(3, initialLogs.size)
        val oldestTwoIds = initialLogs
            .filter { (it["timestampMs"] as Long) <= 1_700_000_002_000L }
            .map { (it["id"] as Long) }
        assertEquals(2, oldestTwoIds.size)

        assertTrue(
            repository.deleteBlockedLogsForNumber(
                rawNumber = "0947979716",
                recordIds = oldestTwoIds,
            ),
        )
        val afterIdDelete = repository.readBlockedLogs()
        assertEquals(1, afterIdDelete.size)
        assertEquals(1_700_000_003_000L, afterIdDelete.single()["timestampMs"])

        assertTrue(
            repository.appendLog(
                CallLogEntry(
                    timestampMs = 1_700_000_004_000L,
                    rawNumber = "0947979716",
                    normalizedNumber = "0947979716",
                    action = CallScreeningRepository.ACTION_BLOCKED,
                    reason = "blacklist_exact_match",
                    latencyMs = 5L,
                ),
            ),
        )
        assertTrue(
            repository.deleteBlockedLogsForNumber(
                rawNumber = "0947979716",
                maxTimestampMs = 1_700_000_003_000L,
            ),
        )
        val afterCutoffDelete = repository.readBlockedLogs()
        assertEquals(1, afterCutoffDelete.size)
        assertEquals(1_700_000_004_000L, afterCutoffDelete.single()["timestampMs"])
    }

    @Test
    fun autoBlockOnScamPersistsPerAccountAndSurvivesOtherSettingsMutations() {
        assertFalse(repository.isAutoBlockOnScamEnabled())
        assertTrue(repository.setAutoBlockOnScam(true))
        assertTrue(repository.isAutoBlockOnScamEnabled())

        // Other mutations MUST preserve autoBlockOnScam
        assertEquals(true, repository.setNumberBlocked("+84 947 979 716", blocked = true))
        assertTrue(repository.isAutoBlockOnScamEnabled())
        assertTrue(repository.isNumberBlocked("0947979716"))
        assertTrue(repository.isNumberBlocked("0084947979716"))

        assertEquals(listOf("0911222333"), repository.setNumbersBlocked(listOf("0911222333"), blocked = true))
        assertTrue(repository.isAutoBlockOnScamEnabled())

        assertTrue(repository.setAnalyzedHistoryTtlDays(14))
        assertTrue(repository.isAutoBlockOnScamEnabled())
        assertEquals(14, repository.getAnalyzedHistoryTtlDays())

        assertTrue(repository.saveConfig(enabled = false, blacklist = listOf("0947979716")))
        assertTrue(repository.isAutoBlockOnScamEnabled())
        assertFalse(repository.loadConfig().enabled)

        // Account isolation & logged-out default
        assertTrue(repository.setActiveAccount("user:2"))
        assertFalse(repository.isAutoBlockOnScamEnabled())
        assertFalse(repository.isNumberBlocked("0947979716"))

        assertTrue(repository.setActiveAccount(null))
        assertFalse(repository.isAutoBlockOnScamEnabled())
        assertFalse(repository.setAutoBlockOnScam(true))

        assertTrue(repository.setActiveAccount("user:1"))
        assertTrue(repository.isAutoBlockOnScamEnabled())
    }

    @Test
    fun postCallCompletionAutoBlocksScamWhenEnabledAndAddsActionWhenDisabled() {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.cancelAll()
        ScamShieldNotificationPublisher.resetForTesting()

        // 1. Disabled -> does not auto-block, notification includes "Chặn số" action
        assertFalse(repository.isAutoBlockOnScamEnabled())
        val firstScam = sampleRecord("call-scam-1", nowMs.get(), callNumber = "+84988111222")
        PostCallAnalysisClient.handleCompletedCallNotificationAndAutoBlock(
            appContext = context,
            accountKey = "user:1",
            completed = firstScam,
            repository = repository,
        )
        assertFalse(repository.isNumberBlocked("0988111222"))
        val manualNotif = manager.activeNotifications.single { it.tag == "post_call:call-scam-1" }.notification
        assertEquals(listOf("Chặn số"), manualNotif.actions?.map { it.title.toString() }.orEmpty())
        assertEquals(
            "Đã phân tích xong cuộc gọi. Phát hiện nguy cơ lừa đảo. Chạm để xem chi tiết.",
            manualNotif.extras.getCharSequence(Notification.EXTRA_TEXT)?.toString(),
        )

        // 2. Enabled -> auto-blocks number, enables screening, updates body, omits "Chặn số" action
        assertTrue(repository.saveConfig(enabled = false, blacklist = emptyList()))
        assertTrue(repository.setAutoBlockOnScam(true))
        val secondScam = sampleRecord("call-scam-2", nowMs.get() + 1_000L, callNumber = "+84988333444")
        PostCallAnalysisClient.handleCompletedCallNotificationAndAutoBlock(
            appContext = context,
            accountKey = "user:1",
            completed = secondScam,
            repository = repository,
            readinessProvider = { CallBlockReadiness.READY },
        )
        assertTrue(repository.isNumberBlocked("0988333444"))
        assertTrue(repository.loadConfig().enabled)
        val autoNotif = manager.activeNotifications.single { it.tag == "post_call:call-scam-2" }.notification
        assertTrue(autoNotif.actions.isNullOrEmpty())
        assertEquals(
            "Đã tự động chặn số này trong ScamShield. Chạm để xem chi tiết.",
            autoNotif.extras.getCharSequence(Notification.EXTRA_TEXT)?.toString(),
        )

        // 2b. Enabled with missing role or contacts permission -> honest notification copy
        val thirdScam = sampleRecord("call-scam-3", nowMs.get() + 1_500L, callNumber = "+84988444555")
        PostCallAnalysisClient.handleCompletedCallNotificationAndAutoBlock(
            appContext = context,
            accountKey = "user:1",
            completed = thirdScam,
            repository = repository,
            readinessProvider = { CallBlockReadiness.MISSING_SCREENING_ROLE },
        )
        assertTrue(repository.isNumberBlocked("0988444555"))
        val missingRoleNotif = manager.activeNotifications.single { it.tag == "post_call:call-scam-3" }.notification
        assertTrue(missingRoleNotif.actions.isNullOrEmpty())
        assertEquals(
            "Đã thêm vào danh sách chặn. Mở ScamShield để bật quyền Chặn cuộc gọi.",
            missingRoleNotif.extras.getCharSequence(Notification.EXTRA_TEXT)?.toString(),
        )

        val fourthScam = sampleRecord("call-scam-4", nowMs.get() + 1_800L, callNumber = "+84988555666")
        PostCallAnalysisClient.handleCompletedCallNotificationAndAutoBlock(
            appContext = context,
            accountKey = "user:1",
            completed = fourthScam,
            repository = repository,
            readinessProvider = { CallBlockReadiness.MISSING_CONTACTS_PERMISSION },
        )
        assertTrue(repository.isNumberBlocked("0988555666"))
        val missingContactsNotif = manager.activeNotifications.single { it.tag == "post_call:call-scam-4" }.notification
        assertTrue(missingContactsNotif.actions.isNullOrEmpty())
        assertEquals(
            "Đã thêm vào danh sách chặn. Cấp quyền Danh bạ trong ScamShield để chặn cả số đã lưu.",
            missingContactsNotif.extras.getCharSequence(Notification.EXTRA_TEXT)?.toString(),
        )

        // 3. Enabled + SAFE verdict -> never auto-blocks, no action
        val safeCall = sampleRecord("call-safe-1", nowMs.get() + 2_000L, callNumber = "0977555666")
            .copy(verdict = "LOW_RISK")
        PostCallAnalysisClient.handleCompletedCallNotificationAndAutoBlock(
            appContext = context,
            accountKey = "user:1",
            completed = safeCall,
            repository = repository,
        )
        assertFalse(repository.isNumberBlocked("0977555666"))
        val safeNotif = manager.activeNotifications.single { it.tag == "post_call:call-safe-1" }.notification
        assertTrue(safeNotif.actions.isNullOrEmpty())
    }
}
