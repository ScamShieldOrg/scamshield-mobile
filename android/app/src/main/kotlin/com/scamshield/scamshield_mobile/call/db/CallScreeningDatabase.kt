package com.scamshield.scamshield_mobile.call.db

import android.content.Context
import com.scamshield.scamshield_mobile.sync.SyncEntry
import com.scamshield.scamshield_mobile.sync.SyncMigration
import androidx.room.Database
import androidx.room.Room
import androidx.room.RoomDatabase
import androidx.room.migration.Migration
import androidx.sqlite.db.SupportSQLiteDatabase

object CallScreeningMigrations {
    val MIGRATION_1_2: Migration = object : Migration(1, 2) {
        override fun migrate(db: SupportSQLiteDatabase) {
            val unassigned = CallScreeningDatabase.UNASSIGNED_ACCOUNT_KEY
            val defaultTtlDays = CallScreeningSettingsEntity.DEFAULT_ANALYZED_HISTORY_TTL_DAYS

            db.execSQL(
                """
                CREATE TABLE IF NOT EXISTS `device_call_screening_state` (
                    `id` INTEGER NOT NULL,
                    `activeAccountKey` TEXT,
                    `legacyScreeningImportCompleted` INTEGER NOT NULL,
                    `legacyScreeningImportedAtMs` INTEGER NOT NULL,
                    `unassignedScreeningClaimed` INTEGER NOT NULL,
                    `legacyAnalyzedImportCompleted` INTEGER NOT NULL,
                    `legacyAnalyzedImportedAtMs` INTEGER NOT NULL,
                    `unassignedAnalyzedClaimed` INTEGER NOT NULL,
                    `updatedAtMs` INTEGER NOT NULL,
                    PRIMARY KEY(`id`)
                )
                """.trimIndent(),
            )
            db.execSQL(
                """
                INSERT OR REPLACE INTO `device_call_screening_state` (
                    `id`,
                    `activeAccountKey`,
                    `legacyScreeningImportCompleted`,
                    `legacyScreeningImportedAtMs`,
                    `unassignedScreeningClaimed`,
                    `legacyAnalyzedImportCompleted`,
                    `legacyAnalyzedImportedAtMs`,
                    `unassignedAnalyzedClaimed`,
                    `updatedAtMs`
                )
                SELECT
                    1,
                    NULL,
                    `legacyImportCompleted`,
                    `legacyImportedAtMs`,
                    0,
                    0,
                    0,
                    0,
                    `updatedAtMs`
                FROM `call_screening_settings`
                WHERE `id` = 1
                """.trimIndent(),
            )
            db.execSQL(
                """
                INSERT OR IGNORE INTO `device_call_screening_state` (
                    `id`,
                    `activeAccountKey`,
                    `legacyScreeningImportCompleted`,
                    `legacyScreeningImportedAtMs`,
                    `unassignedScreeningClaimed`,
                    `legacyAnalyzedImportCompleted`,
                    `legacyAnalyzedImportedAtMs`,
                    `unassignedAnalyzedClaimed`,
                    `updatedAtMs`
                ) VALUES (1, NULL, 0, 0, 0, 0, 0, 0, 0)
                """.trimIndent(),
            )

            db.execSQL(
                """
                CREATE TABLE IF NOT EXISTS `blocked_numbers_v2` (
                    `accountKey` TEXT NOT NULL,
                    `canonicalNumber` TEXT NOT NULL,
                    `rawNumber` TEXT NOT NULL,
                    `createdAtMs` INTEGER NOT NULL,
                    `updatedAtMs` INTEGER NOT NULL,
                    PRIMARY KEY(`accountKey`, `canonicalNumber`)
                )
                """.trimIndent(),
            )
            db.execSQL(
                """
                INSERT INTO `blocked_numbers_v2` (`accountKey`, `canonicalNumber`, `rawNumber`, `createdAtMs`, `updatedAtMs`)
                SELECT '$unassigned', `canonicalNumber`, `rawNumber`, `createdAtMs`, `updatedAtMs`
                FROM `blocked_numbers`
                """.trimIndent(),
            )
            db.execSQL("DROP TABLE `blocked_numbers`")
            db.execSQL("ALTER TABLE `blocked_numbers_v2` RENAME TO `blocked_numbers`")

            db.execSQL(
                """
                CREATE TABLE IF NOT EXISTS `call_screening_settings_v2` (
                    `accountKey` TEXT NOT NULL,
                    `enabled` INTEGER NOT NULL,
                    `analyzedHistoryTtlDays` INTEGER NOT NULL,
                    `updatedAtMs` INTEGER NOT NULL,
                    PRIMARY KEY(`accountKey`)
                )
                """.trimIndent(),
            )
            db.execSQL(
                """
                INSERT INTO `call_screening_settings_v2` (`accountKey`, `enabled`, `analyzedHistoryTtlDays`, `updatedAtMs`)
                SELECT '$unassigned', `enabled`, $defaultTtlDays, `updatedAtMs`
                FROM `call_screening_settings`
                WHERE `id` = 1
                """.trimIndent(),
            )
            db.execSQL("DROP TABLE `call_screening_settings`")
            db.execSQL("ALTER TABLE `call_screening_settings_v2` RENAME TO `call_screening_settings`")

            db.execSQL(
                """
                CREATE TABLE IF NOT EXISTS `call_screening_logs_v2` (
                    `id` INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL,
                    `accountKey` TEXT NOT NULL,
                    `timestampMs` INTEGER NOT NULL,
                    `rawNumber` TEXT NOT NULL,
                    `normalizedNumber` TEXT NOT NULL,
                    `action` TEXT NOT NULL,
                    `reason` TEXT NOT NULL,
                    `latencyMs` INTEGER NOT NULL
                )
                """.trimIndent(),
            )
            db.execSQL(
                """
                INSERT INTO `call_screening_logs_v2` (`id`, `accountKey`, `timestampMs`, `rawNumber`, `normalizedNumber`, `action`, `reason`, `latencyMs`)
                SELECT `id`, '$unassigned', `timestampMs`, `rawNumber`, `normalizedNumber`, `action`, `reason`, `latencyMs`
                FROM `call_screening_logs`
                """.trimIndent(),
            )
            db.execSQL("DROP TABLE `call_screening_logs`")
            db.execSQL("ALTER TABLE `call_screening_logs_v2` RENAME TO `call_screening_logs`")
            db.execSQL(
                "CREATE INDEX IF NOT EXISTS `index_call_screening_logs_accountKey_timestampMs` ON `call_screening_logs` (`accountKey`, `timestampMs`)",
            )

            db.execSQL(
                """
                CREATE TABLE IF NOT EXISTS `analyzed_calls` (
                    `accountKey` TEXT NOT NULL,
                    `id` TEXT NOT NULL,
                    `sortTimestampMs` INTEGER NOT NULL,
                    `retentionTimestampMs` INTEGER NOT NULL,
                    `status` TEXT NOT NULL,
                    `recordJson` TEXT NOT NULL,
                    PRIMARY KEY(`accountKey`, `id`)
                )
                """.trimIndent(),
            )
            db.execSQL(
                "CREATE INDEX IF NOT EXISTS `index_analyzed_calls_accountKey_sortTimestampMs` ON `analyzed_calls` (`accountKey`, `sortTimestampMs`)",
            )
            db.execSQL(
                "CREATE INDEX IF NOT EXISTS `index_analyzed_calls_accountKey_retentionTimestampMs` ON `analyzed_calls` (`accountKey`, `retentionTimestampMs`)",
            )

            db.execSQL(
                """
                CREATE TABLE IF NOT EXISTS `analyzed_call_processed_keys` (
                    `accountKey` TEXT NOT NULL,
                    `processedKey` TEXT NOT NULL,
                    `createdAtMs` INTEGER NOT NULL,
                    PRIMARY KEY(`accountKey`, `processedKey`)
                )
                """.trimIndent(),
            )
        }
    }

