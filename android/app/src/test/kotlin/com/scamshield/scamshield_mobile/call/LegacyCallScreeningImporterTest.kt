package com.scamshield.scamshield_mobile.call

import android.content.Context
import android.database.sqlite.SQLiteException
import androidx.room.Room
import androidx.test.core.app.ApplicationProvider
import com.scamshield.scamshield_mobile.call.db.CallScreeningDatabase
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class LegacyCallScreeningImporterTest {
    private lateinit var context: Context
    private lateinit var database: CallScreeningDatabase
    private val prefsName = "test_legacy_call_screening_prefs"
    private val analyzedV3Prefs = "test_legacy_importer_analyzed_v3"
    private val analyzedV2Prefs = "test_legacy_importer_analyzed_v2"
    private val unassigned = CallScreeningDatabase.UNASSIGNED_ACCOUNT_KEY

    @Before
    fun setUp() {
        context = ApplicationProvider.getApplicationContext()
        clearPrefs()
        database = Room.inMemoryDatabaseBuilder(context, CallScreeningDatabase::class.java)
            .allowMainThreadQueries()
            .build()
    }

    @After
    fun tearDown() {
        database.close()
        clearPrefs()
    }

    private fun clearPrefs() {
        context.getSharedPreferences(prefsName, Context.MODE_PRIVATE).edit().clear().commit()
        context.getSharedPreferences(analyzedV3Prefs, Context.MODE_PRIVATE).edit().clear().commit()
        context.getSharedPreferences(analyzedV2Prefs, Context.MODE_PRIVATE).edit().clear().commit()
    }

    @Test
    fun importsLegacyNumbersDisabledFlagAndCapsLogsAtFiftyUnderUnassigned() {
        val logsJson = JSONArray()
        logsJson.put("corrupt-string-entry")
        logsJson.put(42)
        for (i in 65 downTo 1) {
            logsJson.put(
                JSONObject().apply {
                    put("timestampMs", 1_700_000_000_000L + i * 1_000L)
                    put("rawNumber", "+84900000${i.toString().padStart(2, '0')}")
                    put("normalizedNumber", "0900000${i.toString().padStart(2, '0')}")
                    put("action", if (i % 2 == 0) "BLOCKED" else "ALLOWED")
                    put("reason", if (i % 2 == 0) "blacklist_exact_match" else "clean_number")
                    put("latencyMs", i.toLong())
                },
            )
        }

        context.getSharedPreferences(prefsName, Context.MODE_PRIVATE)
            .edit()
            .putBoolean(LegacyCallScreeningImporter.KEY_ENABLED, false)
            .putString(
                LegacyCallScreeningImporter.KEY_BLACKLIST,
                "+84947979716, 0947979716, 0084947979716, tel:+84947979716;phone-context=+84\n0912 345 678, Unknown,   ",
            )
            .putString(LegacyCallScreeningImporter.KEY_LOGS, logsJson.toString())
            .commit()

        LegacyCallScreeningImporter.importIfNeeded(
            context = context,
            database = database,
            legacyPrefsName = prefsName,
            clock = { 1_700_001_000_000L },
        )

        val dao = database.callScreeningDao()
        val deviceState = dao.getDeviceState()
        assertNotNull(deviceState)
        assertNull(deviceState!!.activeAccountKey)
        assertTrue(deviceState.legacyScreeningImportCompleted)
        assertEquals(1_700_001_000_000L, deviceState.legacyScreeningImportedAtMs)
        assertFalse(deviceState.unassignedScreeningClaimed)

        val settings = dao.getSettings(unassigned)
        assertNotNull(settings)
        assertFalse(settings!!.enabled)
        assertEquals(10, settings.analyzedHistoryTtlDays)
        assertEquals(listOf("0912345678", "0947979716"), dao.getAllBlockedNumbers(unassigned))

        val logs = dao.getRecentLogs(unassigned, 100)
        assertEquals(50, logs.size)
        assertEquals(1_700_000_065_000L, logs.first().timestampMs)
        assertEquals(1_700_000_016_000L, logs.last().timestampMs)
    }

    @Test
    fun secondImportRunIsSafeNoOp() {
        val prefs = context.getSharedPreferences(prefsName, Context.MODE_PRIVATE)
        prefs.edit()
            .putBoolean(LegacyCallScreeningImporter.KEY_ENABLED, true)
            .putString(LegacyCallScreeningImporter.KEY_BLACKLIST, "0999888777")
            .commit()

        LegacyCallScreeningImporter.importIfNeeded(
            context = context,
            database = database,
            legacyPrefsName = prefsName,
            clock = { 10_000L },
        )

        prefs.edit()
            .putBoolean(LegacyCallScreeningImporter.KEY_ENABLED, false)
            .putString(LegacyCallScreeningImporter.KEY_BLACKLIST, "0999888777,0911222333")
            .commit()

        LegacyCallScreeningImporter.importIfNeeded(
            context = context,
            database = database,
            legacyPrefsName = prefsName,
            clock = { 20_000L },
        )

        val dao = database.callScreeningDao()
        assertTrue(dao.getSettings(unassigned)!!.enabled)
        assertEquals(10_000L, dao.getDeviceState()!!.legacyScreeningImportedAtMs)
        assertEquals(listOf("0999888777"), dao.getAllBlockedNumbers(unassigned))
    }

    @Test
    fun failedTransactionRollsBackAllTablesAndRecoversOnRetry() {
        val logsJson = JSONArray().put(
            JSONObject().apply {
                put("timestampMs", 1_700_000_001_000L)
                put("rawNumber", "+84947979716")
                put("normalizedNumber", "0947979716")
                put("action", "BLOCKED")
                put("reason", "blacklist_exact_match")
                put("latencyMs", 12L)
            },
        )
        context.getSharedPreferences(prefsName, Context.MODE_PRIVATE)
            .edit()
            .putBoolean(LegacyCallScreeningImporter.KEY_ENABLED, false)
            .putString(LegacyCallScreeningImporter.KEY_BLACKLIST, "0947979716,0912345678")
            .putString(LegacyCallScreeningImporter.KEY_LOGS, logsJson.toString())
            .commit()

        val sqliteDb = database.openHelper.writableDatabase
        sqliteDb.execSQL(
            """
            CREATE TRIGGER abort_settings_insert
            BEFORE INSERT ON call_screening_settings
            BEGIN
                SELECT RAISE(ABORT, 'simulated failure');
            END;
            """.trimIndent(),
        )

        assertThrows(SQLiteException::class.java) {
            LegacyCallScreeningImporter.importIfNeeded(
                context = context,
                database = database,
                legacyPrefsName = prefsName,
                clock = { 50_000L },
            )
        }

        val dao = database.callScreeningDao()
        assertTrue(dao.getAllBlockedNumbers(unassigned).isEmpty())
        assertTrue(dao.getRecentLogs(unassigned, 50).isEmpty())
        assertNull(dao.getSettings(unassigned))
        assertNull(dao.getDeviceState())

        sqliteDb.execSQL("DROP TRIGGER abort_settings_insert;")

        LegacyCallScreeningImporter.importIfNeeded(
            context = context,
            database = database,
            legacyPrefsName = prefsName,
            clock = { 60_000L },
        )

        assertEquals(listOf("0912345678", "0947979716"), dao.getAllBlockedNumbers(unassigned))
        assertEquals(1, dao.getRecentLogs(unassigned, 50).size)
        val settings = dao.getSettings(unassigned)
        assertNotNull(settings)
        assertFalse(settings!!.enabled)
        assertTrue(dao.getDeviceState()!!.legacyScreeningImportCompleted)
    }

    @Test
    fun legacyDataClaimedOnceByFirstAccountAndUnblockedNumberStaysUnblockedOnRestart() {
        context.getSharedPreferences(prefsName, Context.MODE_PRIVATE)
            .edit()
            .putBoolean(LegacyCallScreeningImporter.KEY_ENABLED, true)
            .putString(LegacyCallScreeningImporter.KEY_BLACKLIST, "+84947979716,0912345678")
            .commit()

        val firstRepo = CallScreeningRepository(
            context = context,
            database = database,
            legacyPrefsName = prefsName,
            legacyAnalyzedPrefsName = analyzedV3Prefs,
            legacyAnalyzedV2PrefsName = analyzedV2Prefs,
        )
        assertTrue(firstRepo.setActiveAccount("user:1"))
        assertEquals(listOf("0912345678", "0947979716"), firstRepo.loadConfig().blacklist)
        assertEquals(false, firstRepo.setNumberBlocked("0947979716", blocked = false))
        assertEquals(listOf("0912345678"), firstRepo.loadConfig().blacklist)

        val secondRepo = CallScreeningRepository(
            context = context,
            database = database,
            legacyPrefsName = prefsName,
            legacyAnalyzedPrefsName = analyzedV3Prefs,
            legacyAnalyzedV2PrefsName = analyzedV2Prefs,
        )
        assertEquals("user:1", secondRepo.getActiveAccountKey())
        assertEquals(listOf("0912345678"), secondRepo.loadConfig().blacklist)
        assertEquals(
            CallScreenDecision.Allow("0947979716", "clean_number"),
            secondRepo.evaluateIncomingCall("+84947979716"),
        )

        assertTrue(secondRepo.setActiveAccount("user:2"))
        assertTrue(secondRepo.loadConfig().blacklist.isEmpty())
    }
}
