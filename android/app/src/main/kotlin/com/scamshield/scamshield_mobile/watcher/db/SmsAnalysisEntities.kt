package com.scamshield.scamshield_mobile.watcher.db

import androidx.room.ColumnInfo
import androidx.room.Entity
import androidx.room.Index
import androidx.room.PrimaryKey

@Entity(tableName = "sms_device_state")
data class SmsDeviceStateEntity(
    @PrimaryKey
    val id: Int = SINGLETON_ID,
    val activeAccountKey: String? = null,
    val updatedAtMs: Long = 0L,
) {
    companion object {
        const val SINGLETON_ID = 1
    }
}

@Entity(
    tableName = "watched_sms_senders",
    primaryKeys = ["accountKey", "canonicalSender"],
)
data class WatchedSmsSenderEntity(
    val accountKey: String,
    val canonicalSender: String,
    val displaySender: String,
    val contactName: String = "",
    val createdAtMs: Long,
    val updatedAtMs: Long,
)

@Entity(
    tableName = "analyzed_sms_messages",
    primaryKeys = ["accountKey", "id"],
    indices = [
        Index(value = ["accountKey", "canonicalSender", "receivedAtMs"]),
        Index(value = ["accountKey", "receivedAtMs"]),
    ],
)
data class AnalyzedSmsEntity(
    val accountKey: String,
    val id: String,
    val canonicalSender: String,
    val rawSender: String,
    val source: String = SOURCE_SMS,
    val body: String,
    val receivedAtMs: Long,
    val status: String,
    val verdict: String = "",
    val riskScore: Double = 0.0,
    val tierExecuted: Int = 0,
    val scamType: String = "",
    val summary: String = "",
    val safetyGuidance: String = "",
    val decidedByStage: String = "",
    val checkId: String = "",
    val reasonsJson: String = "",
    val aiDetailsJson: String = "",
    val localLatencyMs: Long = 0L,
    val errorType: String = "",
    val errorMessage: String = "",
    val updatedAtMs: Long = 0L,
) {
    companion object {
        const val SOURCE_SMS = "SMS"
        const val SOURCE_ZALO = "ZALO"

        const val STATUS_ANALYZING = "ANALYZING"
        const val STATUS_COMPLETED = "COMPLETED"
        const val STATUS_FAILED = "FAILED"

        const val ERROR_TYPE_NETWORK = "NETWORK"
        const val ERROR_TYPE_ANALYSIS = "ANALYSIS"
    }
}

@Entity(tableName = "sms_watcher_settings")
data class SmsWatcherSettingsEntity(
    @PrimaryKey
    val accountKey: String,
    val smsEnabled: Boolean = true,
    val zaloEnabled: Boolean = false,
    val zaloWhitelistCsv: String = DEFAULT_ZALO_WHITELIST_CSV,
    val updatedAtMs: Long = 0L,
    @ColumnInfo(defaultValue = "0")
    val autoUnwatchOnScam: Boolean = false,
    @ColumnInfo(defaultValue = "0")
    val notificationIntervalMinutes: Int = 0,
    @ColumnInfo(defaultValue = "0")
    val lastDigestAtMs: Long = 0L,
) {
    companion object {
        const val DEFAULT_ZALO_WHITELIST_CSV = "Gia dinh,Me"
    }
}
