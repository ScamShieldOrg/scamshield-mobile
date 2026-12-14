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
    fun nativeSmsBlockIntentsBuildsSmstoViewIntentAndRejectsBlank() {
        assertNull(NativeSmsBlockIntents.createSmsThreadIntent("   "))
        val intent = NativeSmsBlockIntents.createSmsThreadIntent(" +84782513469 ")
        assertNotNull(intent)
        assertEquals(Intent.ACTION_VIEW, intent!!.action)
        assertEquals("smsto", intent.data?.scheme)
        assertEquals("+84782513469", intent.data?.schemeSpecificPart)
        assertTrue((intent.flags and Intent.FLAG_ACTIVITY_NEW_TASK) != 0)
    }
}
