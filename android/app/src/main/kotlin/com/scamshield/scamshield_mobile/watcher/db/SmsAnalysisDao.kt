package com.scamshield.scamshield_mobile.watcher.db

import androidx.room.Dao
import androidx.room.Insert
import androidx.room.OnConflictStrategy
import androidx.room.Query

@Dao
interface SmsAnalysisDao {
    @Query("SELECT * FROM sms_device_state WHERE id = 1 LIMIT 1")
    fun getDeviceState(): SmsDeviceStateEntity?

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    fun upsertDeviceState(state: SmsDeviceStateEntity)

    @Query(
        "SELECT * FROM watched_sms_senders WHERE accountKey = :accountKey ORDER BY createdAtMs DESC, canonicalSender ASC",
    )
    fun getWatchedSenders(accountKey: String): List<WatchedSmsSenderEntity>

    @Query(
        "SELECT * FROM watched_sms_senders WHERE accountKey = :accountKey AND canonicalSender = :canonicalSender LIMIT 1",
    )
    fun getWatchedSender(accountKey: String, canonicalSender: String): WatchedSmsSenderEntity?

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    fun upsertWatchedSender(entity: WatchedSmsSenderEntity)

    @Insert(onConflict = OnConflictStrategy.IGNORE)
    fun insertWatchedSenderIgnore(entity: WatchedSmsSenderEntity): Long

    @Query(
        "DELETE FROM watched_sms_senders WHERE accountKey = :accountKey AND canonicalSender = :canonicalSender",
    )
    fun deleteWatchedSender(accountKey: String, canonicalSender: String): Int

    @Query(
        "SELECT * FROM analyzed_sms_messages WHERE accountKey = :accountKey AND canonicalSender = :canonicalSender ORDER BY receivedAtMs ASC, id ASC",
    )
    fun getMessagesForSender(accountKey: String, canonicalSender: String): List<AnalyzedSmsEntity>

    @Query(
        "SELECT * FROM analyzed_sms_messages WHERE accountKey = :accountKey ORDER BY receivedAtMs DESC, id DESC",
    )
    fun getAllMessagesForAccount(accountKey: String): List<AnalyzedSmsEntity>

    @Query(
        "SELECT * FROM analyzed_sms_messages WHERE accountKey = :accountKey AND id = :id LIMIT 1",
    )
    fun getMessageById(accountKey: String, id: String): AnalyzedSmsEntity?

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    fun upsertMessage(entity: AnalyzedSmsEntity)

    @Query("DELETE FROM analyzed_sms_messages WHERE accountKey = :accountKey AND id = :id")
    fun deleteMessageById(accountKey: String, id: String): Int

    @Query(
        "DELETE FROM analyzed_sms_messages WHERE accountKey = :accountKey AND canonicalSender = :canonicalSender",
    )
    fun deleteMessagesForSender(accountKey: String, canonicalSender: String): Int

    @Query(
        "DELETE FROM analyzed_sms_messages WHERE accountKey = :accountKey AND id NOT IN " +
            "(SELECT id FROM analyzed_sms_messages WHERE accountKey = :accountKey ORDER BY receivedAtMs DESC, id DESC LIMIT :maxEntries)",
    )
    fun trimMessagesForAccount(accountKey: String, maxEntries: Int)

    @Query("SELECT * FROM sms_watcher_settings WHERE accountKey = :accountKey LIMIT 1")
    fun getSettings(accountKey: String): SmsWatcherSettingsEntity?

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    fun upsertSettings(entity: SmsWatcherSettingsEntity)

    @Query(
        "SELECT * FROM analyzed_sms_messages WHERE accountKey = :accountKey AND status = 'COMPLETED' AND updatedAtMs > :sinceMs ORDER BY updatedAtMs DESC, id DESC",
    )
    fun getCompletedMessagesSince(accountKey: String, sinceMs: Long): List<AnalyzedSmsEntity>

    @Query(
        "SELECT * FROM analyzed_sms_messages WHERE accountKey = :accountKey AND status = 'COMPLETED' AND updatedAtMs > :sinceMs AND updatedAtMs <= :untilMs ORDER BY updatedAtMs DESC, id DESC",
    )
    fun getCompletedMessagesInWindow(
        accountKey: String,
        sinceMs: Long,
        untilMs: Long,
    ): List<AnalyzedSmsEntity>

    @Query("UPDATE sms_watcher_settings SET lastDigestAtMs = :lastDigestAtMs WHERE accountKey = :accountKey")
    fun updateLastDigestAtMs(accountKey: String, lastDigestAtMs: Long): Int
}
