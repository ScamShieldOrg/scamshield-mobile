package com.scamshield.scamshield_mobile.watcher

import android.content.Context
import android.provider.Telephony
import com.scamshield.scamshield_mobile.call.RecentCallLogReader

data class RawSmsSenderRow(
    val rawSender: String?,
    val timestampMs: Long,
)

data class RecentSmsSenderSummary(
    val canonicalSender: String,
    val rawSender: String,
    val contactName: String,
    val latestTimestampMs: Long,
    val messageCount: Int,
) {
    fun toMap(): Map<String, Any?> = mapOf(
        "canonicalSender" to canonicalSender,
        "rawSender" to rawSender,
        "contactName" to contactName,
        "latestTimestampMs" to latestTimestampMs,
        "messageCount" to messageCount,
    )
}

object RecentSmsSenderReader {
    const val DEFAULT_MAX_ITEMS = 50
    private const val MAX_SCAN_ROWS = 2_000

    private class GroupedAccumulator(
        val canonicalSender: String,
        var rawSender: String,
        var latestTimestampMs: Long,
        var messageCount: Int,
    )

    fun groupRecentSmsSenderRows(
        rows: List<RawSmsSenderRow>,
        maxItems: Int = DEFAULT_MAX_ITEMS,
        resolveContactName: (rawSender: String, canonicalSender: String) -> String? = { _, _ -> null },
    ): List<RecentSmsSenderSummary> {
        if (maxItems <= 0 || rows.isEmpty()) return emptyList()

        val grouped = LinkedHashMap<String, GroupedAccumulator>()
        for (row in rows) {
            val sanitized = SmsAnalysisRepository.sanitizeWatchedSender(row.rawSender) ?: continue
            val canonical = sanitized.first
            val rawDisplay = sanitized.second
            val existing = grouped[canonical]
            if (existing == null) {
                grouped[canonical] = GroupedAccumulator(
                    canonicalSender = canonical,
                    rawSender = rawDisplay,
                    latestTimestampMs = row.timestampMs,
                    messageCount = 1,
                )
            } else {
                existing.messageCount += 1
                if (row.timestampMs > existing.latestTimestampMs) {
                    existing.latestTimestampMs = row.timestampMs
                    existing.rawSender = rawDisplay
                }
            }
        }

        val sortedTop = grouped.values
            .sortedWith(
                compareByDescending<GroupedAccumulator> { it.latestTimestampMs }
                    .thenBy { it.canonicalSender },
            )
            .take(maxItems)

        return sortedTop.map { acc ->
            val resolvedName = resolveContactName(acc.rawSender, acc.canonicalSender)?.trim().orEmpty()
            RecentSmsSenderSummary(
                canonicalSender = acc.canonicalSender,
                rawSender = acc.rawSender,
                contactName = resolvedName,
                latestTimestampMs = acc.latestTimestampMs,
                messageCount = acc.messageCount,
            )
        }
    }

    fun queryRecentSenders(
        context: Context,
        smsPermissionGranted: Boolean,
        contactsPermissionGranted: Boolean,
        maxItems: Int = DEFAULT_MAX_ITEMS,
    ): Map<String, Any?> {
        if (!smsPermissionGranted) {
            return mapOf(
                "smsPermissionGranted" to false,
                "contactsPermissionGranted" to contactsPermissionGranted,
                "items" to emptyList<Map<String, Any?>>(),
            )
        }

        val effectiveMaxItems = maxItems.coerceIn(1, 100)
        val projection = arrayOf(
            Telephony.Sms.Inbox.ADDRESS,
            Telephony.Sms.Inbox.DATE,
        )
        val rows = ArrayList<RawSmsSenderRow>()
        try {
            context.contentResolver.query(
                Telephony.Sms.Inbox.CONTENT_URI,
                projection,
                null,
                null,
                "${Telephony.Sms.Inbox.DATE} DESC",
            )?.use { cursor ->
                val addressIdx = cursor.getColumnIndex(Telephony.Sms.Inbox.ADDRESS)
                val dateIdx = cursor.getColumnIndex(Telephony.Sms.Inbox.DATE)

                var scanned = 0
                while (cursor.moveToNext() && scanned < MAX_SCAN_ROWS) {
                    scanned += 1
                    val rawAddress = if (addressIdx >= 0) cursor.getString(addressIdx) else null
                    val timestampMs = if (dateIdx >= 0) cursor.getLong(dateIdx) else 0L
                    rows.add(
                        RawSmsSenderRow(
                            rawSender = rawAddress,
                            timestampMs = timestampMs,
                        ),
                    )
                }
            }
        } catch (_: SecurityException) {
            return mapOf(
                "smsPermissionGranted" to false,
                "contactsPermissionGranted" to contactsPermissionGranted,
                "items" to emptyList<Map<String, Any?>>(),
            )
        } catch (_: Exception) {
            return mapOf(
                "smsPermissionGranted" to true,
                "contactsPermissionGranted" to contactsPermissionGranted,
                "items" to emptyList<Map<String, Any?>>(),
            )
        }

        val items = groupRecentSmsSenderRows(
            rows = rows,
            maxItems = effectiveMaxItems,
            resolveContactName = { raw, canonical ->
                if (!contactsPermissionGranted || canonical.any { it.isLetter() }) {
                    null
                } else {
                    RecentCallLogReader.lookupContactName(
                        context = context,
                        rawNumber = raw.ifBlank { canonical },
                        hasContactsPermission = true,
                    )
                }
            },
        )
        return mapOf(
            "smsPermissionGranted" to true,
            "contactsPermissionGranted" to contactsPermissionGranted,
            "items" to items.map { it.toMap() },
        )
    }
}
