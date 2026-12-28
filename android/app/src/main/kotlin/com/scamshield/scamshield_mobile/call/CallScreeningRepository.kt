package com.scamshield.scamshield_mobile.call

import android.content.Context
import com.scamshield.scamshield_mobile.sync.Outbox
import android.util.Log
import com.scamshield.scamshield_mobile.call.db.AnalyzedCallEntity
import com.scamshield.scamshield_mobile.call.db.AnalyzedCallProcessedKeyEntity
import com.scamshield.scamshield_mobile.call.db.BlockedNumberEntity
import com.scamshield.scamshield_mobile.call.db.CallScreeningDao
import com.scamshield.scamshield_mobile.call.db.CallScreeningDatabase
import com.scamshield.scamshield_mobile.call.db.CallScreeningLogEntity
import com.scamshield.scamshield_mobile.call.db.CallScreeningSettingsEntity
import com.scamshield.scamshield_mobile.call.db.DeviceCallScreeningStateEntity
import com.scamshield.scamshield_mobile.notifications.ScamShieldNotificationPublisher
import com.scamshield.scamshield_mobile.voip.AnalyzedCallRecord
import com.scamshield.scamshield_mobile.voip.AnalyzedCallStore
import com.scamshield.scamshield_mobile.voip.PostCallConfigStore
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID
import java.util.concurrent.CopyOnWriteArrayList

