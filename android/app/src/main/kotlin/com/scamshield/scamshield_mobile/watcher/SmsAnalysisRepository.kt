package com.scamshield.scamshield_mobile.watcher

import android.content.Context
import com.scamshield.scamshield_mobile.sync.Outbox
import android.util.Log
import com.scamshield.scamshield_mobile.watcher.db.AnalyzedSmsEntity
import com.scamshield.scamshield_mobile.watcher.db.SmsAnalysisDao
import com.scamshield.scamshield_mobile.watcher.db.SmsAnalysisDatabase
import com.scamshield.scamshield_mobile.watcher.db.SmsDeviceStateEntity
import com.scamshield.scamshield_mobile.watcher.db.SmsWatcherSettingsEntity
import com.scamshield.scamshield_mobile.watcher.db.WatchedSmsSenderEntity
import java.util.concurrent.CopyOnWriteArrayList

data class SmsWatcherSettings(
    val smsEnabled: Boolean,
    val zaloEnabled: Boolean,
    val zaloWhitelist: List<String>,
    val autoUnwatchOnScam: Boolean = false,
    val notificationIntervalMinutes: Int = SmsNotificationInterval.ALL.minutes,
    val lastDigestAtMs: Long = 0L,
)

data class WatchedSenderInput(
    val sender: String,
    val displaySender: String = "",
    val contactName: String = "",
)

