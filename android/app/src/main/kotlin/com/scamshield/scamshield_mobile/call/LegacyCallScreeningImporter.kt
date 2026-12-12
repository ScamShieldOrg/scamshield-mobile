package com.scamshield.scamshield_mobile.call

import android.content.Context
import android.content.SharedPreferences
import com.scamshield.scamshield_mobile.call.db.BlockedNumberEntity
import com.scamshield.scamshield_mobile.call.db.CallScreeningDatabase
import com.scamshield.scamshield_mobile.call.db.CallScreeningLogEntity
import com.scamshield.scamshield_mobile.call.db.CallScreeningSettingsEntity
import com.scamshield.scamshield_mobile.call.db.DeviceCallScreeningStateEntity
import org.json.JSONArray

object LegacyCallScreeningImporter {
    const val LEGACY_PREFS_NAME = "scamshield_call_screening_proto"
    const val KEY_ENABLED = "enabled"
    const val KEY_BLACKLIST = "blacklist"
    const val KEY_LOGS = "logs"
    const val MAX_LOGS = CallScreeningRepository.MAX_LOGS

    private data class LegacyPayload(
        val enabled: Boolean,
        val blockedNumbers: List<BlockedNumberEntity>,
        val logs: List<CallScreeningLogEntity>,
    )

    fun importIfNeeded(
        context: Context,
        database: CallScreeningDatabase,
        legacyPrefsName: String = LEGACY_PREFS_NAME,
        clock: () -> Long = System::currentTimeMillis,
    ) {
        val dao = database.callScreeningDao()
        if (dao.getDeviceState()?.legacyScreeningImportCompleted == true) return

        val prefs = context.applicationContext.getSharedPreferences(legacyPrefsName, Context.MODE_PRIVATE)
        val now = clock()
        val payload = readLegacyPayload(prefs, now)
        val unassigned = CallScreeningDatabase.UNASSIGNED_ACCOUNT_KEY

        database.runInTransaction {
            val existingState = dao.getDeviceState()
            if (existingState?.legacyScreeningImportCompleted == true) return@runInTransaction

            if (payload != null) {
                if (payload.blockedNumbers.isNotEmpty()) {
                    dao.insertBlockedNumbersIgnore(payload.blockedNumbers)
                }
                if (payload.logs.isNotEmpty()) {
                    dao.insertLogs(payload.logs)
                    dao.trimLogs(unassigned, MAX_LOGS)
                }
                dao.upsertSettings(
                    CallScreeningSettingsEntity(
                        accountKey = unassigned,
                        enabled = payload.enabled,
                        analyzedHistoryTtlDays = CallScreeningSettingsEntity.DEFAULT_ANALYZED_HISTORY_TTL_DAYS,
                        updatedAtMs = now,
                    ),
                )
            }

            dao.upsertDeviceState(
                (existingState ?: DeviceCallScreeningStateEntity()).copy(
                    legacyScreeningImportCompleted = true,
                    legacyScreeningImportedAtMs = now,
                    updatedAtMs = now,
                ),
            )
        }
    }

    private fun readLegacyPayload(prefs: SharedPreferences, now: Long): LegacyPayload? {
        val hasLegacyData = prefs.contains(KEY_ENABLED) ||
            prefs.contains(KEY_BLACKLIST) ||
            prefs.contains(KEY_LOGS)
        if (!hasLegacyData) return null

        val enabled = try {
            prefs.getBoolean(KEY_ENABLED, true)
        } catch (_: ClassCastException) {
            true
        }
        val rawBlacklist = try {
            prefs.getString(KEY_BLACKLIST, "") ?: ""
        } catch (_: ClassCastException) {
            ""
        }
        val rawLogs = try {
            prefs.getString(KEY_LOGS, "[]") ?: "[]"
        } catch (_: ClassCastException) {
            "[]"
        }

        val unassigned = CallScreeningDatabase.UNASSIGNED_ACCOUNT_KEY
        return LegacyPayload(
            enabled = enabled,
            blockedNumbers = if (rawBlacklist.isBlank()) {
                emptyList()
            } else {
                CallScreeningRepository.buildBlockedEntities(unassigned, rawBlacklist.split(",", "\n"), now)
            },
            logs = parseLogs(unassigned, rawLogs),
        )
    }

    private fun parseLogs(accountKey: String, rawJson: String): List<CallScreeningLogEntity> {
        val array = try {
            JSONArray(rawJson)
        } catch (_: Exception) {
            return emptyList()
        }
        val parsed = ArrayList<CallScreeningLogEntity>(array.length())
        for (i in 0 until array.length()) {
            val obj = array.optJSONObject(i) ?: continue
            val action = obj.optString("action", "")
            val hasTimestamp = obj.has("timestampMs")
            if (action.isBlank() && !hasTimestamp) continue
            parsed.add(
                CallScreeningLogEntity(
                    accountKey = accountKey,
                    timestampMs = obj.optLong("timestampMs", 0L),
                    rawNumber = obj.optString("rawNumber", ""),
                    normalizedNumber = obj.optString("normalizedNumber", ""),
                    action = action,
                    reason = obj.optString("reason", ""),
                    latencyMs = obj.optLong("latencyMs", 0L),
                ),
            )
        }
        return parsed.asReversed()
    }
}
