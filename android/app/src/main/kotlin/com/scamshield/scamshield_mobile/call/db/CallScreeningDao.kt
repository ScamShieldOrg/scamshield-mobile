package com.scamshield.scamshield_mobile.call.db

import androidx.room.Dao
import androidx.room.Insert
import androidx.room.OnConflictStrategy
import androidx.room.Query

@Dao
interface CallScreeningDao {
    @Query("SELECT * FROM device_call_screening_state WHERE id = 1 LIMIT 1")
    fun getDeviceState(): DeviceCallScreeningStateEntity?

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    fun upsertDeviceState(state: DeviceCallScreeningStateEntity)

    @Query(
        "SELECT EXISTS(SELECT 1 FROM blocked_numbers WHERE accountKey = :accountKey AND canonicalNumber = :canonicalNumber)",
    )
    fun isNumberBlocked(accountKey: String, canonicalNumber: String): Boolean

    @Query(
        "SELECT canonicalNumber FROM blocked_numbers WHERE accountKey = :accountKey ORDER BY createdAtMs ASC, canonicalNumber ASC",
    )
    fun getAllBlockedNumbers(accountKey: String): List<String>

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    fun upsertBlockedNumber(entity: BlockedNumberEntity)

    @Insert(onConflict = OnConflictStrategy.IGNORE)
    fun insertBlockedNumbersIgnore(entities: List<BlockedNumberEntity>)

    @Query(
        "DELETE FROM blocked_numbers WHERE accountKey = :accountKey AND canonicalNumber = :canonicalNumber",
    )
    fun deleteBlockedNumber(accountKey: String, canonicalNumber: String): Int

    @Query("DELETE FROM blocked_numbers WHERE accountKey = :accountKey")
    fun deleteAllBlockedNumbers(accountKey: String)

    @Query(
        "INSERT OR IGNORE INTO blocked_numbers (accountKey, canonicalNumber, rawNumber, createdAtMs, updatedAtMs) " +
            "SELECT :targetAccountKey, canonicalNumber, rawNumber, createdAtMs, updatedAtMs " +
            "FROM blocked_numbers WHERE accountKey = :sourceAccountKey",
    )
    fun copyBlockedNumbers(sourceAccountKey: String, targetAccountKey: String)

    @Query("SELECT * FROM call_screening_settings WHERE accountKey = :accountKey LIMIT 1")
    fun getSettings(accountKey: String): CallScreeningSettingsEntity?

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    fun upsertSettings(settings: CallScreeningSettingsEntity)

    @Query("DELETE FROM call_screening_settings WHERE accountKey = :accountKey")
    fun deleteSettings(accountKey: String)

    @Query(
        "INSERT OR IGNORE INTO call_screening_settings (accountKey, enabled, analyzedHistoryTtlDays, updatedAtMs) " +
            "SELECT :targetAccountKey, enabled, analyzedHistoryTtlDays, updatedAtMs " +
            "FROM call_screening_settings WHERE accountKey = :sourceAccountKey",
    )
    fun copySettings(sourceAccountKey: String, targetAccountKey: String)

    @Insert
    fun insertLog(log: CallScreeningLogEntity)

    @Insert
    fun insertLogs(logs: List<CallScreeningLogEntity>)

    @Query(
        "SELECT * FROM call_screening_logs WHERE accountKey = :accountKey ORDER BY timestampMs DESC, id DESC LIMIT :limit",
    )
    fun getRecentLogs(accountKey: String, limit: Int): List<CallScreeningLogEntity>

    @Query(
        "SELECT * FROM call_screening_logs WHERE accountKey = :accountKey AND action = 'BLOCKED' ORDER BY timestampMs DESC, id DESC LIMIT :limit",
    )
    fun getBlockedLogs(accountKey: String, limit: Int): List<CallScreeningLogEntity>

    @Query(
        "DELETE FROM call_screening_logs WHERE accountKey = :accountKey AND id NOT IN " +
            "(SELECT id FROM call_screening_logs WHERE accountKey = :accountKey ORDER BY timestampMs DESC, id DESC LIMIT :maxLogs)",
    )
    fun trimLogs(accountKey: String, maxLogs: Int)

    @Query(
        "DELETE FROM call_screening_logs WHERE accountKey = :accountKey AND action = 'BLOCKED' AND id NOT IN " +
            "(SELECT id FROM call_screening_logs WHERE accountKey = :accountKey AND action = 'BLOCKED' ORDER BY timestampMs DESC, id DESC LIMIT :maxLogs)",
    )
    fun trimBlockedLogs(accountKey: String, maxLogs: Int)

    @Query(
        "DELETE FROM call_screening_logs WHERE accountKey = :accountKey AND action != 'BLOCKED' AND id NOT IN " +
            "(SELECT id FROM call_screening_logs WHERE accountKey = :accountKey AND action != 'BLOCKED' ORDER BY timestampMs DESC, id DESC LIMIT :maxLogs)",
    )
    fun trimNonBlockedLogs(accountKey: String, maxLogs: Int)

    @Query(
        "DELETE FROM call_screening_logs WHERE accountKey = :accountKey AND action = 'BLOCKED' AND normalizedNumber = :normalizedNumber",
    )
    fun deleteBlockedLogsForNumber(accountKey: String, normalizedNumber: String): Int

