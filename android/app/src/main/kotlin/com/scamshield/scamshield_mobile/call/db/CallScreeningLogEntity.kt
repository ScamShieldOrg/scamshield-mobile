package com.scamshield.scamshield_mobile.call.db

import androidx.room.Entity
import androidx.room.Index
import androidx.room.PrimaryKey

@Entity(
    tableName = "call_screening_logs",
    indices = [Index(value = ["accountKey", "timestampMs"])],
)
data class CallScreeningLogEntity(
    @PrimaryKey(autoGenerate = true)
    val id: Long = 0L,
    val accountKey: String,
    val timestampMs: Long,
    val rawNumber: String,
    val normalizedNumber: String,
    val action: String,
    val reason: String,
    val latencyMs: Long,
)