class SmsAnalysisRepository internal constructor(
    private val database: SmsAnalysisDatabase,
    private val clock: () -> Long = System::currentTimeMillis,
) {
    private val dao: SmsAnalysisDao = database.smsAnalysisDao()
    private val listeners = CopyOnWriteArrayList<() -> Unit>()

    fun addListener(listener: () -> Unit) {
        listeners.addIfAbsent(listener)
    }

    fun removeListener(listener: () -> Unit) {
        listeners.remove(listener)
    }

    internal fun notifyListeners() {
        for (listener in listeners) {
            listener.invoke()
        }
        for (listener in globalListeners) {
            listener.invoke()
        }
    }

    fun getActiveAccountKey(): String? {
        return try {
            normalizeAccountKey(dao.getDeviceState()?.activeAccountKey)
        } catch (error: Exception) {
            Log.w(TAG, "GET_ACTIVE_ACCOUNT_FAILED: ${error.message}")
            null
        }
    }

    fun setActiveAccount(accountKey: String?): Boolean {
        return try {
            val targetKey = normalizeAccountKey(accountKey)
            val now = clock()
            var changed = false
            database.runInTransaction {
                val existing = dao.getDeviceState()
                val previousKey = normalizeAccountKey(existing?.activeAccountKey)
                changed = previousKey != targetKey
                if (targetKey != null && dao.getSettings(targetKey) == null) {
                    dao.upsertSettings(
                        SmsWatcherSettingsEntity(
                            accountKey = targetKey,
                            smsEnabled = true,
                            zaloEnabled = false,
                            zaloWhitelistCsv = SmsWatcherSettingsEntity.DEFAULT_ZALO_WHITELIST_CSV,
                            updatedAtMs = now,
                        ),
                    )
                }
                if (existing == null || changed) {
                    dao.upsertDeviceState(
                        SmsDeviceStateEntity(
                            id = SmsDeviceStateEntity.SINGLETON_ID,
                            activeAccountKey = targetKey,
                            updatedAtMs = now,
                        ),
                    )
                }
            }
            if (changed) {
                notifyListeners()
            }
            true
        } catch (error: Exception) {
            Log.w(TAG, "SET_ACTIVE_ACCOUNT_FAILED: ${error.message}")
            false
        }
    }

    fun loadSettings(accountKey: String? = getActiveAccountKey()): SmsWatcherSettings {
        val key = normalizeAccountKey(accountKey)
            ?: return SmsWatcherSettings(
                smsEnabled = false,
                zaloEnabled = false,
                zaloWhitelist = emptyList(),
            )
        val stored = dao.getSettings(key)
        return if (stored == null) {
            SmsWatcherSettings(
                smsEnabled = true,
                zaloEnabled = false,
                zaloWhitelist = splitCsv(SmsWatcherSettingsEntity.DEFAULT_ZALO_WHITELIST_CSV),
            )
        } else {
            SmsWatcherSettings(
                smsEnabled = stored.smsEnabled,
                zaloEnabled = stored.zaloEnabled,
                zaloWhitelist = splitCsv(stored.zaloWhitelistCsv),
                autoUnwatchOnScam = stored.autoUnwatchOnScam,
                notificationIntervalMinutes = SmsNotificationInterval
                    .fromMinutes(stored.notificationIntervalMinutes)
                    .minutes,
                lastDigestAtMs = stored.lastDigestAtMs,
            )
        }
    }

    fun saveSettings(
        smsEnabled: Boolean,
        zaloEnabled: Boolean,
        zaloWhitelist: List<String>,
        autoUnwatchOnScam: Boolean? = null,
        notificationIntervalMinutes: Int? = null,
        accountKey: String? = getActiveAccountKey(),
    ): Boolean {
        return try {
            val key = normalizeAccountKey(accountKey) ?: return false
            val now = clock()
            val cleanedCsv = zaloWhitelist
                .map { it.trim() }
                .filter { it.isNotEmpty() }
                .distinct()
                .joinToString(",")
            database.runInTransaction {
                val old = dao.getSettings(key)
                val oldSmsEnabled = old?.smsEnabled ?: true
                val oldZaloEnabled = old?.zaloEnabled ?: false
                val oldAutoUnwatch = old?.autoUnwatchOnScam ?: false
                val oldInterval = SmsNotificationInterval.fromMinutes(old?.notificationIntervalMinutes).minutes
                val nextAutoUnwatch = autoUnwatchOnScam ?: oldAutoUnwatch
                val nextIntervalEnum = if (notificationIntervalMinutes != null) {
                    SmsNotificationInterval.fromMinutes(notificationIntervalMinutes)
                } else {
                    SmsNotificationInterval.fromMinutes(oldInterval)
                }
                val nextInterval = nextIntervalEnum.minutes
                val nextLastDigestAtMs = SmsNotificationInterval.resolveNextLastDigestAtMs(
                    oldIntervalMinutes = old?.notificationIntervalMinutes,
                    newIntervalMinutes = nextInterval,
                    oldLastDigestAtMs = old?.lastDigestAtMs ?: 0L,
                    nowMs = now,
                )
                if (oldSmsEnabled != smsEnabled) {
                    Outbox.write(database, key, "SETTINGS", "sms", if (smsEnabled) "1" else "0")
                }
                if (oldZaloEnabled != zaloEnabled) {
                    Outbox.write(database, key, "SETTINGS", "zalo", if (zaloEnabled) "1" else "0")
                }
                if (oldAutoUnwatch != nextAutoUnwatch) {
                    Outbox.write(database, key, "SETTINGS", "smsAutoUnwatch", if (nextAutoUnwatch) "1" else "0")
                }
                if (oldInterval != nextInterval) {
                    Outbox.write(database, key, "SETTINGS", "smsNotifyInterval", nextInterval.toString())
                }
                dao.upsertSettings(
                    SmsWatcherSettingsEntity(
                        accountKey = key,
                        smsEnabled = smsEnabled,
                        zaloEnabled = zaloEnabled,
                        zaloWhitelistCsv = cleanedCsv,
                        updatedAtMs = now,
                        autoUnwatchOnScam = nextAutoUnwatch,
                        notificationIntervalMinutes = nextInterval,
                        lastDigestAtMs = nextLastDigestAtMs,
                    ),
                )
            }
            notifyListeners()
            true
        } catch (error: Exception) {
            Log.w(TAG, "SAVE_SETTINGS_FAILED: ${error.message}")
            false
        }
    }

    fun getCompletedMessagesSince(
        sinceMs: Long,
        accountKey: String? = getActiveAccountKey(),
    ): List<AnalyzedSmsEntity> {
        val key = normalizeAccountKey(accountKey) ?: return emptyList()
        return dao.getCompletedMessagesSince(key, sinceMs)
    }

    fun claimCompletedMessagesForDigest(
        sinceMs: Long,
        untilMs: Long,
        accountKey: String,
    ): List<AnalyzedSmsEntity>? {
        return try {
            val key = normalizeAccountKey(accountKey) ?: return null
            val now = clock()
            var claimed: List<AnalyzedSmsEntity>? = null
            database.runInTransaction {
                if (dao.getDeviceState()?.activeAccountKey != key) {
                    return@runInTransaction
                }
                val messages = dao.getCompletedMessagesInWindow(key, sinceMs, untilMs)
                val existing = dao.getSettings(key)
                val nextWatermark = maxOf(existing?.lastDigestAtMs ?: 0L, untilMs)
                if (existing == null) {
                    dao.upsertSettings(
                        SmsWatcherSettingsEntity(
                            accountKey = key,
                            updatedAtMs = now,
                            lastDigestAtMs = nextWatermark,
                        ),
                    )
                } else {
                    dao.updateLastDigestAtMs(key, nextWatermark)
                }
                claimed = messages
            }
            claimed
        } catch (error: Exception) {
            Log.w(TAG, "CLAIM_DIGEST_MESSAGES_FAILED: ${error.message}")
            null
        }
    }

    fun updateLastDigestAtMs(
        timestampMs: Long,
        accountKey: String? = getActiveAccountKey(),
    ): Boolean {
        return try {
            val key = normalizeAccountKey(accountKey) ?: return false
            val now = clock()
            database.runInTransaction {
                val existing = dao.getSettings(key)
                if (existing == null) {
                    dao.upsertSettings(
                        SmsWatcherSettingsEntity(
                            accountKey = key,
                            updatedAtMs = now,
                            lastDigestAtMs = timestampMs,
                        ),
                    )
                } else {
                    dao.updateLastDigestAtMs(key, timestampMs)
                }
            }
            true
        } catch (error: Exception) {
            Log.w(TAG, "UPDATE_LAST_DIGEST_FAILED: ${error.message}")
            false
        }
    }

    fun addWatchedSenders(
        inputs: List<WatchedSenderInput>,
        accountKey: String? = getActiveAccountKey(),
    ): List<String> {
        val deduped = LinkedHashMap<String, Triple<String, String, String>>()
        for (input in inputs) {
            val rawCandidate = input.sender.ifBlank { input.displaySender }
            val sanitized = sanitizeWatchedSender(rawCandidate) ?: continue
            val canonical = sanitized.first
            val displaySource = input.displaySender.trim().replace(MULTI_SPACE_REGEX, " ")
            val effectiveDisplay = if (displaySource.isNotEmpty() && displaySource.length <= MAX_SENDER_LENGTH) {
                displaySource
            } else {
                sanitized.second
            }
            val cleanedContact = input.contactName.trim()
            val existing = deduped[canonical]
            if (existing == null) {
                deduped[canonical] = Triple(canonical, effectiveDisplay, cleanedContact)
            } else if (existing.third.isEmpty() && cleanedContact.isNotEmpty()) {
                deduped[canonical] = Triple(existing.first, existing.second, cleanedContact)
            }
        }
        if (deduped.isEmpty()) return emptyList()

        return try {
            val key = normalizeAccountKey(accountKey) ?: return emptyList()
            val now = clock()
            val addedCanonicals = ArrayList<String>()
            var changed = false
            database.runInTransaction {
                for ((canonical, entry) in deduped) {
                    val (_, display, contactName) = entry
                    val existing = dao.getWatchedSender(key, canonical)
                    if (existing == null) {
                        dao.upsertWatchedSender(
                            WatchedSmsSenderEntity(
                                accountKey = key,
                                canonicalSender = canonical,
                                displaySender = display,
                                contactName = contactName,
                                createdAtMs = now,
                                updatedAtMs = now,
                            ),
                        )
                        Outbox.write(database,key,"WATCH",canonical)
                        addedCanonicals.add(canonical)
                        changed = true
                    } else if (existing.contactName.isBlank() && contactName.isNotBlank()) {
                        dao.upsertWatchedSender(
                            existing.copy(
                                contactName = contactName,
                                updatedAtMs = now,
                            ),
                        )
                        changed = true
                    }
                }
            }
            if (changed) {
                notifyListeners()
            }
            addedCanonicals
        } catch (error: Exception) {
            Log.w(TAG, "ADD_WATCHED_SENDERS_FAILED: ${error.message}")
            emptyList()
        }
    }

    fun removeWatchedSender(
        canonicalSender: String,
        accountKey: String? = getActiveAccountKey(),
    ): Boolean {
        val canonical = MessageFilter.normalizeSender(canonicalSender)
            .ifEmpty { canonicalSender.trim() }
        if (canonical.isEmpty()) return false
        return try {
            val key = normalizeAccountKey(accountKey) ?: return false
            var deleted = false
            database.runInTransaction {
                if (canonical.startsWith("ZALO:", ignoreCase = true)) {
                    deleted = deleteZaloSenderInTransaction(key, canonical)
                } else {
                    deleted = dao.deleteWatchedSender(key, canonical) > 0
                    if (deleted) Outbox.write(database, key, "WATCH", canonical, deleted = true)
                }
            }
            if (deleted) {
                notifyListeners()
            }
            deleted
        } catch (error: Exception) {
            Log.w(TAG, "REMOVE_WATCHED_SENDER_FAILED: ${error.message}")
            false
        }
    }

    fun deleteMessagesForSender(
        canonicalSender: String,
        accountKey: String? = getActiveAccountKey(),
        maxReceivedAtMs: Long? = null,
    ): Boolean {
        val canonical = MessageFilter.normalizeSender(canonicalSender)
            .ifEmpty { canonicalSender.trim() }
        if (canonical.isEmpty()) return false
        return try {
            val key = normalizeAccountKey(accountKey) ?: return false
            var deleted = false
            database.runInTransaction {
                if (canonical.startsWith("ZALO:", ignoreCase = true)) {
                    deleted = deleteZaloSenderInTransaction(key, canonical, maxReceivedAtMs)
                } else {
                    val smsMessages = dao.getMessagesForSender(key, canonical)
                        .filter { msg ->
                            msg.source != AnalyzedSmsEntity.SOURCE_ZALO &&
                                (maxReceivedAtMs == null || msg.receivedAtMs <= maxReceivedAtMs)
                        }
                    var deletedCount = 0
                    for (msg in smsMessages) {
                        queueDeletion(key, msg)
                        deletedCount += dao.deleteMessageById(key, msg.id)
                    }
                    deleted = deletedCount > 0
                }
            }
            if (deleted) {
                notifyListeners()
            }
            deleted
        } catch (error: Exception) {
            Log.w(TAG, "DELETE_MESSAGES_FOR_SENDER_FAILED: ${error.message}")
            false
        }
    }

    private fun deleteZaloSenderInTransaction(
        key: String,
        canonical: String,
        maxReceivedAtMs: Long? = null,
    ): Boolean {
        val prefixedMessages = dao.getMessagesForSender(key, canonical)
        val prefixedToDelete = if (maxReceivedAtMs == null) {
            prefixedMessages
        } else {
            prefixedMessages.filter { it.receivedAtMs <= maxReceivedAtMs }
        }
        var deletedPrefixed = 0
        for (msg in prefixedToDelete) {
            queueDeletion(key, msg)
            deletedPrefixed += dao.deleteMessageById(key, msg.id)
        }
        val legacyCanonical = canonical.substring(5).trim()
        var deletedLegacy = 0
        var hasRemainingLegacy = false
        if (legacyCanonical.isNotEmpty()) {
            val legacyZalo = dao.getMessagesForSender(key, legacyCanonical)
                .filter { it.source == AnalyzedSmsEntity.SOURCE_ZALO }
            for (msg in legacyZalo) {
                if (maxReceivedAtMs == null || msg.receivedAtMs <= maxReceivedAtMs) {
                    queueDeletion(key, msg)
                    deletedLegacy += dao.deleteMessageById(key, msg.id)
                } else {
                    hasRemainingLegacy = true
                }
            }
        }
        val hasRemainingPrefixed = prefixedMessages.size > prefixedToDelete.size
        val deletedWatched = if (!hasRemainingPrefixed && !hasRemainingLegacy) {
            dao.deleteWatchedSender(key, canonical)
        } else {
            0
        }
        return deletedPrefixed > 0 || deletedLegacy > 0 || deletedWatched > 0
    }

    fun isWatchedSmsSender(
        sender: String,
        accountKey: String? = getActiveAccountKey(),
    ): WatchedSmsSenderEntity? {
        val key = normalizeAccountKey(accountKey) ?: return null
        val canonical = MessageFilter.normalizeSender(sender)
        if (canonical.isEmpty()) return null
        return dao.getWatchedSender(key, canonical)
    }

    fun getWatchedSenderSummaries(
        accountKey: String? = getActiveAccountKey(),
    ): List<Map<String, Any?>> {
        val key = normalizeAccountKey(accountKey) ?: return emptyList()
        val active = dao.getWatchedSenders(key)
        val allMessages = dao.getAllMessagesForAccount(key)
        val smsMessagesBySender = allMessages
            .filter { it.source != AnalyzedSmsEntity.SOURCE_ZALO }
            .groupBy { it.canonicalSender }
        val zaloMessagesBySender = allMessages
            .filter { it.source == AnalyzedSmsEntity.SOURCE_ZALO }
            .groupBy { canonicalizeZaloSender(it.canonicalSender.ifBlank { it.rawSender }) }
            .filterKeys { it.isNotEmpty() }

        val activeKeys = active.map { it.canonicalSender }.toSet()
        val watched = active + (smsMessagesBySender.keys - activeKeys).map { sender ->
            val msg = smsMessagesBySender.getValue(sender).first()
            WatchedSmsSenderEntity(key,sender,msg.rawSender,"",msg.receivedAtMs,msg.updatedAtMs)
        }
        if (watched.isEmpty() && zaloMessagesBySender.isEmpty()) return emptyList()

        data class SummaryRow(
            val sortKeyMs: Long,
            val canonicalSender: String,
            val map: Map<String, Any?>,
        )

        val smsRows = watched.map { sender ->
            val messages = smsMessagesBySender[sender.canonicalSender].orEmpty()
            val latest = messages.maxWithOrNull(
                compareBy<AnalyzedSmsEntity> { it.receivedAtMs }
                    .thenBy { it.updatedAtMs }
                    .thenBy { it.id },
            )
            val scamCount = messages.count { msg ->
                msg.status == AnalyzedSmsEntity.STATUS_COMPLETED &&
                    MessageFilter.isHighRiskVerdict(msg.verdict)
            }
            val unanalyzedCount = messages.count { msg ->
                msg.status != AnalyzedSmsEntity.STATUS_COMPLETED
            }
            val hasAnalyzing = messages.any { msg ->
                msg.status == AnalyzedSmsEntity.STATUS_ANALYZING
            }
            val latestTimestampMs = latest?.receivedAtMs ?: 0L
            SummaryRow(
                sortKeyMs = maxOf(latestTimestampMs, sender.createdAtMs),
                canonicalSender = sender.canonicalSender,
                map = mapOf(
                    "source" to AnalyzedSmsEntity.SOURCE_SMS,
                    "isWatched" to (sender.canonicalSender in activeKeys),
                    "canonicalSender" to sender.canonicalSender,
                    "displaySender" to sender.displaySender,
                    "rawSender" to sender.displaySender,
                    "contactName" to sender.contactName,
                    "createdAtMs" to sender.createdAtMs,
                    "addedAtMs" to sender.createdAtMs,
                    "updatedAtMs" to sender.updatedAtMs,
                    "messageCount" to messages.size,
                    "latestMessageId" to latest?.id,
                    "latestBody" to latest?.body,
                    "latestTimestampMs" to latestTimestampMs,
                    "latestStatus" to latest?.status,
                    "latestVerdict" to latest?.verdict?.ifBlank { null },
                    "scamCount" to scamCount,
                    "unanalyzedCount" to unanalyzedCount,
                    "hasAnalyzing" to hasAnalyzing,
                ),
            )
        }

        val zaloRows = zaloMessagesBySender.mapNotNull { (canonical, messages) ->
            val latest = messages.maxWithOrNull(
                compareBy<AnalyzedSmsEntity> { it.receivedAtMs }
                    .thenBy { it.updatedAtMs }
                    .thenBy { it.id },
            ) ?: return@mapNotNull null
            val earliest = messages.minWithOrNull(
                compareBy<AnalyzedSmsEntity> { it.receivedAtMs }
                    .thenBy { it.updatedAtMs }
                    .thenBy { it.id },
            ) ?: latest
            val displayName = latest.rawSender.trim().ifBlank { "Zalo" }
            val scamCount = messages.count { msg ->
                msg.status == AnalyzedSmsEntity.STATUS_COMPLETED &&
                    MessageFilter.isHighRiskVerdict(msg.verdict)
            }
            val unanalyzedCount = messages.count { msg ->
                msg.status != AnalyzedSmsEntity.STATUS_COMPLETED
            }
            val hasAnalyzing = messages.any { msg ->
                msg.status == AnalyzedSmsEntity.STATUS_ANALYZING
            }
            val latestTimestampMs = latest.receivedAtMs
            SummaryRow(
                sortKeyMs = maxOf(latestTimestampMs, earliest.receivedAtMs),
                canonicalSender = canonical,
                map = mapOf(
                    "source" to AnalyzedSmsEntity.SOURCE_ZALO,
                    "canonicalSender" to canonical,
                    "displaySender" to displayName,
                    "rawSender" to displayName,
                    "contactName" to "",
                    "createdAtMs" to earliest.receivedAtMs,
                    "addedAtMs" to earliest.receivedAtMs,
                    "updatedAtMs" to latest.updatedAtMs,
                    "messageCount" to messages.size,
                    "latestMessageId" to latest.id,
                    "latestBody" to latest.body,
                    "latestTimestampMs" to latestTimestampMs,
                    "latestStatus" to latest.status,
                    "latestVerdict" to latest.verdict.ifBlank { null },
                    "scamCount" to scamCount,
                    "unanalyzedCount" to unanalyzedCount,
                    "hasAnalyzing" to hasAnalyzing,
                ),
            )
        }

        return (smsRows + zaloRows)
            .sortedWith(
                compareByDescending<SummaryRow> { it.sortKeyMs }
                    .thenBy { it.canonicalSender },
            )
            .map { it.map }
    }

    fun upsertAnalyzedSms(
        entity: AnalyzedSmsEntity,
        maxEntriesPerAccount: Int = MAX_ANALYZED_SMS_PER_ACCOUNT,
    ): Boolean {
        return try {
            val key = normalizeAccountKey(entity.accountKey) ?: return false
            val normalizedEntity = if (entity.accountKey == key) entity else entity.copy(accountKey = key)
            database.runInTransaction {
                saveAnalysis(normalizedEntity)
                if (maxEntriesPerAccount > 0) {
                    dao.trimMessagesForAccount(key, maxEntriesPerAccount)
                }
            }
            notifyListeners()
            true
        } catch (error: Exception) {
            Log.w(TAG, "UPSERT_ANALYZED_SMS_FAILED: ${error.message}")
            false
        }
    }

    fun updateMessageIfPresent(entity: AnalyzedSmsEntity): Boolean {
        return try {
            val key = normalizeAccountKey(entity.accountKey) ?: return false
            val normalizedEntity = if (entity.accountKey == key) entity else entity.copy(accountKey = key)
            var updated = false
            database.runInTransaction {
                if (dao.getMessageById(key, normalizedEntity.id) != null) {
                    saveAnalysis(normalizedEntity)
                    updated = true
                }
            }
            if (updated) {
                notifyListeners()
            }
            updated
        } catch (error: Exception) {
            Log.w(TAG, "UPDATE_MESSAGE_IF_PRESENT_FAILED: ${error.message}")
            false
        }
    }

    fun recoverInterruptedAnalyses(
        accountKey: String? = getActiveAccountKey(),
        activeIds: Set<String> = emptySet(),
    ): Int {
        return try {
            val key = normalizeAccountKey(accountKey) ?: return 0
            val now = clock()
            var recoveredCount = 0
            database.runInTransaction {
                val interrupted = dao.getAllMessagesForAccount(key).filter { msg ->
                    msg.status == AnalyzedSmsEntity.STATUS_ANALYZING && msg.id !in activeIds
                }
                for (msg in interrupted) {
                    dao.upsertMessage(
                        msg.copy(
                            status = AnalyzedSmsEntity.STATUS_FAILED,
                            errorType = AnalyzedSmsEntity.ERROR_TYPE_ANALYSIS,
                            errorMessage = INTERRUPTED_ANALYSIS_ERROR_MESSAGE,
                            updatedAtMs = now,
                        ),
                    )
                    recoveredCount += 1
                }
            }
            if (recoveredCount > 0) {
                notifyListeners()
            }
            recoveredCount
        } catch (error: Exception) {
            Log.w(TAG, "RECOVER_INTERRUPTED_ANALYSES_FAILED: ${error.message}")
            0
        }
    }

    fun getMessagesForSender(
        canonicalSender: String,
        accountKey: String? = getActiveAccountKey(),
    ): List<AnalyzedSmsEntity> {
        val key = normalizeAccountKey(accountKey) ?: return emptyList()
        val canonical = MessageFilter.normalizeSender(canonicalSender)
            .ifEmpty { canonicalSender.trim() }
        if (canonical.isEmpty()) return emptyList()
        if (canonical.startsWith("ZALO:", ignoreCase = true)) {
            val prefixed = dao.getMessagesForSender(key, canonical)
            val legacyCanonical = canonical.substring(5).trim()
            val legacy = if (legacyCanonical.isNotEmpty()) {
                dao.getMessagesForSender(key, legacyCanonical)
                    .filter { it.source == AnalyzedSmsEntity.SOURCE_ZALO }
            } else {
                emptyList()
            }
            if (legacy.isEmpty()) return prefixed
            return (prefixed + legacy)
                .distinctBy { it.id }
                .sortedWith(compareBy<AnalyzedSmsEntity> { it.receivedAtMs }.thenBy { it.id })
        }
        return dao.getMessagesForSender(key, canonical)
            .filter { it.source != AnalyzedSmsEntity.SOURCE_ZALO }
    }

    private fun canonicalizeZaloSender(rawOrCanonical: String): String {
        val trimmed = rawOrCanonical.trim()
        val withoutPrefix = if (trimmed.startsWith("ZALO:", ignoreCase = true)) {
            trimmed.substring(5).trim()
        } else {
            trimmed
        }
        val normalized = MessageFilter.normalizeSender(withoutPrefix).ifEmpty { withoutPrefix }
        return if (normalized.isEmpty()) "" else "ZALO:$normalized"
    }

    fun getMessageById(
        id: String,
        accountKey: String? = getActiveAccountKey(),
    ): AnalyzedSmsEntity? {
        val key = normalizeAccountKey(accountKey) ?: return null
        val trimmedId = id.trim()
        if (trimmedId.isEmpty()) return null
        return dao.getMessageById(key, trimmedId)
    }

    private fun saveAnalysis(msg: AnalyzedSmsEntity) {
        dao.upsertMessage(msg)
        if (msg.status == AnalyzedSmsEntity.STATUS_COMPLETED && msg.checkId.isNotBlank())
            Outbox.write(database,msg.accountKey,"MESSAGE",msg.checkId,msg.source + ":" + msg.canonicalSender,
                occurred=msg.receivedAtMs,localId=msg.id)
    }

    private fun queueDeletion(key: String, msg: AnalyzedSmsEntity) {
        val sql = database.openHelper.writableDatabase
        if (sql.query("SELECT 1 FROM sync_entries WHERE accountKey=? AND kind='MESSAGE' AND itemKey=?",
                arrayOf(key,msg.checkId)).use { it.moveToFirst() })
            Outbox.write(database,key,"MESSAGE",msg.checkId,deleted=true,localId=msg.id)
    }

    fun deleteAnalyzedSms(
        id: String,
        accountKey: String? = getActiveAccountKey(),
    ): Boolean {
        val trimmedId = id.trim()
        if (trimmedId.isEmpty()) return false
        return try {
            val key = normalizeAccountKey(accountKey) ?: return false
            var deleted = 0
            database.runInTransaction {
                dao.getMessageById(key,trimmedId)?.let { msg ->
                    queueDeletion(key,msg)
                }
                deleted = dao.deleteMessageById(key, trimmedId)
            }
            if (deleted > 0) {
                notifyListeners()
            }
            deleted > 0
        } catch (error: Exception) {
            Log.w(TAG, "DELETE_ANALYZED_SMS_FAILED: ${error.message}")
            false
        }
    }

    fun toRecordMap(entity: AnalyzedSmsEntity): Map<String, Any?> = mapOf(
        "id" to entity.id,
        "canonicalSender" to entity.canonicalSender,
        "rawSender" to entity.rawSender,
        "source" to entity.source,
        "body" to entity.body,
        "receivedAtMs" to entity.receivedAtMs,
        "status" to entity.status,
        "verdict" to entity.verdict,
        "riskScore" to entity.riskScore,
        "tierExecuted" to entity.tierExecuted,
        "scamType" to entity.scamType,
        "summary" to entity.summary,
        "safetyGuidance" to entity.safetyGuidance,
        "decidedByStage" to entity.decidedByStage,
        "checkId" to entity.checkId,
        "reasonsJson" to entity.reasonsJson,
        "aiDetailsJson" to entity.aiDetailsJson,
        "localLatencyMs" to entity.localLatencyMs,
        "errorType" to entity.errorType,
        "errorMessage" to entity.errorMessage,
        "updatedAtMs" to entity.updatedAtMs,
    )

    companion object {
        private const val TAG = "ScamShieldSmsRepo"
        const val MAX_ANALYZED_SMS_PER_ACCOUNT = 500
        const val MIN_SENDER_ALNUM_CHARS = 2
        const val MAX_SENDER_LENGTH = 40
        const val INTERRUPTED_ANALYSIS_ERROR_MESSAGE =
            "Quá trình phân tích bị gián đoạn khi ứng dụng dừng. Chạm Phân tích lại để tiếp tục."
        private val MULTI_SPACE_REGEX = Regex("""\s+""")

        fun normalizeAccountKey(raw: String?): String? {
            val trimmed = raw?.trim().orEmpty()
            return trimmed.ifEmpty { null }
        }

        fun sanitizeWatchedSender(raw: String?): Pair<String, String>? {
            val display = raw?.trim()?.replace(MULTI_SPACE_REGEX, " ").orEmpty()
            if (display.isEmpty() || display.length > MAX_SENDER_LENGTH) return null
            if (display.any { it.isISOControl() } || display.contains(':')) return null
            val canonical = MessageFilter.normalizeSender(display)
            if (canonical.isEmpty() || canonical.length > MAX_SENDER_LENGTH) return null
            if (canonical.count { it.isLetterOrDigit() } < MIN_SENDER_ALNUM_CHARS) return null
            return canonical to display
        }

        private fun splitCsv(raw: String): List<String> {
            return raw.split(",", "\n")
                .map { it.trim() }
                .filter { it.isNotEmpty() }
        }

        private val globalListeners = CopyOnWriteArrayList<() -> Unit>()

        fun addGlobalListener(listener: () -> Unit) {
            globalListeners.addIfAbsent(listener)
        }

        fun removeGlobalListener(listener: () -> Unit) {
            globalListeners.remove(listener)
        }

        @Volatile
        private var instance: SmsAnalysisRepository? = null

        @Volatile
        private var testOverride: SmsAnalysisRepository? = null

        internal fun setInstanceForTesting(repository: SmsAnalysisRepository?) {
            testOverride = repository
        }

        fun getInstance(context: Context): SmsAnalysisRepository {
            testOverride?.let { return it }
            return instance ?: synchronized(this) {
                testOverride?.let { return it }
                instance ?: SmsAnalysisRepository(
                    database = SmsAnalysisDatabase.getInstance(context.applicationContext),
                ).also { instance = it }
            }
        }
    }
}
