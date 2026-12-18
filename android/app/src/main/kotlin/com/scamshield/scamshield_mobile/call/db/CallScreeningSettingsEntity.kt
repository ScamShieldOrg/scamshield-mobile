package com.scamshield.scamshield_mobile.call.db

import androidx.room.ColumnInfo
import androidx.room.Entity
import androidx.room.PrimaryKey

@Entity(tableName = "call_screening_settings")
data class CallScreeningSettingsEntity(
    @PrimaryKey
    val accountKey: String,
    val enabled: Boolean = true,
    val analyzedHistoryTtlDays: Int = DEFAULT_ANALYZED_HISTORY_TTL_DAYS,
    val updatedAtMs: Long = 0L,
    @ColumnInfo(defaultValue = "0")
    val autoBlockOnScam: Boolean = false,
) {
    companion object {
        const val DEFAULT_ANALYZED_HISTORY_TTL_DAYS = 10
        const val MIN_ANALYZED_HISTORY_TTL_DAYS = 1
        const val MAX_ANALYZED_HISTORY_TTL_DAYS = 30

        fun clampHistoryTtlDays(days: Int): Int =
            days.coerceIn(MIN_ANALYZED_HISTORY_TTL_DAYS, MAX_ANALYZED_HISTORY_TTL_DAYS)
    }
}
