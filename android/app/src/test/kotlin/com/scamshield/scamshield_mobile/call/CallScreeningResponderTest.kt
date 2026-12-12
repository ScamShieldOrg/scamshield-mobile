package com.scamshield.scamshield_mobile.call

import android.content.Context
import android.database.sqlite.SQLiteException
import androidx.room.Room
import androidx.test.core.app.ApplicationProvider
import com.scamshield.scamshield_mobile.call.db.CallScreeningDatabase
import com.scamshield.scamshield_mobile.call.db.CallScreeningMigrations
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.io.File
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class CallScreeningResponderTest {
    private lateinit var context: Context
    private lateinit var database: CallScreeningDatabase
    private lateinit var executor: ExecutorService
    private lateinit var scheduler: ScheduledExecutorService
    private val legacyPrefsName = "test_responder_cold_start_legacy_prefs"
    private val analyzedV3Prefs = "test_responder_analyzed_v3"
    private val analyzedV2Prefs = "test_responder_analyzed_v2"

    @Before
    fun setUp() {
        context = ApplicationProvider.getApplicationContext()
        clearPrefs()
        database = Room.inMemoryDatabaseBuilder(context, CallScreeningDatabase::class.java)
            .allowMainThreadQueries()
            .build()
        executor = Executors.newFixedThreadPool(2)
        scheduler = Executors.newSingleThreadScheduledExecutor()
    }

    @After
    fun tearDown() {
        executor.shutdownNow()
        scheduler.shutdownNow()
        database.close()
        clearPrefs()
    }

    private fun clearPrefs() {
        context.getSharedPreferences(legacyPrefsName, Context.MODE_PRIVATE).edit().clear().commit()
        context.getSharedPreferences(analyzedV3Prefs, Context.MODE_PRIVATE).edit().clear().commit()
        context.getSharedPreferences(analyzedV2Prefs, Context.MODE_PRIVATE).edit().clear().commit()
    }

    private fun newRepository(db: CallScreeningDatabase = database): CallScreeningRepository {
        return CallScreeningRepository(
            context = context,
            database = db,
            legacyPrefsName = legacyPrefsName,
            legacyAnalyzedPrefsName = analyzedV3Prefs,
            legacyAnalyzedV2PrefsName = analyzedV2Prefs,
        )
    }

    @Test
    fun normalBlockAndAllowRespondOnceLogAndNotifyOnlyOnBlock() {
        val repository = newRepository()
        assertTrue(repository.setActiveAccount("user:1"))
        assertEquals(true, repository.setNumberBlocked("+84947979716", blocked = true))

        val blockRespondLatch = CountDownLatch(1)
        val blockNotifyLatch = CountDownLatch(1)
        val blockLogLatch = CountDownLatch(1)
        val blockDecisions = CopyOnWriteArrayList<CallScreenDecision>()
        val notifiedNumbers = CopyOnWriteArrayList<String>()

        val blockResponder = CallScreeningResponder(
            timeoutMs = 1_500L,
            evaluate = { repository.evaluateIncomingCall(it) },
            respond = { decision ->
                blockDecisions.add(decision)
                blockRespondLatch.countDown()
            },
            appendLog = { entry ->
                repository.appendLog(entry)
                blockLogLatch.countDown()
            },
            notifyBlocked = { number ->
                notifiedNumbers.add(number)
                blockNotifyLatch.countDown()
            },
            executor = executor,
            scheduler = scheduler,
            nowMs = { 1_700_000_100_000L },
            elapsedMs = System::currentTimeMillis,
        )

        blockResponder.screenIncomingCall("tel:+84947979716;phone-context=+84")
        assertTrue(blockRespondLatch.await(2, TimeUnit.SECONDS))
        assertTrue(blockLogLatch.await(2, TimeUnit.SECONDS))
        assertTrue(blockNotifyLatch.await(2, TimeUnit.SECONDS))
        assertEquals(1, blockDecisions.size)
        assertEquals(CallScreenDecision.Block("0947979716", "blacklist_exact_match"), blockDecisions.single())
        assertEquals(listOf("0947979716"), notifiedNumbers)

        val allowRespondLatch = CountDownLatch(1)
        val allowLogLatch = CountDownLatch(1)
        val allowDecisions = CopyOnWriteArrayList<CallScreenDecision>()
        val allowNotifications = AtomicInteger(0)

        val allowResponder = CallScreeningResponder(
            timeoutMs = 1_500L,
            evaluate = { repository.evaluateIncomingCall(it) },
            respond = { decision ->
                allowDecisions.add(decision)
                allowRespondLatch.countDown()
            },
            appendLog = { entry ->
                repository.appendLog(entry)
                allowLogLatch.countDown()
            },
            notifyBlocked = { allowNotifications.incrementAndGet() },
            executor = executor,
            scheduler = scheduler,
            nowMs = { 1_700_000_200_000L },
            elapsedMs = System::currentTimeMillis,
        )

        allowResponder.screenIncomingCall("0912345678")
        assertTrue(allowRespondLatch.await(2, TimeUnit.SECONDS))
        assertTrue(allowLogLatch.await(2, TimeUnit.SECONDS))
        assertEquals(1, allowDecisions.size)
        assertEquals(CallScreenDecision.Allow("0912345678", "clean_number"), allowDecisions.single())
        assertEquals(0, allowNotifications.get())

        val logs = repository.readLogs()
        assertEquals(2, logs.size)
        assertEquals("ALLOWED", logs[0]["action"])
        assertEquals("BLOCKED", logs[1]["action"])
    }

    @Test
    fun noActiveAccountRespondsAllowOnceAndNeverCallsAppendLog() {
        val repository = newRepository()
        val respondLatch = CountDownLatch(1)
        val decisions = CopyOnWriteArrayList<CallScreenDecision>()
        val logCalls = AtomicInteger(0)
        val notifyCalls = AtomicInteger(0)

        val responder = CallScreeningResponder(
            timeoutMs = 1_500L,
            evaluate = { repository.evaluateIncomingCall(it) },
            respond = { decision ->
                decisions.add(decision)
                respondLatch.countDown()
            },
            appendLog = { logCalls.incrementAndGet() },
            notifyBlocked = { notifyCalls.incrementAndGet() },
            executor = executor,
            scheduler = scheduler,
            elapsedMs = System::currentTimeMillis,
        )

        responder.screenIncomingCall("+84947979716")
        assertTrue(respondLatch.await(2, TimeUnit.SECONDS))

        val drainLatch = CountDownLatch(1)
        executor.execute { drainLatch.countDown() }
        assertTrue(drainLatch.await(1, TimeUnit.SECONDS))

        assertEquals(
            listOf(CallScreenDecision.Allow("0947979716", CallScreeningRepository.REASON_NO_ACTIVE_ACCOUNT)),
            decisions,
        )
        assertEquals(0, logCalls.get())
        assertEquals(0, notifyCalls.get())
    }

    @Test
    fun coldStartWithPersistedActiveAccountBlocksMatchingCallWithoutFlutter() {
        context.getSharedPreferences(legacyPrefsName, Context.MODE_PRIVATE)
            .edit()
            .putBoolean(LegacyCallScreeningImporter.KEY_ENABLED, true)
            .putString(LegacyCallScreeningImporter.KEY_BLACKLIST, "+84999888777")
            .commit()

        val initialRepo = newRepository()
        assertTrue(initialRepo.setActiveAccount("user:1"))

        val freshRepo = newRepository()
        val respondLatch = CountDownLatch(1)
        val decisions = CopyOnWriteArrayList<CallScreenDecision>()

        val responder = CallScreeningResponder(
            timeoutMs = 1_500L,
            evaluate = { freshRepo.evaluateIncomingCall(it) },
            respond = { decision ->
                decisions.add(decision)
                respondLatch.countDown()
            },
            appendLog = { freshRepo.appendLog(it) },
            notifyBlocked = {},
            executor = executor,
            scheduler = scheduler,
            elapsedMs = System::currentTimeMillis,
        )

        responder.screenIncomingCall("0084999888777")
        assertTrue(respondLatch.await(2, TimeUnit.SECONDS))
        assertEquals(1, decisions.size)
        assertEquals(CallScreenDecision.Block("0999888777", "blacklist_exact_match"), decisions.single())
    }

    @Test
    fun slowEvaluatorFailsOpenBeforeDeadlineAndNeverRespondsTwice() {
        val evalEnteredLatch = CountDownLatch(1)
        val releaseEvalLatch = CountDownLatch(1)
        val respondLatch = CountDownLatch(1)
        val slowEvalFinishedLatch = CountDownLatch(1)
        val respondCount = AtomicInteger(0)
        val decisions = CopyOnWriteArrayList<CallScreenDecision>()
        val startedMs = System.currentTimeMillis()
        var responseElapsedMs = -1L

        val responder = CallScreeningResponder(
            timeoutMs = 80L,
            evaluate = { raw ->
                evalEnteredLatch.countDown()
                var released = false
                while (!released) {
                    try {
                        released = releaseEvalLatch.await(2, TimeUnit.SECONDS)
                        if (!released) break
                    } catch (_: InterruptedException) {
                    }
                }
                slowEvalFinishedLatch.countDown()
                CallScreenDecision.Block(CallNumberMatcher.normalize(raw), "blacklist_exact_match")
            },
            respond = { decision ->
                responseElapsedMs = System.currentTimeMillis() - startedMs
                respondCount.incrementAndGet()
                decisions.add(decision)
                respondLatch.countDown()
            },
            appendLog = {},
            notifyBlocked = {},
            executor = executor,
            scheduler = scheduler,
            elapsedMs = System::currentTimeMillis,
        )

        responder.screenIncomingCall("+84947979716")
        assertTrue(evalEnteredLatch.await(1, TimeUnit.SECONDS))
        assertTrue(respondLatch.await(1, TimeUnit.SECONDS))
        assertTrue("Expected timeout response promptly, got ${responseElapsedMs}ms", responseElapsedMs < 500L)

        releaseEvalLatch.countDown()
        assertTrue(slowEvalFinishedLatch.await(2, TimeUnit.SECONDS))

        val drainLatch = CountDownLatch(1)
        executor.execute { drainLatch.countDown() }
        assertTrue(drainLatch.await(1, TimeUnit.SECONDS))

        assertEquals(1, respondCount.get())
        assertEquals(listOf(CallScreenDecision.Allow("0947979716", "db_timeout")), decisions)
    }

    @Test
    fun failingDatabaseRespondsAllowDbErrorExactlyOnce() {
        val respondLatch = CountDownLatch(1)
        val respondCount = AtomicInteger(0)
        val decisions = CopyOnWriteArrayList<CallScreenDecision>()

        val responder = CallScreeningResponder(
            timeoutMs = 1_500L,
            evaluate = { throw SQLiteException("corrupt db") },
            respond = { decision ->
                respondCount.incrementAndGet()
                decisions.add(decision)
                respondLatch.countDown()
            },
            appendLog = {},
            notifyBlocked = {},
            executor = executor,
            scheduler = scheduler,
            elapsedMs = System::currentTimeMillis,
        )

        responder.screenIncomingCall("+84912345678")
        assertTrue(respondLatch.await(2, TimeUnit.SECONDS))
        assertEquals(1, respondCount.get())
        assertEquals(listOf(CallScreenDecision.Allow("0912345678", "db_error")), decisions)
    }

    @Test
    fun failingLogWriteDoesNotBreakResponseOrBlockedNotification() {
        val respondLatch = CountDownLatch(1)
        val notifyLatch = CountDownLatch(1)
        val decisions = CopyOnWriteArrayList<CallScreenDecision>()
        val notified = CopyOnWriteArrayList<String>()

        val responder = CallScreeningResponder(
            timeoutMs = 1_500L,
            evaluate = { raw -> CallScreenDecision.Block(CallNumberMatcher.normalize(raw), "blacklist_exact_match") },
            respond = { decision ->
                decisions.add(decision)
                respondLatch.countDown()
            },
            appendLog = { throw RuntimeException("disk full") },
            notifyBlocked = { number ->
                notified.add(number)
                notifyLatch.countDown()
            },
            executor = executor,
            scheduler = scheduler,
            elapsedMs = System::currentTimeMillis,
        )

        responder.screenIncomingCall("+84947979716")
        assertTrue(respondLatch.await(2, TimeUnit.SECONDS))
        assertTrue(notifyLatch.await(2, TimeUnit.SECONDS))
        assertEquals(listOf(CallScreenDecision.Block("0947979716", "blacklist_exact_match")), decisions)
        assertEquals(listOf("0947979716"), notified)
    }

    @Test
    fun databaseRejectsMainThreadQueriesAndDestructiveFallbackWithValidExportedSchema() {
        val schemaCandidates = listOf(
            File("schemas/com.scamshield.scamshield_mobile.call.db.CallScreeningDatabase/2.json"),
            File("app/schemas/com.scamshield.scamshield_mobile.call.db.CallScreeningDatabase/2.json"),
        )
        val schemaFile = schemaCandidates.firstOrNull { it.isFile && it.length() > 0L }
        assertNotNull("Expected exported schema 2.json", schemaFile)
        val schemaDb = JSONObject(schemaFile!!.readText()).getJSONObject("database")
        assertEquals(2, schemaDb.getInt("version"))
        val entities = schemaDb.getJSONArray("entities")
        val tableNames = (0 until entities.length()).map { entities.getJSONObject(it).getString("tableName") }.toSet()
        assertEquals(
            setOf(
                "device_call_screening_state",
                "blocked_numbers",
                "call_screening_settings",
                "call_screening_logs",
                "analyzed_calls",
                "analyzed_call_processed_keys",
            ),
            tableNames,
        )

        val strictDb = Room.inMemoryDatabaseBuilder(context, CallScreeningDatabase::class.java)
            .addMigrations(*CallScreeningMigrations.ALL)
            .build()
        try {
            assertThrows(IllegalStateException::class.java) {
                strictDb.callScreeningDao().getAllBlockedNumbers("user:1")
            }
        } finally {
            strictDb.close()
        }

        val testDbName = "test_non_destructive_check.db"
        context.deleteDatabase(testDbName)
        val seededDb = Room.databaseBuilder(context, CallScreeningDatabase::class.java, testDbName)
            .addMigrations(*CallScreeningMigrations.ALL)
            .allowMainThreadQueries()
            .build()
        try {
            val repo = newRepository(seededDb)
            assertTrue(repo.setActiveAccount("user:1"))
            assertEquals(true, repo.setNumberBlocked("0947979716", blocked = true))
            seededDb.openHelper.writableDatabase.execSQL("PRAGMA user_version = 3;")
        } finally {
            seededDb.close()
        }

        val reopenedWithoutDestructiveFallback = Room.databaseBuilder(context, CallScreeningDatabase::class.java, testDbName)
            .addMigrations(*CallScreeningMigrations.ALL)
            .allowMainThreadQueries()
            .build()
        try {
            assertThrows(IllegalStateException::class.java) {
                reopenedWithoutDestructiveFallback.callScreeningDao().getAllBlockedNumbers("user:1")
            }
        } finally {
            reopenedWithoutDestructiveFallback.close()
            context.deleteDatabase(testDbName)
        }
    }
}
