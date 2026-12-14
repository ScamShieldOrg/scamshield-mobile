package com.scamshield.scamshield_mobile.call

import android.content.Context
import android.database.sqlite.SQLiteDatabase
import androidx.room.Room
import androidx.test.core.app.ApplicationProvider
import com.scamshield.scamshield_mobile.call.db.CallScreeningDatabase
import com.scamshield.scamshield_mobile.call.db.CallScreeningMigrations
import com.scamshield.scamshield_mobile.call.db.CallScreeningSettingsEntity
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
import java.io.File

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class CallScreeningMigrationTest {
    private lateinit var context: Context
    private val dbName = "test_call_screening_migration.db"
    private val emptyDbName = "test_call_screening_migration_empty.db"
    private val v3DbName = "call_migration_v3.db"
    private val futureDbName = "test_call_screening_future.db"
    private val isolatedLegacyPrefs = "test_migration_legacy_screening_prefs"
    private val isolatedAnalyzedV3Prefs = "test_migration_legacy_analyzed_v3"
    private val isolatedAnalyzedV2Prefs = "test_migration_legacy_analyzed_v2"

    @Before
    fun setUp() {
        context = ApplicationProvider.getApplicationContext()
        cleanupDatabases()
        clearPrefs()
    }

    @After
    fun tearDown() {
        cleanupDatabases()
        clearPrefs()
    }

    private fun cleanupDatabases() {
        context.deleteDatabase(dbName)
        context.deleteDatabase(emptyDbName)
        context.deleteDatabase(v3DbName)
        context.deleteDatabase(futureDbName)
    }

    private fun clearPrefs() {
        context.getSharedPreferences(isolatedLegacyPrefs, Context.MODE_PRIVATE).edit().clear().commit()
        context.getSharedPreferences(isolatedAnalyzedV3Prefs, Context.MODE_PRIVATE).edit().clear().commit()
        context.getSharedPreferences(isolatedAnalyzedV2Prefs, Context.MODE_PRIVATE).edit().clear().commit()
    }

    private fun locateSchemaFile(version: Int): File {
        val candidates = listOf(
            File("schemas/com.scamshield.scamshield_mobile.call.db.CallScreeningDatabase/$version.json"),
            File("app/schemas/com.scamshield.scamshield_mobile.call.db.CallScreeningDatabase/$version.json"),
        )
        return candidates.firstOrNull { it.isFile && it.length() > 0L }
            ?: throw AssertionError("Expected Room exported schema $version.json in ${candidates.map { it.absolutePath }}")
    }

    private fun createV1DatabaseFromSchema(name: String, seed: (SQLiteDatabase) -> Unit = {}) {
        createDatabaseFromSchema(name, version = 1, seed = seed)
    }

    private fun createDatabaseFromSchema(
        name: String,
        version: Int,
        seed: (SQLiteDatabase) -> Unit = {},
    ) {
        val schemaJson = JSONObject(locateSchemaFile(version).readText())
        val dbObj = schemaJson.getJSONObject("database")
        val dbFile = context.getDatabasePath(name)
        dbFile.parentFile?.mkdirs()
        val sqlite = SQLiteDatabase.openOrCreateDatabase(dbFile, null)
        try {
            val entities = dbObj.getJSONArray("entities")
            for (i in 0 until entities.length()) {
                val entity = entities.getJSONObject(i)
                val tableName = entity.getString("tableName")
                val createSql = entity.getString("createSql").replace("\${TABLE_NAME}", tableName)
                sqlite.execSQL(createSql)
                val indices = entity.optJSONArray("indices")
                if (indices != null) {
                    for (j in 0 until indices.length()) {
                        val idxSql = indices.getJSONObject(j)
                            .getString("createSql")
                            .replace("\${TABLE_NAME}", tableName)
                        sqlite.execSQL(idxSql)
                    }
                }
            }
            val setupQueries = dbObj.getJSONArray("setupQueries")
            for (i in 0 until setupQueries.length()) {
                sqlite.execSQL(setupQueries.getString(i))
            }
            sqlite.version = version
            seed(sqlite)
        } finally {
            sqlite.close()
        }
    }

    @Test
    fun roomExportsValidVersion1AndVersion2SchemaFiles() {
        val v1Db = JSONObject(locateSchemaFile(1).readText()).getJSONObject("database")
        assertEquals(1, v1Db.getInt("version"))

        val v2Db = JSONObject(locateSchemaFile(2).readText()).getJSONObject("database")
        assertEquals(2, v2Db.getInt("version"))
        val entities = v2Db.getJSONArray("entities")
        val tables = (0 until entities.length())
            .map { entities.getJSONObject(it).getString("tableName") }
            .toSet()
        assertEquals(
            setOf(
                "device_call_screening_state",
                "blocked_numbers",
                "call_screening_settings",
                "call_screening_logs",
                "analyzed_calls",
                "analyzed_call_processed_keys",
            ),
            tables,
        )
    }

    @Test
    fun migration1To2PreservesAllRowsUnderUnassignedAndClaimsOnceOnFirstLogin() {
        createV1DatabaseFromSchema(dbName) { sqlite ->
            sqlite.execSQL(
                "INSERT INTO call_screening_settings (id, enabled, legacyImportCompleted, legacyImportedAtMs, updatedAtMs) " +
                    "VALUES (1, 0, 1, 1700000001000, 1700000005000)",
            )
            sqlite.execSQL(
                "INSERT INTO blocked_numbers (canonicalNumber, rawNumber, createdAtMs, updatedAtMs) " +
                    "VALUES ('0947979716', '+84947979716', 1700000002000, 1700000002000)",
            )
            sqlite.execSQL(
                "INSERT INTO blocked_numbers (canonicalNumber, rawNumber, createdAtMs, updatedAtMs) " +
                    "VALUES ('0912345678', '0912 345 678', 1700000003000, 1700000003000)",
            )
            sqlite.execSQL(
                "INSERT INTO call_screening_logs (id, timestampMs, rawNumber, normalizedNumber, action, reason, latencyMs) " +
                    "VALUES (7, 1700000004000, '+84947979716', '0947979716', 'BLOCKED', 'blacklist_exact_match', 14)",
            )
        }

        val migratedDb = Room.databaseBuilder(context, CallScreeningDatabase::class.java, dbName)
            .addMigrations(*CallScreeningMigrations.ALL)
            .allowMainThreadQueries()
            .build()
        try {
            val dao = migratedDb.callScreeningDao()
            val unassigned = CallScreeningDatabase.UNASSIGNED_ACCOUNT_KEY

            val deviceState = dao.getDeviceState()
            assertNotNull(deviceState)
            assertNull(deviceState!!.activeAccountKey)
            assertTrue(deviceState.legacyScreeningImportCompleted)
            assertEquals(1_700_000_001_000L, deviceState.legacyScreeningImportedAtMs)
            assertFalse(deviceState.unassignedScreeningClaimed)
            assertFalse(deviceState.legacyAnalyzedImportCompleted)
            assertEquals(0L, deviceState.legacyAnalyzedImportedAtMs)
            assertFalse(deviceState.unassignedAnalyzedClaimed)
            assertEquals(1_700_000_005_000L, deviceState.updatedAtMs)

            val settings = dao.getSettings(unassigned)
            assertNotNull(settings)
            assertFalse(settings!!.enabled)
            assertEquals(
                CallScreeningSettingsEntity.DEFAULT_ANALYZED_HISTORY_TTL_DAYS,
                settings.analyzedHistoryTtlDays,
            )
            assertEquals(1_700_000_005_000L, settings.updatedAtMs)

            assertEquals(listOf("0947979716", "0912345678"), dao.getAllBlockedNumbers(unassigned))

            val logs = dao.getRecentLogs(unassigned, 50)
            assertEquals(1, logs.size)
            assertEquals(7L, logs[0].id)
            assertEquals("0947979716", logs[0].normalizedNumber)
            assertEquals("BLOCKED", logs[0].action)
            assertEquals(14L, logs[0].latencyMs)

            val repo = CallScreeningRepository(
                context = context,
                database = migratedDb,
                legacyPrefsName = isolatedLegacyPrefs,
                legacyAnalyzedPrefsName = isolatedAnalyzedV3Prefs,
                legacyAnalyzedV2PrefsName = isolatedAnalyzedV2Prefs,
                clock = { 1_700_000_100_000L },
            )
            assertNull(repo.getActiveAccountKey())
            assertEquals(
                CallScreenDecision.Allow("0947979716", CallScreeningRepository.REASON_NO_ACTIVE_ACCOUNT),
                repo.evaluateIncomingCall("0947979716"),
            )

            assertTrue(repo.setActiveAccount("user:1"))
            val acc1Config = repo.loadConfig()
            assertFalse(acc1Config.enabled)
            assertEquals(listOf("0947979716", "0912345678"), acc1Config.blacklist)
            assertEquals(10, repo.getAnalyzedHistoryTtlDays())
            assertEquals(1, repo.readLogs().size)
            assertTrue(dao.getAllBlockedNumbers(unassigned).isEmpty())
            assertNull(dao.getSettings(unassigned))
            assertTrue(dao.getRecentLogs(unassigned, 50).isEmpty())

            assertTrue(repo.setActiveAccount("user:2"))
            val acc2Config = repo.loadConfig()
            assertTrue(acc2Config.enabled)
            assertTrue(acc2Config.blacklist.isEmpty())
            assertTrue(repo.readLogs().isEmpty())
            assertEquals(10, repo.getAnalyzedHistoryTtlDays())
        } finally {
            migratedDb.close()
        }
    }

    @Test
    fun migration1To2HandlesEmptyV1DatabaseWithoutError() {
        createV1DatabaseFromSchema(emptyDbName)

        val migratedDb = Room.databaseBuilder(context, CallScreeningDatabase::class.java, emptyDbName)
            .addMigrations(*CallScreeningMigrations.ALL)
            .allowMainThreadQueries()
            .build()
        try {
            val state = migratedDb.callScreeningDao().getDeviceState()
            assertNotNull(state)
            assertNull(state!!.activeAccountKey)
            assertFalse(state.legacyScreeningImportCompleted)
            assertFalse(state.unassignedScreeningClaimed)
            assertFalse(state.legacyAnalyzedImportCompleted)
            assertFalse(state.unassignedAnalyzedClaimed)
        } finally {
            migratedDb.close()
        }
    }

    @Test
    fun futureDatabaseVersionFailsInsteadOfDestructiveFallback() {
        val db = Room.databaseBuilder(context, CallScreeningDatabase::class.java, futureDbName)
            .addMigrations(*CallScreeningMigrations.ALL)
            .allowMainThreadQueries()
            .build()
        try {
            db.openHelper.writableDatabase.execSQL("PRAGMA user_version = 5;")
        } finally {
            db.close()
        }

        val reopened = Room.databaseBuilder(context, CallScreeningDatabase::class.java, futureDbName)
            .addMigrations(*CallScreeningMigrations.ALL)
            .allowMainThreadQueries()
            .build()
        try {
            assertThrows(IllegalStateException::class.java) {
                reopened.callScreeningDao().getDeviceState()
            }
        } finally {
            reopened.close()
        }
    }

    @Test
    fun migration3To4PreservesExistingRowsDefaultsAutoBlockFalseAndExportsSchema4() {
        val v4Db = JSONObject(locateSchemaFile(4).readText()).getJSONObject("database")
        assertEquals(4, v4Db.getInt("version"))
        val entities = v4Db.getJSONArray("entities")
        val settingsEntity = (0 until entities.length())
            .map { entities.getJSONObject(it) }
            .single { it.getString("tableName") == "call_screening_settings" }
        val fields = settingsEntity.getJSONArray("fields")
        val fieldNames = (0 until fields.length())
            .map { fields.getJSONObject(it).getString("columnName") }
            .toSet()
        assertTrue("autoBlockOnScam" in fieldNames)

        createDatabaseFromSchema(v3DbName, version = 3) { sqlite ->
            sqlite.execSQL(
                "INSERT INTO device_call_screening_state " +
                    "(id, activeAccountKey, legacyScreeningImportCompleted, legacyScreeningImportedAtMs, " +
                    "unassignedScreeningClaimed, legacyAnalyzedImportCompleted, legacyAnalyzedImportedAtMs, " +
                    "unassignedAnalyzedClaimed, updatedAtMs) VALUES (1, 'user:42', 1, 100, 1, 1, 200, 1, 300)",
            )
            sqlite.execSQL(
                "INSERT INTO call_screening_settings (accountKey, enabled, analyzedHistoryTtlDays, updatedAtMs) " +
                    "VALUES ('user:42', 0, 15, 1700000009000)",
            )
            sqlite.execSQL(
                "INSERT INTO blocked_numbers (accountKey, canonicalNumber, rawNumber, createdAtMs, updatedAtMs) " +
                    "VALUES ('user:42', '0947979716', '+84947979716', 1700000001000, 1700000001000)",
            )
        }

        val migratedDb = Room.databaseBuilder(context, CallScreeningDatabase::class.java, v3DbName)
            .addMigrations(*CallScreeningMigrations.ALL)
            .allowMainThreadQueries()
            .build()
        try {
            val dao = migratedDb.callScreeningDao()
            val settings = dao.getSettings("user:42")
            assertNotNull(settings)
            assertFalse(settings!!.enabled)
            assertEquals(15, settings.analyzedHistoryTtlDays)
            assertEquals(1_700_000_009_000L, settings.updatedAtMs)
            assertFalse(settings.autoBlockOnScam)
            assertEquals(listOf("0947979716"), dao.getAllBlockedNumbers("user:42"))
        } finally {
            migratedDb.close()
        }
    }
}
