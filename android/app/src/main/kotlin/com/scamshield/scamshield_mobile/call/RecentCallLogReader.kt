package com.scamshield.scamshield_mobile.call

import android.content.Context
import android.net.Uri
import android.provider.CallLog
import android.provider.ContactsContract

data class RawCallLogRow(
    val rawNumber: String?,
    val cachedName: String? = null,
    val timestampMs: Long,
    val callType: String,
)

data class RecentCallSummary(
    val canonicalNumber: String,
    val rawNumber: String,
    val contactName: String,
    val inContacts: Boolean,
    val latestTimestampMs: Long,
    val callCount: Int,
    val latestCallType: String,
) {
    fun toMap(): Map<String, Any?> = mapOf(
        "canonicalNumber" to canonicalNumber,
        "rawNumber" to rawNumber,
        "contactName" to contactName,
        "inContacts" to inContacts,
        "latestTimestampMs" to latestTimestampMs,
        "callCount" to callCount,
        "latestCallType" to latestCallType,
    )
}

data class RecentCallQueryResult(
    val items: List<RecentCallSummary>,
    val callLogPermissionGranted: Boolean,
    val contactsPermissionGranted: Boolean,
) {
    fun toMap(): Map<String, Any?> = mapOf(
        "items" to items.map { it.toMap() },
        "callLogPermissionGranted" to callLogPermissionGranted,
        "contactsPermissionGranted" to contactsPermissionGranted,
    )
}

object RecentCallLogReader {
    const val DEFAULT_MAX_ITEMS = 20
    const val DEFAULT_MAX_AGE_DAYS = 30
    const val TYPE_INCOMING = "INCOMING"
    const val TYPE_OUTGOING = "OUTGOING"
    const val TYPE_MISSED = "MISSED"
    const val TYPE_REJECTED = "REJECTED"
    const val TYPE_BLOCKED = "BLOCKED"
    const val TYPE_OTHER = "OTHER"

    private const val MILLIS_PER_DAY = 86_400_000L
    private const val MAX_SCAN_ROWS = 2_000

    private class GroupedAccumulator(
        val canonicalNumber: String,
        var rawNumber: String,
        var cachedName: String,
        var latestTimestampMs: Long,
        var callCount: Int,
        var latestCallType: String,
    )

    fun mapAndroidCallType(type: Int): String = when (type) {
        CallLog.Calls.INCOMING_TYPE -> TYPE_INCOMING
        CallLog.Calls.OUTGOING_TYPE -> TYPE_OUTGOING
        CallLog.Calls.MISSED_TYPE -> TYPE_MISSED
        CallLog.Calls.REJECTED_TYPE -> TYPE_REJECTED
        CallLog.Calls.BLOCKED_TYPE -> TYPE_BLOCKED
        else -> TYPE_OTHER
    }

    private fun sanitizeCachedName(rawName: String?, canonicalNumber: String): String {
        val trimmed = rawName?.trim().orEmpty()
        if (trimmed.isEmpty()) return ""
        val hasLetter = trimmed.any { it.isLetter() }
        if (!hasLetter && CallNumberMatcher.normalize(trimmed) == canonicalNumber) {
            return ""
        }
        return trimmed
    }

