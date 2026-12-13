package com.scamshield.scamshield_mobile.call.db

import androidx.room.Entity

@Entity(
    tableName = "analyzed_call_processed_keys",
    primaryKeys = ["accountKey", "processedKey"],
)
data class AnalyzedCallProcessedKeyEntity(
    val accountKey: String,
    val processedKey: String,
    val createdAtMs: Long,
)
