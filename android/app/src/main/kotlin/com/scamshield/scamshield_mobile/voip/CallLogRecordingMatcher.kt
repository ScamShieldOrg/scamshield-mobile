package com.scamshield.scamshield_mobile.voip

import android.content.Context
import android.provider.CallLog
import com.scamshield.scamshield_mobile.call.CallNumberMatcher
import java.text.Normalizer
import kotlin.math.abs

data class CallLogEntry(
    val number: String,
    val cachedName: String,
    val dateMs: Long,
    val durationSec: Long,
    val direction: String,
) {
    val endedAtMs: Long get() = dateMs + durationSec * 1000L
}

object CallLogRecordingMatcher {
    private const val WINDOW_BEFORE_END_MS = 15_000L
    private const val WINDOW_AFTER_END_MS = 45_000L

    fun queryRecentCalls(
        context: Context,
        minTimestampMs: Long,
        maxTimestampMs: Long? = null,
        limit: Int = 250,
    ): List<CallLogEntry> {
        if (limit <= 0) return emptyList()

        val projection = arrayOf(
            CallLog.Calls.NUMBER,
            CallLog.Calls.CACHED_NAME,
            CallLog.Calls.DATE,
            CallLog.Calls.DURATION,
            CallLog.Calls.TYPE,
        )
        val selectionParts = ArrayList<String>(4)
        val selectionArgs = ArrayList<String>(4)
        selectionParts.add("${CallLog.Calls.DATE} >= ?")
        selectionArgs.add(minTimestampMs.toString())
        if (maxTimestampMs != null) {
            selectionParts.add("${CallLog.Calls.DATE} <= ?")
            selectionArgs.add(maxTimestampMs.toString())
        }
        selectionParts.add("${CallLog.Calls.DURATION} > 0")
        selectionParts.add(
            "${CallLog.Calls.TYPE} IN (${CallLog.Calls.INCOMING_TYPE}, ${CallLog.Calls.OUTGOING_TYPE})",
        )

        val out = ArrayList<CallLogEntry>()
        try {
            context.contentResolver.query(
                CallLog.Calls.CONTENT_URI,
                projection,
                selectionParts.joinToString(" AND "),
                selectionArgs.toTypedArray(),
                "${CallLog.Calls.DATE} DESC",
            )?.use { cursor ->
                val numberIdx = cursor.getColumnIndex(CallLog.Calls.NUMBER)
                val nameIdx = cursor.getColumnIndex(CallLog.Calls.CACHED_NAME)
                val dateIdx = cursor.getColumnIndex(CallLog.Calls.DATE)
                val durationIdx = cursor.getColumnIndex(CallLog.Calls.DURATION)
                val typeIdx = cursor.getColumnIndex(CallLog.Calls.TYPE)

                while (cursor.moveToNext() && out.size < limit) {
                    val rawNumber = if (numberIdx >= 0) cursor.getString(numberIdx) else null
                    val sanitizedNumber = CallNumberMatcher.sanitizePhoneNumber(rawNumber) ?: continue
                    val durationSec = if (durationIdx >= 0) cursor.getLong(durationIdx) else 0L
                    if (durationSec <= 0L) continue
                    val type = if (typeIdx >= 0) cursor.getInt(typeIdx) else -1
                    val direction = when (type) {
                        CallLog.Calls.INCOMING_TYPE -> AnalyzedCallRecord.DIRECTION_INCOMING
                        CallLog.Calls.OUTGOING_TYPE -> AnalyzedCallRecord.DIRECTION_OUTGOING
                        else -> continue
                    }
                    val dateMs = if (dateIdx >= 0) cursor.getLong(dateIdx) else 0L
                    val cachedName = if (nameIdx >= 0) cursor.getString(nameIdx)?.trim().orEmpty() else ""
                    out.add(
                        CallLogEntry(
                            number = sanitizedNumber,
                            cachedName = cachedName,
                            dateMs = dateMs,
                            durationSec = durationSec,
                            direction = direction,
                        ),
                    )
                }
            }
        } catch (_: SecurityException) {
            return emptyList()
        }
        return out
    }

    fun matchRecording(
        candidate: RecordingCandidate,
        callLogs: List<CallLogEntry>,
        preferredCallNumber: String? = null,
    ): CallLogEntry? {
        if (callLogs.isEmpty()) return null

        val eligible = callLogs.filter { entry ->
            val delta = candidate.lastModifiedMs - entry.endedAtMs
            delta in -WINDOW_BEFORE_END_MS..WINDOW_AFTER_END_MS &&
                !RecordingFolderScanner.hasConflictingCallerNumber(candidate.displayName, entry.number)
        }
        if (eligible.isEmpty()) return null

        val sanitizedPreferred = CallNumberMatcher.sanitizePhoneNumber(preferredCallNumber)
        val normalizedDisplayName = normalizeForMatch(candidate.displayName)

        return eligible.minWithOrNull(
            compareBy<CallLogEntry>(
                { entry -> !(sanitizedPreferred != null && numbersMatch(entry.number, sanitizedPreferred)) },
                { entry -> !RecordingFolderScanner.matchesCallerNumber(candidate.displayName, entry.number) },
                { entry -> !filenameContainsContactName(normalizedDisplayName, entry.cachedName) },
                { entry -> abs(candidate.lastModifiedMs - entry.endedAtMs) },
                { entry -> -entry.endedAtMs },
            ),
        )
    }

    internal fun numbersMatch(first: String?, second: String?): Boolean {
        val validFirst = CallNumberMatcher.sanitizePhoneNumber(first) ?: return false
        val validSecond = CallNumberMatcher.sanitizePhoneNumber(second) ?: return false
        val firstCanonical = CallNumberMatcher.normalize(validFirst)
        val secondCanonical = CallNumberMatcher.normalize(validSecond)
        if (firstCanonical.length < CallNumberMatcher.MIN_VALID_PHONE_DIGITS ||
            secondCanonical.length < CallNumberMatcher.MIN_VALID_PHONE_DIGITS
        ) {
            return false
        }
        return firstCanonical == secondCanonical ||
            firstCanonical.takeLast(6) == secondCanonical.takeLast(6)
    }

    private fun filenameContainsContactName(normalizedDisplayName: String, cachedName: String): Boolean {
        val trimmed = cachedName.trim()
        if (trimmed.length < 2) return false
        val normalizedContact = normalizeForMatch(trimmed)
        return normalizedDisplayName.contains(normalizedContact, ignoreCase = true)
    }

    private fun normalizeForMatch(raw: String): String {
        return Normalizer.normalize(raw, Normalizer.Form.NFC)
    }
}
