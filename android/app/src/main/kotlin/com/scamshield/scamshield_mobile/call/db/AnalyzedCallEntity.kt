package com.scamshield.scamshield_mobile.call.db

import androidx.room.Entity
import androidx.room.Index

@Entity(
    tableName = "analyzed_calls",
    primaryKeys = ["accountKey", "id"],
    indices = [
        Index(value = ["accountKey", "sortTimestampMs"]),
        Index(value = ["accountKey", "retentionTimestampMs"]),
    ],
)
data class AnalyzedCallEntity(
    val accountKey: String,
    val id: String,
    val sortTimestampMs: Long,
    val retentionTimestampMs: Long,
    val status: String,
    val recordJson: String,
)