class CallScreeningRepository internal constructor(
    context: Context,
    private val database: CallScreeningDatabase,
    private val legacyPrefsName: String = LegacyCallScreeningImporter.LEGACY_PREFS_NAME,
    private val legacyAnalyzedPrefsName: String = LEGACY_ANALYZED_V3_PREFS_NAME,
    private val legacyAnalyzedV2PrefsName: String = LEGACY_ANALYZED_V2_PREFS_NAME,
    private val clock: () -> Long = System::currentTimeMillis,
    private val onExpiredAnalyzedCallsPruned: (deletedCount: Int, ttlDays: Int) -> Unit = { count, ttlDays ->
        ScamShieldNotificationPublisher.postHistoryPruned(context.applicationContext, count, ttlDays)
    },
) {
    private val appContext = context.applicationContext
    private val dao: CallScreeningDao = database.callScreeningDao()
    private val listeners = CopyOnWriteArrayList<() -> Unit>()
    private val importLock = Any()

    @Volatile
    private var importCompleted = false

    internal fun ensureInitialized() {
        if (importCompleted) return
        synchronized(importLock) {
            if (importCompleted) return
            LegacyCallScreeningImporter.importIfNeeded(
                context = appContext,
                database = database,
                legacyPrefsName = legacyPrefsName,
                clock = clock,
            )
            ensureLegacyAnalyzedImported(
                legacyPrefsName = legacyAnalyzedPrefsName,
                legacyV2PrefsName = legacyAnalyzedV2PrefsName,
            )
            importCompleted = true
        }
    }

    internal fun ensureLegacyAnalyzedImported(
        legacyPrefsName: String = legacyAnalyzedPrefsName,
        legacyV2PrefsName: String = legacyAnalyzedV2PrefsName,
    ) {
        if (dao.getDeviceState()?.legacyAnalyzedImportCompleted == true) return
        val now = clock()
        val unassigned = CallScreeningDatabase.UNASSIGNED_ACCOUNT_KEY
        val (records, processedKeys) = readLegacyAnalyzedPayload(legacyPrefsName, legacyV2PrefsName, now)

        database.runInTransaction {
            val existingState = dao.getDeviceState()
            if (existingState?.legacyAnalyzedImportCompleted == true) return@runInTransaction

            if (records.isNotEmpty()) {
                dao.insertAnalyzedCallsIgnore(records.map { toAnalyzedCallEntity(unassigned, it) })
                dao.trimAnalyzedCalls(unassigned, MAX_ANALYZED_CALLS)
            }
            if (processedKeys.isNotEmpty()) {
                dao.insertProcessedKeysIgnore(
                    processedKeys
                        .filter { it.isNotBlank() }
                        .map { key ->
                            AnalyzedCallProcessedKeyEntity(
                                accountKey = unassigned,
                                processedKey = key,
                                createdAtMs = now,
                            )
                        },
                )
            }
            dao.upsertDeviceState(
                (existingState ?: DeviceCallScreeningStateEntity()).copy(
                    legacyAnalyzedImportCompleted = true,
                    legacyAnalyzedImportedAtMs = now,
                    updatedAtMs = now,
                ),
            )
        }
    }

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
        ensureInitialized()
        return normalizeAccountKey(dao.getDeviceState()?.activeAccountKey)
    }

    fun setActiveAccount(rawAccountKey: String?): Boolean {
        return try {
            ensureInitialized()
            val targetKey = normalizeAccountKey(rawAccountKey)
            val now = clock()
            var previousKey: String? = null
            var changed = false
            var prunedCount = 0
            var prunedTtlDays = CallScreeningSettingsEntity.DEFAULT_ANALYZED_HISTORY_TTL_DAYS

            AnalyzedCallStore.withStateLock {
                database.runInTransaction {
                    val state = dao.getDeviceState() ?: DeviceCallScreeningStateEntity()
                    previousKey = normalizeAccountKey(state.activeAccountKey)
                    val unassigned = CallScreeningDatabase.UNASSIGNED_ACCOUNT_KEY
                    if (previousKey != null && previousKey != targetKey) {
                        AnalyzedCallStore.revokeActiveAttemptsForAccountLocked(previousKey)
                    }

                    var nextScreeningClaimed = state.unassignedScreeningClaimed
                    var nextAnalyzedClaimed = state.unassignedAnalyzedClaimed
                    var claimedAny = false

                    if (targetKey != null) {
                        if (!nextScreeningClaimed) {
                            val numbers = dao.getBlockedRows(unassigned).map { it.copy(accountKey = targetKey) }
                            dao.insertBlockedNumbersIgnore(numbers).forEachIndexed { index, rowId ->
                                if (rowId != -1L) {
                                    val number = numbers[index]
                                    Outbox.seedClaim(database, targetKey, "BLOCK", number.canonicalNumber, number.updatedAtMs)
                                }
                            }
                            dao.deleteAllBlockedNumbers(unassigned)
                            val settings = dao.getSettings(unassigned)?.copy(accountKey = targetKey)
                            if (settings != null && dao.insertSettingsIgnore(settings) != -1L) {
                                if (!settings.enabled) {
                                    Outbox.seedClaim(database, targetKey, "SETTINGS", "calls", settings.updatedAtMs, "0")
                                }
                                if (settings.autoBlockOnScam) {
                                    Outbox.seedClaim(database, targetKey, "SETTINGS", "callAutoBlock", settings.updatedAtMs, "1")
                                }
                                if (settings.analyzedHistoryTtlDays != CallScreeningSettingsEntity.DEFAULT_ANALYZED_HISTORY_TTL_DAYS) {
                                    Outbox.seedClaim(database, targetKey, "TTL", "days", settings.updatedAtMs,
                                        settings.analyzedHistoryTtlDays.toString())
                                }
                            }
                            dao.deleteSettings(unassigned)
                            dao.reassignLogs(unassigned, targetKey)
                            dao.trimBlockedLogs(targetKey, MAX_BLOCKED_LOGS)
                            dao.trimNonBlockedLogs(targetKey, MAX_LOGS)
                            nextScreeningClaimed = true
                            claimedAny = true
                        }
                        if (!nextAnalyzedClaimed) {
                            dao.copyAnalyzedCalls(unassigned, targetKey)
                            dao.clearAnalyzedCalls(unassigned)
                            dao.trimAnalyzedCalls(targetKey, MAX_ANALYZED_CALLS)
                            dao.copyProcessedKeys(unassigned, targetKey)
                            dao.clearProcessedKeys(unassigned)
                            nextAnalyzedClaimed = true
                            claimedAny = true
                        }
                        val existingSettings = dao.getSettings(targetKey)
                        val ttlDays = if (existingSettings == null) {
                            dao.upsertSettings(
                                CallScreeningSettingsEntity(
                                    accountKey = targetKey,
                                    enabled = true,
                                    analyzedHistoryTtlDays = CallScreeningSettingsEntity.DEFAULT_ANALYZED_HISTORY_TTL_DAYS,
                                    updatedAtMs = now,
                                ),
                            )
                            CallScreeningSettingsEntity.DEFAULT_ANALYZED_HISTORY_TTL_DAYS
                        } else {
                            CallScreeningSettingsEntity.clampHistoryTtlDays(existingSettings.analyzedHistoryTtlDays)
                        }
                        val activeIds = if (previousKey == targetKey) {
                            AnalyzedCallStore.activeRecordIdsForAccountLocked(targetKey)
                        } else {
                            emptySet()
                        }
                        prunedTtlDays = ttlDays
                        prunedCount = pruneExpiredAnalyzedCallsLocked(targetKey, ttlDays, activeIds, now)
                    }

                    changed = previousKey != targetKey || claimedAny
                    if (previousKey != targetKey ||
                        nextScreeningClaimed != state.unassignedScreeningClaimed ||
                        nextAnalyzedClaimed != state.unassignedAnalyzedClaimed
                    ) {
                        dao.upsertDeviceState(
                            state.copy(
                                activeAccountKey = targetKey,
                                unassignedScreeningClaimed = nextScreeningClaimed,
                                unassignedAnalyzedClaimed = nextAnalyzedClaimed,
                                updatedAtMs = now,
                            ),
                        )
                    }
                }
            }

            if (previousKey != targetKey) {
                try {
                    PostCallConfigStore.updateLastStatus(appContext, "Chưa quét bản ghi âm nào.")
                } catch (error: Exception) {
                    Log.w(TAG, "RESET_LAST_SCAN_STATUS_FAILED: ${error.message}")
                }
                try {
                    AnalyzedCallStore.onActiveAccountChanged(
                        context = appContext,
                        previousAccountKey = previousKey,
                        newAccountKey = targetKey,
                        repository = this,
                        nowMs = now,
                    )
                } catch (error: Exception) {
                    Log.w(TAG, "ACCOUNT_SWITCH_RECOVERY_FAILED: ${error.message}")
                }
            }
            notifyExpiredPrunedIfNeeded(prunedCount, prunedTtlDays)
            if (changed) {
                notifyListeners()
            }
            true
        } catch (error: Exception) {
            Log.w(TAG, "SET_ACTIVE_ACCOUNT_FAILED: ${error.message}")
            false
        }
    }

    fun loadConfig(accountKey: String? = getActiveAccountKey()): CallScreenConfig {
        ensureInitialized()
        val key = normalizeAccountKey(accountKey)
            ?: return CallScreenConfig(enabled = false, blacklist = emptyList())
        val enabled = dao.getSettings(key)?.enabled ?: true
        val blacklist = dao.getAllBlockedNumbers(key)
        return CallScreenConfig(enabled = enabled, blacklist = blacklist)
    }

    fun isAutoBlockOnScamEnabled(accountKey: String? = getActiveAccountKey()): Boolean {
        ensureInitialized()
        val key = normalizeAccountKey(accountKey) ?: return false
        return dao.getSettings(key)?.autoBlockOnScam ?: false
    }

    fun setAutoBlockOnScam(
        enabled: Boolean,
        accountKey: String? = getActiveAccountKey(),
    ): Boolean {
        return try {
            ensureInitialized()
            val key = normalizeAccountKey(accountKey) ?: return false
            val now = clock()
            database.runInTransaction {
                val existingSettings = dao.getSettings(key)
                val currentAutoBlock = existingSettings?.autoBlockOnScam ?: false
                if (currentAutoBlock != enabled) {
                    Outbox.write(database, key, "SETTINGS", "callAutoBlock", if (enabled) "1" else "0")
                }
                val ttlDays = CallScreeningSettingsEntity.clampHistoryTtlDays(
                    existingSettings?.analyzedHistoryTtlDays
                        ?: CallScreeningSettingsEntity.DEFAULT_ANALYZED_HISTORY_TTL_DAYS,
                )
                dao.upsertSettings(
                    CallScreeningSettingsEntity(
                        accountKey = key,
                        enabled = existingSettings?.enabled ?: true,
                        analyzedHistoryTtlDays = ttlDays,
                        updatedAtMs = now,
                        autoBlockOnScam = enabled,
                    ),
                )
            }
            notifyListeners()
            true
        } catch (error: Exception) {
            Log.w(TAG, "SET_AUTO_BLOCK_ON_SCAM_FAILED: ${error.message}")
            false
        }
    }

    fun isNumberBlocked(
        rawNumber: String,
        accountKey: String? = getActiveAccountKey(),
    ): Boolean {
        ensureInitialized()
        val key = normalizeAccountKey(accountKey) ?: return false
        val canonical = CallNumberMatcher.normalize(rawNumber)
        if (canonical.isEmpty()) return false
        return dao.isNumberBlocked(key, canonical)
    }

    fun getAnalyzedHistoryTtlDays(accountKey: String? = getActiveAccountKey()): Int {
        ensureInitialized()
        val key = normalizeAccountKey(accountKey)
            ?: return CallScreeningSettingsEntity.DEFAULT_ANALYZED_HISTORY_TTL_DAYS
        val stored = dao.getSettings(key)?.analyzedHistoryTtlDays
            ?: CallScreeningSettingsEntity.DEFAULT_ANALYZED_HISTORY_TTL_DAYS
        return CallScreeningSettingsEntity.clampHistoryTtlDays(stored)
    }

    fun setAnalyzedHistoryTtlDays(
        days: Int,
        accountKey: String? = getActiveAccountKey(),
    ): Boolean {
        return try {
            ensureInitialized()
            val key = normalizeAccountKey(accountKey) ?: return false
            val clamped = CallScreeningSettingsEntity.clampHistoryTtlDays(days)
            val now = clock()
            var prunedCount = 0
            AnalyzedCallStore.withStateLock {
                val activeIds = AnalyzedCallStore.activeRecordIdsForAccountLocked(key)
                database.runInTransaction {
                    val existingSettings = dao.getSettings(key)
                    if ((existingSettings?.analyzedHistoryTtlDays ?: 10) != clamped)
                        Outbox.write(database,key,"TTL","days",clamped.toString())
                    dao.upsertSettings(
                        CallScreeningSettingsEntity(
                            accountKey = key,
                            enabled = existingSettings?.enabled ?: true,
                            analyzedHistoryTtlDays = clamped,
                            updatedAtMs = now,
                            autoBlockOnScam = existingSettings?.autoBlockOnScam ?: false,
                        ),
                    )
                    prunedCount = pruneExpiredAnalyzedCallsLocked(key, clamped, activeIds, now)
                }
            }
            notifyExpiredPrunedIfNeeded(prunedCount, clamped)
            notifyListeners()
            true
        } catch (error: Exception) {
            Log.w(TAG, "SET_HISTORY_TTL_FAILED: ${error.message}")
            false
        }
    }

    fun saveConfig(enabled: Boolean, blacklist: List<String>): Boolean {
        return try {
            ensureInitialized()
            val accountKey = getActiveAccountKey() ?: return false
            val now = clock()
            val entities = buildBlockedEntities(accountKey, blacklist, now)
            database.runInTransaction {
                val existingSettings = dao.getSettings(accountKey)
                val ttlDays = resolveTtlDaysLocked(accountKey)
                val before = dao.getAllBlockedNumbers(accountKey).toSet()
                val after = entities.map { it.canonicalNumber }.toSet()
                (before - after).forEach { Outbox.write(database,accountKey,"BLOCK",it,deleted=true) }
                (after - before).forEach { Outbox.write(database,accountKey,"BLOCK",it) }
                if ((existingSettings?.enabled ?: true) != enabled)
                    Outbox.write(database,accountKey,"SETTINGS","calls",if(enabled) "1" else "0")
                dao.deleteAllBlockedNumbers(accountKey)
                if (entities.isNotEmpty()) {
                    dao.insertBlockedNumbersIgnore(entities)
                }
                dao.upsertSettings(
                    CallScreeningSettingsEntity(
                        accountKey = accountKey,
                        enabled = enabled,
                        analyzedHistoryTtlDays = ttlDays,
                        updatedAtMs = now,
                        autoBlockOnScam = existingSettings?.autoBlockOnScam ?: false,
                    ),
                )
            }
            notifyListeners()
            true
        } catch (error: Exception) {
            Log.w(TAG, "SAVE_CONFIG_FAILED: ${error.message}")
            false
        }
    }

    fun setNumberBlocked(
        rawNumber: String,
        blocked: Boolean,
        enableScreening: Boolean = blocked,
        accountKey: String? = null,
    ): Boolean? {
        val trimmed = rawNumber.trim()
        val canonical = CallNumberMatcher.normalize(trimmed)
        if (canonical.isEmpty()) return null
        return try {
            ensureInitialized()
            val resolvedAccountKey = normalizeAccountKey(accountKey ?: getActiveAccountKey()) ?: return null
            val now = clock()
            database.runInTransaction {
                val existingSettings = dao.getSettings(resolvedAccountKey)
                val currentEnabled = existingSettings?.enabled ?: true
                if (enableScreening && !currentEnabled) Outbox.write(database, resolvedAccountKey, "SETTINGS", "calls", "1")
                val ttlDays = CallScreeningSettingsEntity.clampHistoryTtlDays(
                    existingSettings?.analyzedHistoryTtlDays
                        ?: CallScreeningSettingsEntity.DEFAULT_ANALYZED_HISTORY_TTL_DAYS,
                )
                Outbox.write(database, resolvedAccountKey, "BLOCK", canonical, deleted = !blocked)
                if (blocked) {
                    dao.upsertBlockedNumber(
                        BlockedNumberEntity(
                            accountKey = resolvedAccountKey,
                            canonicalNumber = canonical,
                            rawNumber = trimmed,
                            createdAtMs = now,
                            updatedAtMs = now,
                        ),
                    )
                } else {
                    dao.deleteBlockedNumber(resolvedAccountKey, canonical)
                }
                dao.upsertSettings(
                    CallScreeningSettingsEntity(
                        accountKey = resolvedAccountKey,
                        enabled = if (enableScreening) true else currentEnabled,
                        analyzedHistoryTtlDays = ttlDays,
                        updatedAtMs = now,
                        autoBlockOnScam = existingSettings?.autoBlockOnScam ?: false,
                    ),
                )
            }
            notifyListeners()
            blocked
        } catch (error: Exception) {
            Log.w(TAG, "SET_NUMBER_BLOCKED_FAILED: ${error.message}")
            null
        }
    }

    fun setNumbersBlocked(
        rawNumbers: List<String>,
        blocked: Boolean,
        enableScreening: Boolean = blocked,
    ): List<String> {
        val normalizedEntries = LinkedHashMap<String, String>()
        for (raw in rawNumbers) {
            val trimmed = raw.trim()
            val canonical = CallNumberMatcher.normalize(trimmed)
            if (canonical.isNotEmpty() && !normalizedEntries.containsKey(canonical)) {
                normalizedEntries[canonical] = trimmed
            }
        }
        if (normalizedEntries.isEmpty()) return emptyList()
        return try {
            ensureInitialized()
            val accountKey = getActiveAccountKey() ?: return emptyList()
            val now = clock()
            database.runInTransaction {
                val existingSettings = dao.getSettings(accountKey)
                val currentEnabled = existingSettings?.enabled ?: true
                if (enableScreening && !currentEnabled) Outbox.write(database,accountKey,"SETTINGS","calls","1")
                val ttlDays = CallScreeningSettingsEntity.clampHistoryTtlDays(
                    existingSettings?.analyzedHistoryTtlDays
                        ?: CallScreeningSettingsEntity.DEFAULT_ANALYZED_HISTORY_TTL_DAYS,
                )
                normalizedEntries.keys.forEach { Outbox.write(database,accountKey,"BLOCK",it,deleted=!blocked) }
                if (blocked) {
                    for ((canonical, trimmed) in normalizedEntries) {
                        dao.upsertBlockedNumber(
                            BlockedNumberEntity(
                                accountKey = accountKey,
                                canonicalNumber = canonical,
                                rawNumber = trimmed,
                                createdAtMs = now,
                                updatedAtMs = now,
                            ),
                        )
                    }
                } else {
                    for (canonical in normalizedEntries.keys) {
                        dao.deleteBlockedNumber(accountKey, canonical)
                    }
                }
                dao.upsertSettings(
                    CallScreeningSettingsEntity(
                        accountKey = accountKey,
                        enabled = if (enableScreening) true else currentEnabled,
                        analyzedHistoryTtlDays = ttlDays,
                        updatedAtMs = now,
                        autoBlockOnScam = existingSettings?.autoBlockOnScam ?: false,
                    ),
                )
            }
            notifyListeners()
            normalizedEntries.keys.toList()
        } catch (error: Exception) {
            Log.w(TAG, "SET_NUMBERS_BLOCKED_FAILED: ${error.message}")
            emptyList()
        }
    }

    fun evaluateIncomingCallWithAccount(rawNumber: String?): Pair<String?, CallScreenDecision> =
        evaluateCallWithAccount(rawNumber, blockedReason = "blacklist_exact_match")

    fun evaluateIncomingCall(rawNumber: String?): CallScreenDecision =
        evaluateIncomingCallWithAccount(rawNumber).second

    fun evaluateOutgoingCallWithAccount(rawNumber: String?): Pair<String?, CallScreenDecision> =
        evaluateCallWithAccount(rawNumber, blockedReason = "outgoing_blacklist_exact_match")

    fun evaluateOutgoingCall(rawNumber: String?): CallScreenDecision =
        evaluateOutgoingCallWithAccount(rawNumber).second

    private fun evaluateCallWithAccount(
        rawNumber: String?,
        blockedReason: String,
    ): Pair<String?, CallScreenDecision> {
        ensureInitialized()
        val normalized = CallNumberMatcher.normalize(rawNumber)
        val accountKey = getActiveAccountKey()
            ?: return null to CallScreenDecision.Allow(normalized, REASON_NO_ACTIVE_ACCOUNT)
        val enabled = dao.getSettings(accountKey)?.enabled ?: true
        if (!enabled) {
            return accountKey to CallScreenDecision.Allow(normalized, "screening_disabled")
        }
        if (normalized.isEmpty()) {
            return accountKey to CallScreenDecision.Allow("", "empty_number")
        }
        val decision = if (dao.isNumberBlocked(accountKey, normalized)) {
            CallScreenDecision.Block(normalized, blockedReason)
        } else {
            CallScreenDecision.Allow(normalized, "clean_number")
        }
        return accountKey to decision
    }

    fun appendLog(entry: CallLogEntry, explicitAccountKey: String? = null): Boolean {
        if (entry.reason == REASON_NO_ACTIVE_ACCOUNT) return false
        return try {
            ensureInitialized()
            val accountKey = normalizeAccountKey(explicitAccountKey)
                ?: getActiveAccountKey()
                ?: return false
            val effectiveNormalized = entry.normalizedNumber.ifBlank {
                CallNumberMatcher.normalize(entry.rawNumber)
            }
            database.runInTransaction {
                dao.insertLog(
                    CallScreeningLogEntity(
                        accountKey = accountKey,
                        timestampMs = entry.timestampMs,
                        rawNumber = entry.rawNumber,
                        normalizedNumber = effectiveNormalized,
                        action = entry.action,
                        reason = entry.reason,
                        latencyMs = entry.latencyMs,
                    ),
                )
                if (entry.action == ACTION_BLOCKED) {
                    dao.trimBlockedLogs(accountKey, MAX_BLOCKED_LOGS)
                } else {
                    dao.trimNonBlockedLogs(accountKey, MAX_LOGS)
                }
            }
            notifyListeners()
            true
        } catch (error: Exception) {
            Log.w(TAG, "APPEND_LOG_FAILED: ${error.message}")
            false
        }
    }

    fun readLogs(accountKey: String? = getActiveAccountKey()): List<Map<String, Any?>> {
        ensureInitialized()
        val key = normalizeAccountKey(accountKey) ?: return emptyList()
        return dao.getRecentLogs(key, MAX_LOGS).map { log ->
            mapOf(
                "timestampMs" to log.timestampMs,
                "rawNumber" to log.rawNumber,
                "normalizedNumber" to log.normalizedNumber,
                "action" to log.action,
                "reason" to log.reason,
                "latencyMs" to log.latencyMs,
            )
        }
    }

    fun readBlockedLogs(accountKey: String? = getActiveAccountKey()): List<Map<String, Any?>> {
        ensureInitialized()
        val key = normalizeAccountKey(accountKey) ?: return emptyList()
        return dao.getBlockedLogs(key, MAX_BLOCKED_LOGS).map { log ->
            mapOf(
                "id" to log.id,
                "timestampMs" to log.timestampMs,
                "rawNumber" to log.rawNumber,
                "normalizedNumber" to log.normalizedNumber,
                "reason" to log.reason,
            )
        }
    }

    fun deleteBlockedLogsForNumber(
        rawNumber: String,
        accountKey: String? = getActiveAccountKey(),
        recordIds: List<Long>? = null,
        maxTimestampMs: Long? = null,
    ): Boolean {
        val canonical = CallNumberMatcher.normalize(rawNumber)
        if (canonical.isEmpty()) return false
        return try {
            ensureInitialized()
            val key = normalizeAccountKey(accountKey) ?: return false
            val validIds = recordIds?.filter { it > 0L }?.distinct().orEmpty()
            var deleted = 0
            database.runInTransaction {
                deleted = when {
                    validIds.isNotEmpty() -> validIds.chunked(500).sumOf { chunk ->
                        dao.deleteBlockedLogsForNumberByIds(key, canonical, chunk)
                    }
                    maxTimestampMs != null -> dao.deleteBlockedLogsForNumberUpToTimestamp(
                        key,
                        canonical,
                        maxTimestampMs,
                    )
                    else -> dao.deleteBlockedLogsForNumber(key, canonical)
                }
            }
            if (deleted > 0) {
                notifyListeners()
            }
            true
        } catch (error: Exception) {
            Log.w(TAG, "DELETE_BLOCKED_LOGS_FAILED: ${error.message}")
            false
        }
    }

    fun clearBlockedLogs(accountKey: String? = getActiveAccountKey()): Boolean {
        return try {
            ensureInitialized()
            val key = normalizeAccountKey(accountKey) ?: return false
            var deleted = 0
            database.runInTransaction {
                deleted = dao.clearBlockedLogs(key)
            }
            if (deleted > 0) {
                notifyListeners()
            }
            true
        } catch (error: Exception) {
            Log.w(TAG, "CLEAR_BLOCKED_LOGS_FAILED: ${error.message}")
            false
        }
    }

    fun clearLogs(accountKey: String? = getActiveAccountKey()): Boolean {
        return try {
            ensureInitialized()
            val key = normalizeAccountKey(accountKey) ?: return false
            var deleted = 0
            database.runInTransaction {
                deleted = dao.clearLogs(key)
            }
            if (deleted > 0) {
                notifyListeners()
            }
            true
        } catch (error: Exception) {
            Log.w(TAG, "CLEAR_LOGS_FAILED: ${error.message}")
            false
        }
    }

    internal fun readAnalyzedCalls(
        accountKey: String,
        activeRecordIds: Set<String> = emptySet(),
    ): List<AnalyzedCallRecord> {
        ensureInitialized()
        val key = normalizeAccountKey(accountKey) ?: return emptyList()
        var entities: List<AnalyzedCallEntity> = emptyList()
        var prunedCount = 0
        var prunedTtlDays = CallScreeningSettingsEntity.DEFAULT_ANALYZED_HISTORY_TTL_DAYS
        database.runInTransaction {
            val ttlDays = resolveTtlDaysLocked(key)
            prunedTtlDays = ttlDays
            prunedCount = pruneExpiredAnalyzedCallsLocked(key, ttlDays, activeRecordIds, clock())
            entities = dao.getAnalyzedCalls(key, MAX_ANALYZED_CALLS)
        }
        notifyExpiredPrunedIfNeeded(prunedCount, prunedTtlDays)
        return entities.mapNotNull(::parseAnalyzedCallEntity)
    }

    internal fun findAnalyzedCallById(
        accountKey: String,
        id: String,
        activeRecordIds: Set<String> = emptySet(),
    ): AnalyzedCallRecord? {
        ensureInitialized()
        val key = normalizeAccountKey(accountKey) ?: return null
        var entity: AnalyzedCallEntity? = null
        var prunedCount = 0
        var prunedTtlDays = CallScreeningSettingsEntity.DEFAULT_ANALYZED_HISTORY_TTL_DAYS
        database.runInTransaction {
            val ttlDays = resolveTtlDaysLocked(key)
            prunedTtlDays = ttlDays
            prunedCount = pruneExpiredAnalyzedCallsLocked(key, ttlDays, activeRecordIds, clock())
            entity = dao.getAnalyzedCallById(key, id)
        }
        notifyExpiredPrunedIfNeeded(prunedCount, prunedTtlDays)
        return entity?.let(::parseAnalyzedCallEntity)
    }

    internal fun admitAnalyzedCall(
        accountKey: String,
        record: AnalyzedCallRecord,
        processedKey: String,
        activeRecordIds: Set<String> = emptySet(),
    ): Boolean {
        ensureInitialized()
        val key = normalizeAccountKey(accountKey) ?: return false
        val now = clock()
        var retained = false
        var prunedCount = 0
        var prunedTtlDays = CallScreeningSettingsEntity.DEFAULT_ANALYZED_HISTORY_TTL_DAYS
        database.runInTransaction {
            if (normalizeAccountKey(dao.getDeviceState()?.activeAccountKey) != key) {
                return@runInTransaction
            }
            val ttlDays = resolveTtlDaysLocked(key)
            prunedTtlDays = ttlDays
            prunedCount = pruneExpiredAnalyzedCallsLocked(key, ttlDays, activeRecordIds + record.id, now)
            saveAnalysis(key, record)
            dao.trimAnalyzedCalls(key, MAX_ANALYZED_CALLS)
            retained = dao.getAnalyzedCallById(key, record.id) != null
            if (retained && processedKey.isNotBlank()) {
                dao.insertProcessedKey(
                    AnalyzedCallProcessedKeyEntity(
                        accountKey = key,
                        processedKey = processedKey,
                        createdAtMs = now,
                    ),
                )
            }
        }
        notifyExpiredPrunedIfNeeded(prunedCount, prunedTtlDays)
        return retained
    }

    internal fun upsertAnalyzedCall(
        accountKey: String,
        record: AnalyzedCallRecord,
    ) {
        ensureInitialized()
        val key = normalizeAccountKey(accountKey) ?: return
        database.runInTransaction {
            saveAnalysis(key, record)
            dao.trimAnalyzedCalls(key, MAX_ANALYZED_CALLS)
        }
    }

    internal fun updateAnalyzedCallIfPresent(
        accountKey: String,
        record: AnalyzedCallRecord,
    ): Boolean {
        ensureInitialized()
        val key = normalizeAccountKey(accountKey) ?: return false
        var updated = false
        database.runInTransaction {
            if (dao.getAnalyzedCallById(key, record.id) != null) {
                saveAnalysis(key, record)
                dao.trimAnalyzedCalls(key, MAX_ANALYZED_CALLS)
                updated = true
            }
        }
        return updated
    }

    private fun saveAnalysis(key: String, record: AnalyzedCallRecord) {
        dao.upsertAnalyzedCall(toAnalyzedCallEntity(key, record))
        if (record.status == "COMPLETED" && record.clientRecordingId.startsWith("mobile-"))
            Outbox.write(database,key,"CALL",record.serverRecordingId,record.callNumber,
                occurred=AnalyzedCallStore.retentionTimestampMs(record),localId=record.id)
    }

    private fun queueRemoval(key: String, entity: AnalyzedCallEntity) {
        val record = parseAnalyzedCallEntity(entity) ?: return
        if (record.clientRecordingId.startsWith("mobile-"))
            Outbox.write(database,key,"CALL",record.serverRecordingId,deleted=true,localId=record.id)
    }

    internal fun deleteAnalyzedCallById(accountKey: String, id: String): Boolean {
        ensureInitialized()
        val key = normalizeAccountKey(accountKey) ?: return false
        var deleted = false
        database.runInTransaction {
            dao.getAnalyzedCallById(key,id)?.let { queueRemoval(key,it) }
            deleted = dao.deleteAnalyzedCallById(key,id) > 0
        }
        return deleted
    }

    internal fun clearAnalyzedCalls(accountKey: String): Boolean {
        ensureInitialized()
        val key = normalizeAccountKey(accountKey) ?: return false
        database.runInTransaction {
            dao.getAnalyzedCalls(key, MAX_ANALYZED_CALLS).forEach { queueRemoval(key,it) }
            // Local retention may have trimmed calls that still exist on the server.
            if (Outbox.enabled(database.openHelper.readableDatabase, key, "CALL")) {
                dao.survivingCallEntries(key).forEach { entry ->
                    Outbox.write(database, key, "CALL", entry.itemKey, deleted = true, localId = entry.localId)
                }
            }
            dao.clearAnalyzedCalls(key)
            dao.clearProcessedKeys(key)
        }
        return true
    }

    internal fun loadProcessedRecordingKeys(accountKey: String): Set<String> {
        ensureInitialized()
        val key = normalizeAccountKey(accountKey) ?: return emptySet()
        return dao.getProcessedKeys(key).toSet()
    }

    internal fun recoverInterruptedAnalyzedCalls(
        accountKey: String,
        activeRecordIds: Set<String>,
        errorMessage: String? = null,
        nowMs: Long = clock(),
    ): Boolean {
        ensureInitialized()
        val key = normalizeAccountKey(accountKey) ?: return false
        var changed = false
        database.runInTransaction {
            val analyzing = dao.getAnalyzedCallsByStatus(key, AnalyzedCallRecord.STATUS_ANALYZING)
            val updatedEntities = analyzing
                .filterNot { it.id in activeRecordIds }
                .mapNotNull { entity ->
                    val record = parseAnalyzedCallEntity(entity) ?: return@mapNotNull null
                    val failed = record.copy(
                        status = AnalyzedCallRecord.STATUS_FAILED,
                        uploadProgress = 0.0,
                        errorMessage = errorMessage ?: record.errorMessage.ifBlank {
                            "Quá trình phân tích bị gián đoạn khi ứng dụng dừng. Chạm Thử lại để tiếp tục."
                        },
                        errorType = record.errorType.ifBlank { AnalyzedCallRecord.ERROR_TYPE_ANALYSIS },
                        retryAttempt = 0,
                        updatedAtMs = nowMs,
                    )
                    toAnalyzedCallEntity(key, failed)
                }
            if (updatedEntities.isNotEmpty()) {
                dao.upsertAnalyzedCalls(updatedEntities)
                changed = true
            }
        }
        return changed
    }

    private fun resolveTtlDaysLocked(accountKey: String): Int {
        val stored = dao.getSettings(accountKey)?.analyzedHistoryTtlDays
            ?: CallScreeningSettingsEntity.DEFAULT_ANALYZED_HISTORY_TTL_DAYS
        return CallScreeningSettingsEntity.clampHistoryTtlDays(stored)
    }

    private fun pruneExpiredAnalyzedCallsLocked(
        accountKey: String,
        ttlDays: Int,
        activeRecordIds: Set<String>,
        nowMs: Long,
    ): Int {
        val clamped = CallScreeningSettingsEntity.clampHistoryTtlDays(ttlDays)
        val cutoffMs = nowMs - clamped.toLong() * MILLIS_PER_DAY
        return if (activeRecordIds.isEmpty()) {
            dao.pruneExpiredAnalyzedCalls(
                accountKey = accountKey,
                analyzingStatus = AnalyzedCallRecord.STATUS_ANALYZING,
                cutoffMs = cutoffMs,
            )
        } else {
            dao.pruneExpiredAnalyzedCallsExcluding(
                accountKey = accountKey,
                analyzingStatus = AnalyzedCallRecord.STATUS_ANALYZING,
                cutoffMs = cutoffMs,
                excludedIds = activeRecordIds.toList(),
            )
        }
    }

    private fun notifyExpiredPrunedIfNeeded(deletedCount: Int, ttlDays: Int) {
        if (deletedCount <= 0) return
        try {
            onExpiredAnalyzedCallsPruned(deletedCount, ttlDays)
        } catch (error: Exception) {
            Log.w(TAG, "NOTIFY_HISTORY_PRUNED_FAILED: ${error.message}")
        }
    }

    private fun readLegacyAnalyzedPayload(
        legacyPrefsName: String,
        legacyV2PrefsName: String,
        nowMs: Long,
    ): Pair<List<AnalyzedCallRecord>, Set<String>> {
        val v3Prefs = appContext.getSharedPreferences(legacyPrefsName, Context.MODE_PRIVATE)
        val migratedFromV2 = try {
            v3Prefs.getBoolean("migrated_from_v2", false)
        } catch (error: ClassCastException) {
            Log.w(TAG, "LEGACY_ANALYZED_V3_MIGRATED_FLAG_INVALID: ${error.message}")
            false
        }
        val hasV3 = migratedFromV2 ||
            v3Prefs.contains("records") ||
            v3Prefs.contains("processed_keys")
        if (hasV3) {
            val rawRecords = try {
                v3Prefs.getString("records", "[]") ?: "[]"
            } catch (error: ClassCastException) {
                Log.w(TAG, "LEGACY_ANALYZED_V3_RECORDS_INVALID: ${error.message}")
                "[]"
            }
            val processed = try {
                v3Prefs.getStringSet("processed_keys", emptySet())?.toSet() ?: emptySet()
            } catch (error: ClassCastException) {
                Log.w(TAG, "LEGACY_ANALYZED_V3_KEYS_INVALID: ${error.message}")
                emptySet()
            }
            return parseV3AnalyzedRecords(rawRecords) to processed
        }

        val v2Prefs = appContext.getSharedPreferences(legacyV2PrefsName, Context.MODE_PRIVATE)
        val hasV2 = v2Prefs.contains("transcripts") || v2Prefs.contains("processed_keys")
        if (!hasV2) {
            return emptyList<AnalyzedCallRecord>() to emptySet()
        }
        val rawTranscripts = try {
            v2Prefs.getString("transcripts", "[]") ?: "[]"
        } catch (error: ClassCastException) {
            Log.w(TAG, "LEGACY_ANALYZED_V2_TRANSCRIPTS_INVALID: ${error.message}")
            "[]"
        }
        val processed = try {
            v2Prefs.getStringSet("processed_keys", emptySet())?.toSet() ?: emptySet()
        } catch (error: ClassCastException) {
            Log.w(TAG, "LEGACY_ANALYZED_V2_KEYS_INVALID: ${error.message}")
            emptySet()
        }
        return parseV2AnalyzedRecords(rawTranscripts, nowMs) to processed
    }

    private fun parseV3AnalyzedRecords(rawJson: String): List<AnalyzedCallRecord> {
        val array = try {
            JSONArray(rawJson)
        } catch (error: Exception) {
            Log.w(TAG, "LEGACY_ANALYZED_V3_JSON_INVALID: ${error.message}")
            return emptyList()
        }
        val out = ArrayList<AnalyzedCallRecord>(array.length())
        for (i in 0 until array.length()) {
            val obj = array.optJSONObject(i) ?: continue
            val record = AnalyzedCallRecord.fromJson(obj)
            if (record.id.isNotBlank()) {
                out.add(record)
            }
        }
        return out
    }

    private fun parseV2AnalyzedRecords(rawJson: String, fallbackNowMs: Long): List<AnalyzedCallRecord> {
        val array = try {
            JSONArray(rawJson)
        } catch (error: Exception) {
            Log.w(TAG, "LEGACY_ANALYZED_V2_JSON_INVALID: ${error.message}")
            return emptyList()
        }
        val out = ArrayList<AnalyzedCallRecord>(array.length())
        for (i in 0 until array.length()) {
            val obj = array.optJSONObject(i) ?: continue
            val ts = obj.optLong("timestampMs", fallbackNowMs)
            val dur = obj.optLong("durationSec", 0L)
            val fname = obj.optString("filename", "recording_$i.m4a")
            val evArray = obj.optJSONArray("evidence")
            val evidence = ArrayList<String>()
            if (evArray != null) {
                for (j in 0 until evArray.length()) {
                    val item = evArray.optString(j, "").trim()
                    if (item.isNotEmpty()) evidence.add(item)
                }
            }
            val answeredAt = if (dur > 0L && ts > dur * 1000L) ts - dur * 1000L else ts
            out.add(
                AnalyzedCallRecord(
                    id = "legacy|$fname|$ts",
                    clientRecordingId = UUID.randomUUID().toString(),
                    callNumber = obj.optString("callNumber", "Unknown"),
                    direction = AnalyzedCallRecord.DIRECTION_INCOMING,
                    answeredAtMs = answeredAt,
                    endedAtMs = ts,
                    durationSec = dur,
                    filename = fname,
                    audioUri = obj.optString("audioUri", ""),
                    status = AnalyzedCallRecord.STATUS_COMPLETED,
                    uploadProgress = 1.0,
                    verdict = obj.optString("verdict", "UNKNOWN"),
                    riskScore = obj.optDouble("riskScore", 0.0),
                    tierExecuted = obj.optInt("tierExecuted", 1),
                    scamType = obj.optString("scamType", ""),
                    summary = obj.optString("summary", ""),
                    transcript = obj.optString("transcript", ""),
                    evidence = evidence,
                    sttLatencyMs = obj.optDouble("sttLatencyMs", 0.0),
                    aiLatencyMs = obj.optDouble("aiLatencyMs", 0.0),
                    updatedAtMs = ts,
                ),
            )
        }
        return out
    }

    private fun parseAnalyzedCallEntity(entity: AnalyzedCallEntity): AnalyzedCallRecord? {
        return try {
            AnalyzedCallRecord.fromJson(JSONObject(entity.recordJson))
        } catch (error: Exception) {
            Log.w(TAG, "PARSE_ANALYZED_CALL_FAILED id=${entity.id}: ${error.message}")
            null
        }
    }

    private fun toAnalyzedCallEntity(
        accountKey: String,
        record: AnalyzedCallRecord,
    ): AnalyzedCallEntity {
        return AnalyzedCallEntity(
            accountKey = accountKey,
            id = record.id,
            sortTimestampMs = AnalyzedCallStore.sortTimestampMs(record),
            retentionTimestampMs = AnalyzedCallStore.retentionTimestampMs(record),
            status = record.status,
            recordJson = record.toJson().toString(),
        )
    }

    companion object {
        private const val TAG = "ScamShieldCallScreen"
        const val MAX_LOGS = 50
        const val MAX_BLOCKED_LOGS = 500
        const val ACTION_BLOCKED = "BLOCKED"
        const val MAX_ANALYZED_CALLS = 60
        const val REASON_NO_ACTIVE_ACCOUNT = "no_active_account"
        const val MILLIS_PER_DAY = 86_400_000L
        const val LEGACY_ANALYZED_V3_PREFS_NAME = "scamshield_analyzed_calls_v3"
        const val LEGACY_ANALYZED_V2_PREFS_NAME = "scamshield_call_transcripts_v2"

        fun normalizeAccountKey(raw: String?): String? {
            val trimmed = raw?.trim().orEmpty()
            if (trimmed.isEmpty() || trimmed == CallScreeningDatabase.UNASSIGNED_ACCOUNT_KEY) {
                return null
            }
            return trimmed
        }

        internal fun buildBlockedEntities(
            accountKey: String,
            entries: Iterable<String>,
            timestampMs: Long,
        ): List<BlockedNumberEntity> {
            val seenCanonical = LinkedHashSet<String>()
            val result = ArrayList<BlockedNumberEntity>()
            for (raw in entries) {
                val trimmed = raw.trim()
                if (trimmed.isEmpty()) continue
                val canonical = CallNumberMatcher.normalize(trimmed)
                if (canonical.isEmpty()) continue
                if (seenCanonical.add(canonical)) {
                    result.add(
                        BlockedNumberEntity(
                            accountKey = accountKey,
                            canonicalNumber = canonical,
                            rawNumber = trimmed,
                            createdAtMs = timestampMs,
                            updatedAtMs = timestampMs,
                        ),
                    )
                }
            }
            return result
        }

        private val globalListeners = CopyOnWriteArrayList<() -> Unit>()

        fun addGlobalListener(listener: () -> Unit) {
            globalListeners.addIfAbsent(listener)
        }

        fun removeGlobalListener(listener: () -> Unit) {
            globalListeners.remove(listener)
        }

        @Volatile
        private var instance: CallScreeningRepository? = null

        @Volatile
        private var testOverride: CallScreeningRepository? = null

        internal fun setInstanceForTesting(repository: CallScreeningRepository?) {
            testOverride = repository
        }

        fun getInstance(context: Context): CallScreeningRepository {
            testOverride?.let { return it }
            return instance ?: synchronized(this) {
                testOverride?.let { return it }
                instance ?: CallScreeningRepository(
                    context = context.applicationContext,
                    database = CallScreeningDatabase.getInstance(context.applicationContext),
                ).also { instance = it }
            }
        }
    }
}
