package com.scamshield.scamshield_mobile.call

import android.provider.CallLog
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class RecentCallLogReaderTest {
    @Test
    fun groupRecentCallRowsIncludesAllCallTypesDeduplicatesCanonicalAndCountsCalls() {
        val base = 1_750_000_000_000L
        val rows = listOf(
            RawCallLogRow(
                rawNumber = "+84 912 345 678",
                cachedName = null,
                timestampMs = base + 5_000L,
                callType = RecentCallLogReader.TYPE_MISSED,
            ),
            RawCallLogRow(
                rawNumber = "0912345678",
                cachedName = "Anh Nam",
                timestampMs = base + 2_000L,
                callType = RecentCallLogReader.TYPE_INCOMING,
            ),
            RawCallLogRow(
                rawNumber = "0084912345678",
                cachedName = "",
                timestampMs = base + 1_000L,
                callType = RecentCallLogReader.TYPE_REJECTED,
            ),
            RawCallLogRow(
                rawNumber = "19001234",
                cachedName = null,
                timestampMs = base + 4_000L,
                callType = RecentCallLogReader.TYPE_OUTGOING,
            ),
            RawCallLogRow(
                rawNumber = "0988777666",
                cachedName = null,
                timestampMs = base + 3_000L,
                callType = RecentCallLogReader.TYPE_BLOCKED,
            ),
            RawCallLogRow(
                rawNumber = "0977111222",
                cachedName = null,
                timestampMs = base + 2_500L,
                callType = RecentCallLogReader.TYPE_OTHER,
            ),
            RawCallLogRow(
                rawNumber = "-1",
                cachedName = null,
                timestampMs = base + 9_000L,
                callType = RecentCallLogReader.TYPE_INCOMING,
            ),
            RawCallLogRow(
                rawNumber = "Private",
                cachedName = null,
                timestampMs = base + 8_000L,
                callType = RecentCallLogReader.TYPE_INCOMING,
            ),
        )

        val result = RecentCallLogReader.groupRecentCallRows(rows = rows, maxItems = 20)
        assertEquals(4, result.size)

        val first = result[0]
        assertEquals("0912345678", first.canonicalNumber)
        assertEquals("+84 912 345 678", first.rawNumber)
        assertEquals(base + 5_000L, first.latestTimestampMs)
        assertEquals(3, first.callCount)
        assertEquals(RecentCallLogReader.TYPE_MISSED, first.latestCallType)
        assertEquals("Anh Nam", first.contactName)
        assertTrue(first.inContacts)

        assertEquals("19001234", result[1].canonicalNumber)
        assertEquals(RecentCallLogReader.TYPE_OUTGOING, result[1].latestCallType)
        assertFalse(result[1].inContacts)

        assertEquals("0988777666", result[2].canonicalNumber)
        assertEquals(RecentCallLogReader.TYPE_BLOCKED, result[2].latestCallType)

        assertEquals("0977111222", result[3].canonicalNumber)
        assertEquals(RecentCallLogReader.TYPE_OTHER, result[3].latestCallType)
    }

    @Test
    fun groupRecentCallRowsCapsAtMaxTwentyAndInvokesContactResolverOnlyForTopItems() {
        val base = 1_750_000_000_000L
        val rows = (1..25).map { idx ->
            RawCallLogRow(
                rawNumber = "09000000${idx.toString().padStart(2, '0')}",
                cachedName = null,
                timestampMs = base + idx * 1_000L,
                callType = RecentCallLogReader.TYPE_INCOMING,
            )
        }
        val resolvedCanonicals = ArrayList<String>()

        val result = RecentCallLogReader.groupRecentCallRows(
            rows = rows,
            maxItems = RecentCallLogReader.DEFAULT_MAX_ITEMS,
            resolveContactName = { _, canonical ->
                resolvedCanonicals.add(canonical)
                if (canonical == "0900000025") "Mẹ" else null
            },
        )

        assertEquals(20, result.size)
        assertEquals(20, resolvedCanonicals.size)
        assertEquals("0900000025", result.first().canonicalNumber)
        assertEquals("Mẹ", result.first().contactName)
        assertTrue(result.first().inContacts)
        assertEquals("0900000006", result.last().canonicalNumber)
        assertFalse(result.last().inContacts)
    }

    @Test
    fun groupRecentCallRowsPrefersResolvedContactsNameOverCachedName() {
        val rows = listOf(
            RawCallLogRow(
                rawNumber = "0911222333",
                cachedName = "Old Name",
                timestampMs = 1_750_000_000_000L,
                callType = RecentCallLogReader.TYPE_INCOMING,
            ),
        )

        val result = RecentCallLogReader.groupRecentCallRows(
            rows = rows,
            resolveContactName = { _, _ -> "Updated Name" },
        )

        assertEquals(1, result.size)
        assertEquals("Updated Name", result.single().contactName)
        assertTrue(result.single().inContacts)
    }

    @Test
    fun groupRecentCallRowsIgnoresCachedNameThatOnlyEchoesPhoneNumber() {
        val rows = listOf(
            RawCallLogRow(
                rawNumber = "+84 912 345 678",
                cachedName = "0912 345 678",
                timestampMs = 1_750_000_000_000L,
                callType = RecentCallLogReader.TYPE_INCOMING,
            ),
        )

        val result = RecentCallLogReader.groupRecentCallRows(rows = rows)

        assertEquals(1, result.size)
        assertEquals("", result.single().contactName)
        assertFalse(result.single().inContacts)
    }

    @Test
    fun mapAndroidCallTypeCoversAllKnownAndUnknownTypes() {
        assertEquals(RecentCallLogReader.TYPE_INCOMING, RecentCallLogReader.mapAndroidCallType(CallLog.Calls.INCOMING_TYPE))
        assertEquals(RecentCallLogReader.TYPE_OUTGOING, RecentCallLogReader.mapAndroidCallType(CallLog.Calls.OUTGOING_TYPE))
        assertEquals(RecentCallLogReader.TYPE_MISSED, RecentCallLogReader.mapAndroidCallType(CallLog.Calls.MISSED_TYPE))
        assertEquals(RecentCallLogReader.TYPE_REJECTED, RecentCallLogReader.mapAndroidCallType(CallLog.Calls.REJECTED_TYPE))
        assertEquals(RecentCallLogReader.TYPE_BLOCKED, RecentCallLogReader.mapAndroidCallType(CallLog.Calls.BLOCKED_TYPE))
        assertEquals(RecentCallLogReader.TYPE_OTHER, RecentCallLogReader.mapAndroidCallType(999))
    }

    @Test
    fun resolveContactNamesFromSourcesPrioritizesContactsFallsBackToCallLogAndIgnoresPhoneEcho() {
        val contactsLookups = ArrayList<String>()
        var requestedFallbackFor: Set<String> = emptySet()

        val resolved = RecentCallLogReader.resolveContactNamesFromSources(
            rawNumbers = listOf(
                "+84 912 345 678",
                "0912345678",
                "0988777666",
                "0977111222",
                "0966555444",
                "",
            ),
            resolveFromContacts = { _, canonical ->
                contactsLookups.add(canonical)
                when (canonical) {
                    "0912345678" -> "Anh Nam"
                    else -> null
                }
            },
            loadCallLogRows = { unresolved ->
                requestedFallbackFor = unresolved
                listOf(
                    RawCallLogRow(
                        rawNumber = "0912345678",
                        cachedName = "Stale Cached Name",
                        timestampMs = 5_000L,
                        callType = RecentCallLogReader.TYPE_INCOMING,
                    ),
                    RawCallLogRow(
                        rawNumber = "0988777666",
                        cachedName = "Chị Hoa Cũ",
                        timestampMs = 1_000L,
                        callType = RecentCallLogReader.TYPE_INCOMING,
                    ),
                    RawCallLogRow(
                        rawNumber = "+84 988 777 666",
                        cachedName = "Chị Hoa Mới",
                        timestampMs = 4_000L,
                        callType = RecentCallLogReader.TYPE_MISSED,
                    ),
                    RawCallLogRow(
                        rawNumber = "+84 977 111 222",
                        cachedName = "0977 111 222",
                        timestampMs = 3_000L,
                        callType = RecentCallLogReader.TYPE_INCOMING,
                    ),
                )
            },
        )

        assertEquals(listOf("0912345678", "0988777666", "0977111222", "0966555444"), contactsLookups)
        assertEquals(setOf("0988777666", "0977111222", "0966555444"), requestedFallbackFor)
        assertEquals(
            mapOf(
                "0912345678" to "Anh Nam",
                "0988777666" to "Chị Hoa Mới",
            ),
            resolved,
        )
    }

    @Test
    fun resolveContactNamesFromSourcesSkipsCallLogQueryWhenContactsResolvesAllNumbers() {
        var callLogQueried = false
        val resolved = RecentCallLogReader.resolveContactNamesFromSources(
            rawNumbers = listOf("+84 912 345 678", "0912345678"),
            resolveFromContacts = { _, _ -> "Mẹ" },
            loadCallLogRows = {
                callLogQueried = true
                emptyList()
            },
        )

        assertFalse(callLogQueried)
        assertEquals(mapOf("0912345678" to "Mẹ"), resolved)
    }
}
