package com.scamshield.scamshield_mobile.watcher.db

import android.content.Context
import androidx.room.Database
import androidx.room.Room
import androidx.room.RoomDatabase
import androidx.room.migration.Migration
import androidx.sqlite.db.SupportSQLiteDatabase
import com.scamshield.scamshield_mobile.sync.SyncEntry
import com.scamshield.scamshield_mobile.sync.SyncMigration

@Database(
    entities = [
        SyncEntry::class,
        SmsDeviceStateEntity::class,
        WatchedSmsSenderEntity::class,
        AnalyzedSmsEntity::class,
        SmsWatcherSettingsEntity::class,
    ],
    version = 3,
    exportSchema = true,
)
abstract class SmsAnalysisDatabase : RoomDatabase() {
    abstract fun smsAnalysisDao(): SmsAnalysisDao

    companion object {
        const val DATABASE_NAME = "scamshield_sms_analysis.db"

        val MIGRATION_2_3: Migration = object : Migration(2, 3) {
            override fun migrate(db: SupportSQLiteDatabase) {
                db.execSQL("ALTER TABLE `sms_watcher_settings` ADD COLUMN `autoUnwatchOnScam` INTEGER NOT NULL DEFAULT 0")
                db.execSQL("ALTER TABLE `sms_watcher_settings` ADD COLUMN `notificationIntervalMinutes` INTEGER NOT NULL DEFAULT 0")
                db.execSQL("ALTER TABLE `sms_watcher_settings` ADD COLUMN `lastDigestAtMs` INTEGER NOT NULL DEFAULT 0")
            }
        }

        @Volatile
        private var instance: SmsAnalysisDatabase? = null

        fun getInstance(context: Context): SmsAnalysisDatabase {
            return instance ?: synchronized(this) {
                instance ?: Room.databaseBuilder(
                    context.applicationContext,
                    SmsAnalysisDatabase::class.java,
                    DATABASE_NAME,
                )
                    .addMigrations(SyncMigration(1, false), MIGRATION_2_3)
                    .build()
                    .also { instance = it }
            }
        }
    }
}