    fun groupRecentCallRows(
        rows: List<RawCallLogRow>,
        maxItems: Int = DEFAULT_MAX_ITEMS,
        resolveContactName: (rawNumber: String, canonicalNumber: String) -> String? = { _, _ -> null },
    ): List<RecentCallSummary> {
        if (maxItems <= 0 || rows.isEmpty()) return emptyList()

        val grouped = LinkedHashMap<String, GroupedAccumulator>()
        for (row in rows) {
            val sanitized = CallNumberMatcher.sanitizePhoneNumber(row.rawNumber) ?: continue
            val canonical = CallNumberMatcher.normalize(sanitized)
            if (canonical.isEmpty()) continue
            val cachedName = sanitizeCachedName(row.cachedName, canonical)
            val normalizedType = row.callType.trim().uppercase().ifEmpty { TYPE_OTHER }

            val existing = grouped[canonical]
            if (existing == null) {
                grouped[canonical] = GroupedAccumulator(
                    canonicalNumber = canonical,
                    rawNumber = sanitized,
                    cachedName = cachedName,
                    latestTimestampMs = row.timestampMs,
                    callCount = 1,
                    latestCallType = normalizedType,
                )
            } else {
                existing.callCount += 1
                if (row.timestampMs > existing.latestTimestampMs) {
                    existing.latestTimestampMs = row.timestampMs
                    existing.rawNumber = sanitized
                    existing.latestCallType = normalizedType
                    if (cachedName.isNotEmpty()) {
                        existing.cachedName = cachedName
                    }
                } else if (existing.cachedName.isEmpty() && cachedName.isNotEmpty()) {
                    existing.cachedName = cachedName
                }
            }
        }

        val sortedTop = grouped.values
            .sortedWith(
                compareByDescending<GroupedAccumulator> { it.latestTimestampMs }
                    .thenBy { it.canonicalNumber },
            )
            .take(maxItems)

        return sortedTop.map { acc ->
            val resolvedName = resolveContactName(acc.rawNumber, acc.canonicalNumber)?.trim().orEmpty()
            val effectiveName = resolvedName.ifBlank { acc.cachedName }
            RecentCallSummary(
                canonicalNumber = acc.canonicalNumber,
                rawNumber = acc.rawNumber,
                contactName = effectiveName,
                inContacts = effectiveName.isNotEmpty(),
                latestTimestampMs = acc.latestTimestampMs,
                callCount = acc.callCount,
                latestCallType = acc.latestCallType,
            )
        }
    }

    fun queryRecentUniqueCalls(
        context: Context,
        maxItems: Int = DEFAULT_MAX_ITEMS,
        maxAgeDays: Int = DEFAULT_MAX_AGE_DAYS,
        hasCallLogPermission: Boolean,
        hasContactsPermission: Boolean,
        nowMs: Long = System.currentTimeMillis(),
    ): RecentCallQueryResult {
        if (!hasCallLogPermission) {
            return RecentCallQueryResult(
                items = emptyList(),
                callLogPermissionGranted = false,
                contactsPermissionGranted = hasContactsPermission,
            )
        }

        val effectiveMaxItems = maxItems.coerceIn(1, 50)
        val effectiveAgeDays = maxAgeDays.coerceIn(1, 90)
        val cutoffMs = maxOf(0L, nowMs - effectiveAgeDays.toLong() * MILLIS_PER_DAY)

        val projection = arrayOf(
            CallLog.Calls.NUMBER,
            CallLog.Calls.CACHED_NAME,
            CallLog.Calls.DATE,
            CallLog.Calls.TYPE,
        )
        val rows = ArrayList<RawCallLogRow>()
        try {
            context.contentResolver.query(
                CallLog.Calls.CONTENT_URI,
                projection,
                "${CallLog.Calls.DATE} >= ?",
                arrayOf(cutoffMs.toString()),
                "${CallLog.Calls.DATE} DESC",
            )?.use { cursor ->
                val numberIdx = cursor.getColumnIndex(CallLog.Calls.NUMBER)
                val nameIdx = cursor.getColumnIndex(CallLog.Calls.CACHED_NAME)
                val dateIdx = cursor.getColumnIndex(CallLog.Calls.DATE)
                val typeIdx = cursor.getColumnIndex(CallLog.Calls.TYPE)

                var scanned = 0
                while (cursor.moveToNext() && scanned < MAX_SCAN_ROWS) {
                    scanned += 1
                    val rawNumber = if (numberIdx >= 0) cursor.getString(numberIdx) else null
                    val cachedName = if (nameIdx >= 0) cursor.getString(nameIdx) else null
                    val timestampMs = if (dateIdx >= 0) cursor.getLong(dateIdx) else 0L
                    val callTypeInt = if (typeIdx >= 0) cursor.getInt(typeIdx) else -1
                    rows.add(
                        RawCallLogRow(
                            rawNumber = rawNumber,
                            cachedName = cachedName,
                            timestampMs = timestampMs,
                            callType = mapAndroidCallType(callTypeInt),
                        ),
                    )
                }
            }
        } catch (_: SecurityException) {
            return RecentCallQueryResult(
                items = emptyList(),
                callLogPermissionGranted = false,
                contactsPermissionGranted = hasContactsPermission,
            )
        }

        val items = groupRecentCallRows(
            rows = rows,
            maxItems = effectiveMaxItems,
            resolveContactName = { raw, canonical ->
                if (hasContactsPermission) {
                    lookupContactName(
                        context = context,
                        rawNumber = raw.ifBlank { canonical },
                        hasContactsPermission = true,
                    )
                } else {
                    null
                }
            },
        )
        return RecentCallQueryResult(
            items = items,
            callLogPermissionGranted = true,
            contactsPermissionGranted = hasContactsPermission,
        )
    }

