package com.scamshield.scamshield_mobile.call.db

import androidx.room.Entity
import androidx.room.PrimaryKey

@Entity(tableName = "device_call_screening_state")
data class DeviceCallScreeningStateEntity(
    @PrimaryKey
    val id: Int = SINGLETON_ID,
    val activeAccountKey: String? = null,
    val legacyScreeningImportCompleted: Boolean = false,
    val legacyScreeningImportedAtMs: Long = 0L,
    val unassignedScreeningClaimed: Boolean = false,
    val legacyAnalyzedImportCompleted: Boolean = false,
    val legacyAnalyzedImportedAtMs: Long = 0L,
    val unassignedAnalyzedClaimed: Boolean = false,
    val updatedAtMs: Long = 0L,
) {
    companion object {
        const val SINGLETON_ID = 1
    }
}