    @Query(
        "DELETE FROM call_screening_logs WHERE accountKey = :accountKey AND action = 'BLOCKED' AND normalizedNumber = :normalizedNumber AND id IN (:ids)",
    )
    fun deleteBlockedLogsForNumberByIds(
        accountKey: String,
        normalizedNumber: String,
        ids: List<Long>,
    ): Int

    @Query(
        "DELETE FROM call_screening_logs WHERE accountKey = :accountKey AND action = 'BLOCKED' AND normalizedNumber = :normalizedNumber AND timestampMs <= :maxTimestampMs",
    )
    fun deleteBlockedLogsForNumberUpToTimestamp(
        accountKey: String,
        normalizedNumber: String,
        maxTimestampMs: Long,
    ): Int

    @Query(
        "DELETE FROM call_screening_logs WHERE accountKey = :accountKey AND action = 'BLOCKED'",
    )
    fun clearBlockedLogs(accountKey: String): Int

    @Query("DELETE FROM call_screening_logs WHERE accountKey = :accountKey")
    fun clearLogs(accountKey: String): Int

    @Query(
        "UPDATE call_screening_logs SET accountKey = :targetAccountKey WHERE accountKey = :sourceAccountKey",
    )
    fun reassignLogs(sourceAccountKey: String, targetAccountKey: String)

    @Query(
        "SELECT * FROM analyzed_calls WHERE accountKey = :accountKey ORDER BY sortTimestampMs DESC, id DESC LIMIT :limit",
    )
    fun getAnalyzedCalls(accountKey: String, limit: Int): List<AnalyzedCallEntity>

    @Query(
        "SELECT * FROM analyzed_calls WHERE accountKey = :accountKey AND id = :id LIMIT 1",
    )
    fun getAnalyzedCallById(accountKey: String, id: String): AnalyzedCallEntity?

    @Query(
        "SELECT * FROM analyzed_calls WHERE accountKey = :accountKey AND status = :status",
    )
    fun getAnalyzedCallsByStatus(accountKey: String, status: String): List<AnalyzedCallEntity>

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    fun upsertAnalyzedCall(entity: AnalyzedCallEntity)

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    fun upsertAnalyzedCalls(entities: List<AnalyzedCallEntity>)

    @Insert(onConflict = OnConflictStrategy.IGNORE)
    fun insertAnalyzedCallsIgnore(entities: List<AnalyzedCallEntity>)

    @Query("DELETE FROM analyzed_calls WHERE accountKey = :accountKey AND id = :id")
    fun deleteAnalyzedCallById(accountKey: String, id: String): Int

    @Query("DELETE FROM analyzed_calls WHERE accountKey = :accountKey")
    fun clearAnalyzedCalls(accountKey: String)

    @Query(
        "DELETE FROM analyzed_calls WHERE accountKey = :accountKey AND id NOT IN " +
            "(SELECT id FROM analyzed_calls WHERE accountKey = :accountKey ORDER BY sortTimestampMs DESC, id DESC LIMIT :maxEntries)",
    )
    fun trimAnalyzedCalls(accountKey: String, maxEntries: Int)

    @Query(
        "DELETE FROM analyzed_calls WHERE accountKey = :accountKey AND status != :analyzingStatus AND retentionTimestampMs < :cutoffMs",
    )
    fun pruneExpiredAnalyzedCalls(
        accountKey: String,
        analyzingStatus: String,
        cutoffMs: Long,
    ): Int

    @Query(
        "DELETE FROM analyzed_calls WHERE accountKey = :accountKey AND status != :analyzingStatus AND retentionTimestampMs < :cutoffMs AND id NOT IN (:excludedIds)",
    )
    fun pruneExpiredAnalyzedCallsExcluding(
        accountKey: String,
        analyzingStatus: String,
        cutoffMs: Long,
        excludedIds: List<String>,
    ): Int

    @Query(
        "INSERT OR IGNORE INTO analyzed_calls (accountKey, id, sortTimestampMs, retentionTimestampMs, status, recordJson) " +
            "SELECT :targetAccountKey, id, sortTimestampMs, retentionTimestampMs, status, recordJson " +
            "FROM analyzed_calls WHERE accountKey = :sourceAccountKey",
    )
    fun copyAnalyzedCalls(sourceAccountKey: String, targetAccountKey: String)

    @Query("SELECT processedKey FROM analyzed_call_processed_keys WHERE accountKey = :accountKey")
    fun getProcessedKeys(accountKey: String): List<String>

    @Insert(onConflict = OnConflictStrategy.IGNORE)
    fun insertProcessedKey(entity: AnalyzedCallProcessedKeyEntity)

    @Insert(onConflict = OnConflictStrategy.IGNORE)
    fun insertProcessedKeysIgnore(entities: List<AnalyzedCallProcessedKeyEntity>)

    @Query("DELETE FROM analyzed_call_processed_keys WHERE accountKey = :accountKey")
    fun clearProcessedKeys(accountKey: String)

    @Query(
        "INSERT OR IGNORE INTO analyzed_call_processed_keys (accountKey, processedKey, createdAtMs) " +
            "SELECT :targetAccountKey, processedKey, createdAtMs " +
            "FROM analyzed_call_processed_keys WHERE accountKey = :sourceAccountKey",
    )
    fun copyProcessedKeys(sourceAccountKey: String, targetAccountKey: String)
}
