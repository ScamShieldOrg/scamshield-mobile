package com.scamshield.scamshield_mobile.call.db

import androidx.room.Entity

@Entity(
    tableName = "blocked_numbers",
    primaryKeys = ["accountKey", "canonicalNumber"],
)
data class BlockedNumberEntity(
    val accountKey: String,
    val canonicalNumber: String,
    val rawNumber: String,
    val createdAtMs: Long,
    val updatedAtMs: Long,
)