    val MIGRATION_3_4: Migration = object : Migration(3, 4) {
        override fun migrate(db: SupportSQLiteDatabase) {
            db.execSQL("ALTER TABLE `call_screening_settings` ADD COLUMN `autoBlockOnScam` INTEGER NOT NULL DEFAULT 0")
        }
    }

    val ALL: Array<Migration> = arrayOf(MIGRATION_1_2, SyncMigration(2, true), MIGRATION_3_4)
}

@Database(
    entities = [
        SyncEntry::class,
        DeviceCallScreeningStateEntity::class,
        BlockedNumberEntity::class,
        CallScreeningSettingsEntity::class,
        CallScreeningLogEntity::class,
        AnalyzedCallEntity::class,
        AnalyzedCallProcessedKeyEntity::class,
    ],
    version = 4,
    exportSchema = true,
)
abstract class CallScreeningDatabase : RoomDatabase() {
    abstract fun callScreeningDao(): CallScreeningDao

    companion object {
        const val DATABASE_NAME = "scamshield_call_screening.db"
        const val UNASSIGNED_ACCOUNT_KEY = "__unassigned__"

        @Volatile
        private var instance: CallScreeningDatabase? = null

        fun getInstance(context: Context): CallScreeningDatabase {
            return instance ?: synchronized(this) {
                instance ?: Room.databaseBuilder(
                    context.applicationContext,
                    CallScreeningDatabase::class.java,
                    DATABASE_NAME,
                )
                    .addMigrations(*CallScreeningMigrations.ALL)
                    .build()
                    .also { instance = it }
            }
        }
    }
}
