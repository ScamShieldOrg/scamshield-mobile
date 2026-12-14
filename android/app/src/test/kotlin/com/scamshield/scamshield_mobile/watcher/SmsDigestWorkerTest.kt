package com.scamshield.scamshield_mobile.watcher

import android.content.Context
import android.content.Intent
import androidx.room.Room
import androidx.test.core.app.ApplicationProvider
import com.scamshield.scamshield_mobile.watcher.db.AnalyzedSmsEntity
import com.scamshield.scamshield_mobile.watcher.db.SmsAnalysisDatabase
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class SmsDigestWorkerTest {
    private lateinit var context: Context
    private lateinit var database: SmsAnalysisDatabase
    private lateinit var repository: SmsAnalysisRepository
    private val nowMs = AtomicLong(10_000_000L)

    private data class DigestCall(
        val interval: SmsNotificationInterval,
        val total: Int,
        val scam: Int,
        val safe: Int,
    )

    @Before
    fun setUp() {
        context = ApplicationProvider.getApplicationContext()
        database = Room.inMemoryDatabaseBuilder(context, SmsAnalysisDatabase::class.java)
            .allowMainThreadQueries()
            .build()
        repository = SmsAnalysisRepository(database = database, clock = { nowMs.get() })
        assertTrue(repository.setActiveAccount("user:1"))
    }

    @After
    fun tearDown() {
        database.close()
    }

    @Test
    fun noOpsAndCancelsScheduleWhenIntervalIsAll() {
        val cancels = AtomicInteger(0)
        val posted = ArrayList<DigestCall>()

        SmsDigestWorker.runDigestBlocking(
            appContext = context,
            repository = repository,
            nowMs = 10_000_000L,
            cancelSchedule = { cancels.incrementAndGet() },
            postDigest = { _, interval, total, scam, safe -> posted.add(DigestCall(interval, total, scam, safe)) },
        )

        assertEquals(1, cancels.get())
        assertTrue(posted.isEmpty())
        assertEquals(0L, repository.loadSettings().lastDigestAtMs)
    }

    @Test
    fun staysSilentWhenNoNewCompletedMessagesAndAdvancesLastDigestTimestamp() {
        nowMs.set(1_000_000L)
        assertTrue(
            repository.saveSettings(
                smsEnabled = true,
                zaloEnabled = true,
                zaloWhitelist = emptyList(),
                notificationIntervalMinutes = SmsNotificationInterval.ONE_HOUR.minutes,
            ),
        )
        assertEquals(1_000_000L, repository.loadSettings().lastDigestAtMs)

        // Message analyzed BEFORE digest was enabled should be excluded
        repository.upsertAnalyzedSms(
            AnalyzedSmsEntity(
                accountKey = "user:1",
                id = "historic-1",
                canonicalSender = "0987654321",
                rawSender = "0987654321",
                body = "Historic",
                receivedAtMs = 900_000L,
                status = AnalyzedSmsEntity.STATUS_COMPLETED,
                verdict = "SCAM_RISK",
                updatedAtMs = 950_000L,
            ),
        )
        // Analyzing/Failed messages after watermark should also be excluded
        repository.upsertAnalyzedSms(
            AnalyzedSmsEntity(
                accountKey = "user:1",
                id = "analyzing-1",
                canonicalSender = "0987654321",
                rawSender = "0987654321",
                body = "In progress",
                receivedAtMs = 2_000_000L,
                status = AnalyzedSmsEntity.STATUS_ANALYZING,
                updatedAtMs = 2_000_000L,
            ),
        )

        val posted = ArrayList<DigestCall>()
        SmsDigestWorker.runDigestBlocking(
            appContext = context,
            repository = repository,
            nowMs = 4_600_000L,
            cancelSchedule = {},
            postDigest = { _, interval, total, scam, safe -> posted.add(DigestCall(interval, total, scam, safe)) },
        )

        assertTrue(posted.isEmpty())
        assertEquals(4_600_000L, repository.loadSettings().lastDigestAtMs)
    }

    @Test
    fun countsCompletedSmsAndZaloMessagesAccuratelyAndAdvancesWatermark() {
        nowMs.set(5_000_000L)
        assertTrue(
            repository.saveSettings(
                smsEnabled = true,
                zaloEnabled = true,
                zaloWhitelist = emptyList(),
                notificationIntervalMinutes = SmsNotificationInterval.FOUR_HOURS.minutes,
            ),
        )

        repository.upsertAnalyzedSms(
            AnalyzedSmsEntity(
                accountKey = "user:1",
                id = "m-scam-sms",
                canonicalSender = "0987654321",
                rawSender = "0987654321",
                source = AnalyzedSmsEntity.SOURCE_SMS,
                body = "Scam 1",
                receivedAtMs = 5_100_000L,
                status = AnalyzedSmsEntity.STATUS_COMPLETED,
                verdict = "SCAM_RISK",
                updatedAtMs = 5_100_000L,
            ),
        )
        repository.upsertAnalyzedSms(
            AnalyzedSmsEntity(
                accountKey = "user:1",
                id = "m-scam-zalo",
                canonicalSender = "ZALO:NGUOI LA",
                rawSender = "Nguoi la",
                source = AnalyzedSmsEntity.SOURCE_ZALO,
                body = "Scam 2",
                receivedAtMs = 5_200_000L,
                status = AnalyzedSmsEntity.STATUS_COMPLETED,
                verdict = "HIGH",
                updatedAtMs = 5_200_000L,
            ),
        )
        repository.upsertAnalyzedSms(
            AnalyzedSmsEntity(
                accountKey = "user:1",
                id = "m-safe-sms",
                canonicalSender = "0911222333",
                rawSender = "0911222333",
                source = AnalyzedSmsEntity.SOURCE_SMS,
                body = "Safe 1",
                receivedAtMs = 5_300_000L,
                status = AnalyzedSmsEntity.STATUS_COMPLETED,
                verdict = "LOW_RISK",
                updatedAtMs = 5_300_000L,
            ),
        )
        repository.upsertAnalyzedSms(
            AnalyzedSmsEntity(
                accountKey = "user:2",
                id = "m-other-account",
                canonicalSender = "0911222333",
                rawSender = "0911222333",
                source = AnalyzedSmsEntity.SOURCE_SMS,
                body = "Other account",
                receivedAtMs = 5_400_000L,
                status = AnalyzedSmsEntity.STATUS_COMPLETED,
                verdict = "SCAM_RISK",
                updatedAtMs = 5_400_000L,
            ),
        )

        val posted = ArrayList<DigestCall>()
        SmsDigestWorker.runDigestBlocking(
            appContext = context,
            repository = repository,
            nowMs = 6_000_000L,
            cancelSchedule = {},
            postDigest = { _, interval, total, scam, safe -> posted.add(DigestCall(interval, total, scam, safe)) },
        )

        assertEquals(
            listOf(DigestCall(SmsNotificationInterval.FOUR_HOURS, total = 3, scam = 2, safe = 1)),
            posted,
        )
        assertEquals(6_000_000L, repository.loadSettings().lastDigestAtMs)

        // Running again with no newer messages stays silent
        SmsDigestWorker.runDigestBlocking(
            appContext = context,
            repository = repository,
            nowMs = 7_000_000L,
            cancelSchedule = {},
            postDigest = { _, interval, total, scam, safe -> posted.add(DigestCall(interval, total, scam, safe)) },
        )
        assertEquals(1, posted.size)
        assertEquals(7_000_000L, repository.loadSettings().lastDigestAtMs)
    }

    @Test
    fun fallsBackToIntervalWindowWhenLastDigestAtMsIsZero() {
        assertTrue(
            repository.saveSettings(
                smsEnabled = true,
                zaloEnabled = false,
                zaloWhitelist = emptyList(),
                notificationIntervalMinutes = SmsNotificationInterval.ONE_HOUR.minutes,
            ),
        )
        assertTrue(repository.updateLastDigestAtMs(0L))

        val now = 20_000_000L
        val oneHourMs = 60L * 60_000L
        repository.upsertAnalyzedSms(
            AnalyzedSmsEntity(
                accountKey = "user:1",
                id = "too-old",
                canonicalSender = "0987654321",
                rawSender = "0987654321",
                body = "Outside window",
                receivedAtMs = now - oneHourMs - 1_000L,
                status = AnalyzedSmsEntity.STATUS_COMPLETED,
                verdict = "SCAM_RISK",
                updatedAtMs = now - oneHourMs - 1_000L,
            ),
        )
        repository.upsertAnalyzedSms(
            AnalyzedSmsEntity(
                accountKey = "user:1",
                id = "inside-window",
                canonicalSender = "0987654321",
                rawSender = "0987654321",
                body = "Inside window",
                receivedAtMs = now - 60_000L,
                status = AnalyzedSmsEntity.STATUS_COMPLETED,
                verdict = "SAFE",
                updatedAtMs = now - 60_000L,
            ),
        )

        val posted = ArrayList<DigestCall>()
        SmsDigestWorker.runDigestBlocking(
            appContext = context,
            repository = repository,
            nowMs = now,
            cancelSchedule = {},
            postDigest = { _, interval, total, scam, safe -> posted.add(DigestCall(interval, total, scam, safe)) },
        )

        assertEquals(
            listOf(DigestCall(SmsNotificationInterval.ONE_HOUR, total = 1, scam = 0, safe = 1)),
            posted,
        )
    }

    @Test
    fun switchingDigestIntervalPreservesSuppressedMessagesAndExcludesFutureAndUnknownVerdicts() {
        nowMs.set(10_000_000L)
        assertTrue(
            repository.saveSettings(
                smsEnabled = true,
                zaloEnabled = false,
                zaloWhitelist = emptyList(),
                notificationIntervalMinutes = SmsNotificationInterval.FOUR_HOURS.minutes,
            ),
        )
        // Suppressed scam arrives at 10_100_000L
        repository.upsertAnalyzedSms(
            AnalyzedSmsEntity(
                accountKey = "user:1",
                id = "scam-suppressed",
                canonicalSender = "0987654321",
                rawSender = "0987654321",
                body = "Suppressed scam",
                receivedAtMs = 10_100_000L,
                status = AnalyzedSmsEntity.STATUS_COMPLETED,
                verdict = "SCAM_RISK",
                updatedAtMs = 10_100_000L,
            ),
        )
        // UNKNOWN verdict message arrives at 10_150_000L (should not inflate digest count)
        repository.upsertAnalyzedSms(
            AnalyzedSmsEntity(
                accountKey = "user:1",
                id = "unknown-1",
                canonicalSender = "0987654321",
                rawSender = "0987654321",
                body = "Uncertain",
                receivedAtMs = 10_150_000L,
                status = AnalyzedSmsEntity.STATUS_COMPLETED,
                verdict = "UNKNOWN",
                updatedAtMs = 10_150_000L,
            ),
        )
        // User switches 4h -> 1h at 10_200_000L
        nowMs.set(10_200_000L)
        assertTrue(
            repository.saveSettings(
                smsEnabled = true,
                zaloEnabled = false,
                zaloWhitelist = emptyList(),
                notificationIntervalMinutes = SmsNotificationInterval.ONE_HOUR.minutes,
            ),
        )
        assertEquals(10_000_000L, repository.loadSettings().lastDigestAtMs)

        // Message with updatedAtMs > worker nowMs must be deferred to the NEXT cycle (no double-counting)
        repository.upsertAnalyzedSms(
            AnalyzedSmsEntity(
                accountKey = "user:1",
                id = "future-1",
                canonicalSender = "0911222333",
                rawSender = "0911222333",
                body = "Completed right after window",
                receivedAtMs = 10_500_000L,
                status = AnalyzedSmsEntity.STATUS_COMPLETED,
                verdict = "SAFE",
                updatedAtMs = 10_600_000L,
            ),
        )

        val posted = ArrayList<DigestCall>()
        SmsDigestWorker.runDigestBlocking(
            appContext = context,
            repository = repository,
            nowMs = 10_500_000L,
            cancelSchedule = {},
            postDigest = { _, interval, total, scam, safe -> posted.add(DigestCall(interval, total, scam, safe)) },
        )

        assertEquals(
            listOf(DigestCall(SmsNotificationInterval.ONE_HOUR, total = 1, scam = 1, safe = 0)),
            posted,
        )
        assertEquals(10_500_000L, repository.loadSettings().lastDigestAtMs)

        // Next cycle picks up future-1 exactly once
        SmsDigestWorker.runDigestBlocking(
            appContext = context,
            repository = repository,
            nowMs = 11_000_000L,
            cancelSchedule = {},
            postDigest = { _, interval, total, scam, safe -> posted.add(DigestCall(interval, total, scam, safe)) },
        )
        assertEquals(
            DigestCall(SmsNotificationInterval.ONE_HOUR, total = 1, scam = 0, safe = 1),
            posted.last(),
        )
    }

    @Test
    fun cancelsScheduleWhenLoggedOutAndStaysSilentForUnknownOnlyBatch() {
        nowMs.set(10_000_000L)
        assertTrue(
            repository.saveSettings(
                smsEnabled = true,
                zaloEnabled = false,
                zaloWhitelist = emptyList(),
                notificationIntervalMinutes = SmsNotificationInterval.ONE_HOUR.minutes,
            ),
        )
        repository.upsertAnalyzedSms(
            AnalyzedSmsEntity(
                accountKey = "user:1",
                id = "unknown-only",
                canonicalSender = "0987654321",
                rawSender = "0987654321",
                body = "Uncertain only",
                receivedAtMs = 10_100_000L,
                status = AnalyzedSmsEntity.STATUS_COMPLETED,
                verdict = "UNKNOWN",
                updatedAtMs = 10_100_000L,
            ),
        )

        val posted = ArrayList<DigestCall>()
        val cancels = AtomicInteger(0)
        SmsDigestWorker.runDigestBlocking(
            appContext = context,
            repository = repository,
            nowMs = 10_200_000L,
            cancelSchedule = { cancels.incrementAndGet() },
            postDigest = { _, interval, total, scam, safe -> posted.add(DigestCall(interval, total, scam, safe)) },
        )
        assertTrue(posted.isEmpty())
        assertEquals(0, cancels.get())

        // Logged out -> cancels schedule
        assertTrue(repository.setActiveAccount(null))
        SmsDigestWorker.runDigestBlocking(
            appContext = context,
            repository = repository,
            nowMs = 10_300_000L,
            cancelSchedule = { cancels.incrementAndGet() },
            postDigest = { _, interval, total, scam, safe -> posted.add(DigestCall(interval, total, scam, safe)) },
        )
        assertEquals(1, cancels.get())
    }

    @Test
    fun nativeSmsBlockIntentsPreservesLiteralPlusStripsSpacesRejectsBrandnamesAndUsesSendTo() {
        assertNull(NativeSmsBlockIntents.createSmsThreadIntent("   "))
        assertNull(NativeSmsBlockIntents.createSmsThreadIntent("SMS"))
        assertNull(NativeSmsBlockIntents.createSmsThreadIntent("BCD QUOCGIA"))
        assertNull(NativeSmsBlockIntents.createSmsThreadIntent("Viettel"))
        assertNull(NativeSmsBlockIntents.createSmsThreadIntent("12"))

        val intlIntent = NativeSmsBlockIntents.createSmsThreadIntent(" +84 782 513 469 ")
        assertNotNull(intlIntent)
        assertEquals(Intent.ACTION_SENDTO, intlIntent!!.action)
        assertEquals("smsto", intlIntent.data?.scheme)
        assertEquals("+84782513469", intlIntent.data?.encodedSchemeSpecificPart)
        assertTrue((intlIntent.flags and Intent.FLAG_ACTIVITY_NEW_TASK) != 0)

        val shortcodeIntent = NativeSmsBlockIntents.createSmsThreadIntent("191")
        assertNotNull(shortcodeIntent)
        assertEquals("191", shortcodeIntent!!.data?.encodedSchemeSpecificPart)

        // When no SMS handler is installed in Robolectric, resolveSmsThreadIntent and openSmsThread return null/false
        assertNull(NativeSmsBlockIntents.resolveSmsThreadIntent(context, "+84782513469"))
        assertEquals(false, NativeSmsBlockIntents.openSmsThread(context, "BCD QUOCGIA"))
    }
}