    fun resolveContactNamesFromSources(
        rawNumbers: Collection<String>,
        resolveFromContacts: (rawNumber: String, canonicalNumber: String) -> String? = { _, _ -> null },
        loadCallLogRows: (unresolvedCanonicals: Set<String>) -> List<RawCallLogRow> = { emptyList() },
    ): Map<String, String> {
        if (rawNumbers.isEmpty()) return emptyMap()

        val targetsByCanonical = LinkedHashMap<String, String>()
        for (raw in rawNumbers) {
            val trimmed = raw.trim()
            val canonical = CallNumberMatcher.normalize(trimmed)
            if (canonical.isEmpty()) continue
            targetsByCanonical.putIfAbsent(canonical, trimmed)
        }
        if (targetsByCanonical.isEmpty()) return emptyMap()

        val resolved = LinkedHashMap<String, String>()
        for ((canonical, raw) in targetsByCanonical) {
            val contactName = resolveFromContacts(raw, canonical)?.trim().orEmpty()
            if (contactName.isNotEmpty()) {
                resolved[canonical] = contactName
            }
        }

        val unresolved = targetsByCanonical.keys.filterNot { it in resolved }.toSet()
        if (unresolved.isNotEmpty()) {
            val bestFallbackByCanonical = HashMap<String, Pair<Long, String>>()
            for (row in loadCallLogRows(unresolved)) {
                val canonical = CallNumberMatcher.normalize(row.rawNumber)
                if (canonical !in unresolved) continue
                val cachedName = sanitizeCachedName(row.cachedName, canonical)
                if (cachedName.isEmpty()) continue
                val existing = bestFallbackByCanonical[canonical]
                if (existing == null || row.timestampMs > existing.first) {
                    bestFallbackByCanonical[canonical] = row.timestampMs to cachedName
                }
            }
            for (canonical in targetsByCanonical.keys) {
                val fallback = bestFallbackByCanonical[canonical]?.second
                if (!fallback.isNullOrEmpty()) {
                    resolved[canonical] = fallback
                }
            }
        }

        return resolved
    }

    fun lookupContactNames(
        context: Context,
        rawNumbers: Collection<String>,
        hasContactsPermission: Boolean,
        hasCallLogPermission: Boolean,
    ): Map<String, String> {
        if (rawNumbers.isEmpty() || (!hasContactsPermission && !hasCallLogPermission)) {
            return emptyMap()
        }
        return resolveContactNamesFromSources(
            rawNumbers = rawNumbers,
            resolveFromContacts = { raw, canonical ->
                if (hasContactsPermission) {
                    lookupContactName(
                        context = context,
                        rawNumber = raw.ifBlank { canonical },
                        hasContactsPermission = true,
                    )
                } else {
                    null
                }
            },
            loadCallLogRows = { unresolvedCanonicals ->
                if (!hasCallLogPermission || unresolvedCanonicals.isEmpty()) {
                    emptyList()
                } else {
                    queryCallLogCachedNames(context, unresolvedCanonicals)
                }
            },
        )
    }

