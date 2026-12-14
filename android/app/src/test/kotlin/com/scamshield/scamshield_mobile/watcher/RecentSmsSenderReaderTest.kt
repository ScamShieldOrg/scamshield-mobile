package com.scamshield.scamshield_mobile.watcher

import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.net.Uri
import androidx.test.core.app.ApplicationProvider
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowContentResolver

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class RecentSmsSenderReaderTest {
    @Test
    fun groupRecentSmsSenderRowsNormalizesDeduplicatesCountsAndSortsDescending() {
        val base = 1_750_000_000_000L
        val rows = listOf(
            RawSmsSenderRow(rawSender = "+84 912-345-678", timestampMs = base + 5_000L),
            RawSmsSenderRow(rawSender = "0912345678", timestampMs = base + 2_000L),
            RawSmsSenderRow(rawSender = "0084912345678", timestampMs = base + 1_000L),
            RawSmsSenderRow(rawSender = "  VPBank  ", timestampMs = base + 7_000L),
            RawSmsSenderRow(rawSender = "vpbank", timestampMs = base + 3_000L),
            RawSmsSenderRow(rawSender = "1900 1234", timestampMs = base + 4_000L),
            RawSmsSenderRow(rawSender = "", timestampMs = base + 9_000L),
            RawSmsSenderRow(rawSender = "   ", timestampMs = base + 9_000L),
            RawSmsSenderRow(rawSender = "-1", timestampMs = base + 9_000L),
            RawSmsSenderRow(rawSender = "A", timestampMs = base + 9_000L),
            RawSmsSenderRow(rawSender = "---", timestampMs = base + 9_000L),
            RawSmsSenderRow(rawSender = "X".repeat(41), timestampMs = base + 9_000L),
        )

        val result = RecentSmsSenderReader.groupRecentSmsSenderRows(
            rows = rows,
            maxItems = 50,
            resolveContactName = { _, canonical ->
                if (canonical == "0912345678") "Anh Nam" else null
            },
        )

        assertEquals(3, result.size)

        assertEquals("VPBANK", result[0].canonicalSender)
        assertEquals("VPBank", result[0].rawSender)
        assertEquals("", result[0].contactName)
        assertEquals(base + 7_000L, result[0].latestTimestampMs)
        assertEquals(2, result[0].messageCount)

        assertEquals("0912345678", result[1].canonicalSender)
        assertEquals("+84 912-345-678", result[1].rawSender)
        assertEquals("Anh Nam", result[1].contactName)
        assertEquals(base + 5_000L, result[1].latestTimestampMs)
        assertEquals(3, result[1].messageCount)

        assertEquals("19001234", result[2].canonicalSender)
        assertEquals("1900 1234", result[2].rawSender)
        assertEquals(1, result[2].messageCount)
    }

    @Test
    fun groupRecentSmsSenderRowsCapsAtMaxItemsAndOnlyResolvesContactsForTopSenders() {
        val base = 1_750_000_000_000L
        val rows = (1..30).map { idx ->
            RawSmsSenderRow(
                rawSender = "09000000${idx.toString().padStart(2, '0')}",
                timestampMs = base + idx * 1_000L,
            )
        }
        val resolvedCanonicals = ArrayList<String>()

        val result = RecentSmsSenderReader.groupRecentSmsSenderRows(
            rows = rows,
            maxItems = 10,
            resolveContactName = { _, canonical ->
                resolvedCanonicals.add(canonical)
                if (canonical == "0900000030") "Mẹ" else null
            },
        )

        assertEquals(10, result.size)
        assertEquals(10, resolvedCanonicals.size)
        assertEquals("0900000030", result.first().canonicalSender)
        assertEquals("Mẹ", result.first().contactName)
        assertEquals("0900000021", result.last().canonicalSender)
    }

    @Test
    fun groupRecentSmsSenderRowsUpdatesRawSenderWhenNewerRowArrivesLater() {
        val rows = listOf(
            RawSmsSenderRow(rawSender = "0987654321", timestampMs = 1_000L),
            RawSmsSenderRow(rawSender = "+84 987 654 321", timestampMs = 5_000L),
            RawSmsSenderRow(rawSender = "84987654321", timestampMs = 2_000L),
        )

        val result = RecentSmsSenderReader.groupRecentSmsSenderRows(rows = rows)
        assertEquals(1, result.size)
        assertEquals("0987654321", result.single().canonicalSender)
        assertEquals("+84 987 654 321", result.single().rawSender)
        assertEquals(5_000L, result.single().latestTimestampMs)
        assertEquals(3, result.single().messageCount)
    }

    @Test
    fun groupRecentSmsSenderRowsReturnsEmptyForZeroMaxOrEmptyInput() {
        assertTrue(RecentSmsSenderReader.groupRecentSmsSenderRows(emptyList()).isEmpty())
        assertTrue(
            RecentSmsSenderReader.groupRecentSmsSenderRows(
                rows = listOf(RawSmsSenderRow("0987654321", 1_000L)),
                maxItems = 0,
            ).isEmpty(),
        )
    }

    @Test
    fun queryRecentSendersReturnsPermissionDeniedOnSecurityExceptionAndPropagatesOtherErrors() {
        val context = ApplicationProvider.getApplicationContext<Context>()

        ShadowContentResolver.registerProviderInternal(
            "sms",
            ThrowingSmsProvider { throw SecurityException("READ_SMS denied") },
        )
        val deniedResult = RecentSmsSenderReader.queryRecentSenders(
            context = context,
            smsPermissionGranted = true,
            contactsPermissionGranted = false,
        )
        assertFalse(deniedResult["smsPermissionGranted"] as Boolean)
        assertTrue((deniedResult["items"] as List<*>).isEmpty())

        ShadowContentResolver.registerProviderInternal(
            "sms",
            ThrowingSmsProvider { throw IllegalStateException("SMS provider crashed") },
        )
        var propagated: IllegalStateException? = null
        try {
            RecentSmsSenderReader.queryRecentSenders(
                context = context,
                smsPermissionGranted = true,
                contactsPermissionGranted = false,
            )
        } catch (error: IllegalStateException) {
            propagated = error
        }
        assertEquals("SMS provider crashed", propagated?.message)
    }

    private class ThrowingSmsProvider(
        private val onQuery: () -> Cursor?,
    ) : ContentProvider() {
        override fun onCreate(): Boolean = true
        override fun query(
            uri: Uri,
            projection: Array<out String>?,
            selection: String?,
            selectionArgs: Array<out String>?,
            sortOrder: String?,
        ): Cursor? = onQuery()

        override fun getType(uri: Uri): String? = null
        override fun insert(uri: Uri, values: ContentValues?): Uri? = null
        override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int = 0
        override fun update(
            uri: Uri,
            values: ContentValues?,
            selection: String?,
            selectionArgs: Array<out String>?,
        ): Int = 0
    }
}
