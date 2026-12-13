package com.scamshield.scamshield_mobile.watcher.db

import android.content.Context
import androidx.room.Database
import androidx.room.Room
import androidx.room.RoomDatabase

@Database(
    entities = [
        SmsDeviceStateEntity::class,
        WatchedSmsSenderEntity::class,
        AnalyzedSmsEntity::class,
        SmsWatcherSettingsEntity::class,
    ],
    version = 1,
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
                    .build()
                    .also { instance = it }
            }
        }
    }
}