    private fun queryCallLogCachedNames(
        context: Context,
        unresolvedCanonicals: Set<String>,
    ): List<RawCallLogRow> {
        val projection = arrayOf(
            CallLog.Calls.NUMBER,
            CallLog.Calls.CACHED_NAME,
            CallLog.Calls.DATE,
        )
        val remaining = unresolvedCanonicals.toMutableSet()
        val rows = ArrayList<RawCallLogRow>(remaining.size)
        try {
            context.contentResolver.query(
                CallLog.Calls.CONTENT_URI,
                projection,
                null,
                null,
                "${CallLog.Calls.DATE} DESC",
            )?.use { cursor ->
                val numberIdx = cursor.getColumnIndex(CallLog.Calls.NUMBER)
                val nameIdx = cursor.getColumnIndex(CallLog.Calls.CACHED_NAME)
                val dateIdx = cursor.getColumnIndex(CallLog.Calls.DATE)

                var scanned = 0
                while (cursor.moveToNext() && scanned < MAX_SCAN_ROWS && remaining.isNotEmpty()) {
                    scanned += 1
                    val rawNumber = if (numberIdx >= 0) cursor.getString(numberIdx) else null
                    val canonical = CallNumberMatcher.normalize(rawNumber)
                    if (canonical !in remaining) continue
                    val cachedName = if (nameIdx >= 0) cursor.getString(nameIdx) else null
                    val sanitized = sanitizeCachedName(cachedName, canonical)
                    if (sanitized.isEmpty()) continue
                    val timestampMs = if (dateIdx >= 0) cursor.getLong(dateIdx) else 0L
                    rows.add(
                        RawCallLogRow(
                            rawNumber = rawNumber,
                            cachedName = sanitized,
                            timestampMs = timestampMs,
                            callType = TYPE_OTHER,
                        ),
                    )
                    remaining.remove(canonical)
                }
            }
        } catch (_: SecurityException) {
            return rows
        } catch (_: Exception) {
            return rows
        }
        return rows
    }

    fun lookupContactName(
        context: Context,
        rawNumber: String,
        hasContactsPermission: Boolean,
    ): String? {
        if (!hasContactsPermission) return null
        val trimmed = rawNumber.trim()
        if (trimmed.isEmpty()) return null

        val canonical = CallNumberMatcher.normalize(trimmed)
        val candidates = LinkedHashSet<String>()
        candidates.add(trimmed)
        if (canonical.isNotEmpty()) {
            candidates.add(canonical)
            if (canonical.startsWith("0") && canonical.length in 9..11) {
                candidates.add("+84${canonical.substring(1)}")
            }
        }

        val projection = arrayOf(ContactsContract.PhoneLookup.DISPLAY_NAME)
        for (candidate in candidates) {
            val uri = Uri.withAppendedPath(
                ContactsContract.PhoneLookup.CONTENT_FILTER_URI,
                Uri.encode(candidate),
            )
            try {
                context.contentResolver.query(uri, projection, null, null, null)?.use { cursor ->
                    if (cursor.moveToFirst()) {
                        val nameIdx = cursor.getColumnIndex(ContactsContract.PhoneLookup.DISPLAY_NAME)
                        val displayName = if (nameIdx >= 0) cursor.getString(nameIdx)?.trim() else null
                        if (!displayName.isNullOrEmpty()) {
                            return displayName
                        }
                    }
                }
            } catch (_: SecurityException) {
                return null
            } catch (_: Exception) {
                continue
            }
        }
        return null
    }
}
