package com.scamshield.scamshield_mobile.watcher.db

import android.content.Context
import com.scamshield.scamshield_mobile.sync.SyncEntry
import com.scamshield.scamshield_mobile.sync.SyncMigration
import androidx.room.Database
import androidx.room.Room
import androidx.room.RoomDatabase

@Database(
    entities = [
        SyncEntry::class,
        SmsDeviceStateEntity::class,
        WatchedSmsSenderEntity::class,
        AnalyzedSmsEntity::class,
        SmsWatcherSettingsEntity::class,
    ],
    version = 2,
    exportSchema = true,
)
abstract class SmsAnalysisDatabase : RoomDatabase() {
    abstract fun smsAnalysisDao(): SmsAnalysisDao

    companion object {
        const val DATABASE_NAME = "scamshield_sms_analysis.db"

        @Volatile
        private var instance: SmsAnalysisDatabase? = null

        fun getInstance(context: Context): SmsAnalysisDatabase {
            return instance ?: synchronized(this) {
                instance ?: Room.databaseBuilder(
                    context.applicationContext,
                    SmsAnalysisDatabase::class.java,
                    DATABASE_NAME,
                )
                    .addMigrations(SyncMigration(1, false))
                    .build()
                    .also { instance = it }
            }
        }
    }
}
