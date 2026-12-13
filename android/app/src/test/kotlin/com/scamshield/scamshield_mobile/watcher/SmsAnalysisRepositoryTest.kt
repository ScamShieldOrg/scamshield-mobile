package com.scamshield.scamshield_mobile.watcher

import android.app.NotificationManager
import android.content.Context
import android.content.pm.ApplicationInfo
import androidx.room.Room
import androidx.test.core.app.ApplicationProvider
import com.scamshield.scamshield_mobile.notifications.ScamShieldNotificationPublisher
import com.scamshield.scamshield_mobile.voip.PostCallConfigStore
import com.scamshield.scamshield_mobile.watcher.db.AnalyzedSmsEntity
import com.scamshield.scamshield_mobile.watcher.db.SmsAnalysisDatabase
import com.sun.net.httpserver.HttpServer
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.io.File
import java.net.InetSocketAddress
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class SmsAnalysisRepositoryTest {
    private lateinit var context: Context
    private lateinit var database: SmsAnalysisDatabase
    private lateinit var repository: SmsAnalysisRepository
    private val nowMs = AtomicLong(1_750_000_000_000L)

    @Before
    fun setUp() {
        context = ApplicationProvider.getApplicationContext()
        context.applicationInfo.flags = context.applicationInfo.flags or ApplicationInfo.FLAG_DEBUGGABLE
        database = Room.inMemoryDatabaseBuilder(context, SmsAnalysisDatabase::class.java)
            .allowMainThreadQueries()
            .build()
        repository = SmsAnalysisRepository(
            database = database,
            clock = { nowMs.get() },
        )
        SmsAnalysisRepository.setInstanceForTesting(repository)
        WatcherStore.dedupCache.clear()
        WatcherStore.clearLogs(context)
        WatcherStore.saveAuthToken(context, null)
        PostCallConfigStore.saveAuthToken(context, null)
        ScamShieldNotificationPublisher.resetForTesting()
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.cancelAll()
        assertTrue(repository.setActiveAccount("user:1"))
    }

    @After
    fun tearDown() {
        SmsAnalysisRepository.setInstanceForTesting(null)
        WatcherStore.dedupCache.clear()
        WatcherStore.saveAuthToken(context, null)
        PostCallConfigStore.saveAuthToken(context, null)
        ScamShieldNotificationPublisher.resetForTesting()
        database.close()
    }

    @Test
    fun roomExportsVersion1SchemaJson() {
        val candidates = listOf(
            File("schemas/com.scamshield.scamshield_mobile.watcher.db.SmsAnalysisDatabase/1.json"),
            File("app/schemas/com.scamshield.scamshield_mobile.watcher.db.SmsAnalysisDatabase/1.json"),
        )
        val schemaFile = candidates.firstOrNull { it.isFile && it.length() > 0L }
        assertTrue(
            "Expected Room exported schema 1.json in ${candidates.map { it.absolutePath }}",
            schemaFile != null,
        )
    }

    @Test
    fun accountsIsolateWatchedSendersMessagesAndSettings() {
        assertEquals(
            listOf("0987654321", "VPBANK"),
            repository.addWatchedSenders(
                listOf(
                    WatchedSenderInput("+84 987 654 321", contactName = "Anh Nam"),
                    WatchedSenderInput("VPBank"),
                ),
            ),
        )
        assertTrue(repository.saveSettings(smsEnabled = false, zaloEnabled = true, zaloWhitelist = listOf("Me")))
        assertTrue(
            repository.upsertAnalyzedSms(
                AnalyzedSmsEntity(
                    accountKey = "user:1",
                    id = "m1",
                    canonicalSender = "0987654321",
                    rawSender = "+84987654321",
                    body = "Tin nhan user 1",
                    receivedAtMs = 1_000L,
                    status = AnalyzedSmsEntity.STATUS_COMPLETED,
                    verdict = "SCAM_RISK",
                    updatedAtMs = 1_500L,
                ),
            ),
        )

        assertTrue(repository.setActiveAccount("user:2"))
        assertEquals("user:2", repository.getActiveAccountKey())
        assertTrue(repository.getWatchedSenderSummaries().isEmpty())
        assertNull(repository.isWatchedSmsSender("0987654321"))
        assertTrue(repository.getMessagesForSender("0987654321").isEmpty())
        assertNull(repository.getMessageById("m1"))
        val user2Settings = repository.loadSettings()
        assertTrue(user2Settings.smsEnabled)
        assertFalse(user2Settings.zaloEnabled)

        assertTrue(repository.setActiveAccount(null))
        assertNull(repository.getActiveAccountKey())
        assertFalse(repository.loadSettings().smsEnabled)
        assertFalse(repository.loadSettings().zaloEnabled)
        assertTrue(repository.addWatchedSenders(listOf(WatchedSenderInput("0911222333"))).isEmpty())
        assertFalse(repository.saveSettings(smsEnabled = true, zaloEnabled = false, zaloWhitelist = emptyList()))

        assertTrue(repository.setActiveAccount("user:1"))
        assertEquals(2, repository.getWatchedSenderSummaries().size)
        assertEquals(1, repository.getMessagesForSender("0987654321").size)
        assertFalse(repository.loadSettings().smsEnabled)
        assertTrue(repository.loadSettings().zaloEnabled)
    }

    @Test
    fun addWatchedSendersNormalizesDeduplicatesValidatesAndExactMatches() {
        val added = repository.addWatchedSenders(
            listOf(
                WatchedSenderInput(" +84 987-654-321 "),
                WatchedSenderInput("0987654321", contactName = "Anh Nam"),
                WatchedSenderInput("  Vietcombank   SMS "),
                WatchedSenderInput("   "),
                WatchedSenderInput("A"),
                WatchedSenderInput("-1"),
                WatchedSenderInput("---"),
                WatchedSenderInput("Z".repeat(41)),
            ),
        )
        assertEquals(listOf("0987654321", "VIETCOMBANK SMS"), added)

        val matchedPhone = repository.isWatchedSmsSender("0084987654321")
        assertNotNull(matchedPhone)
        assertEquals("0987654321", matchedPhone!!.canonicalSender)
        assertEquals("Anh Nam", matchedPhone.contactName)

        val matchedBrand = repository.isWatchedSmsSender("vietcombank sms")
        assertNotNull(matchedBrand)
        assertEquals("VIETCOMBANK SMS", matchedBrand!!.canonicalSender)

        assertNull(repository.isWatchedSmsSender("0987"))
        assertNull(repository.isWatchedSmsSender("09876543210"))
        assertNull(repository.isWatchedSmsSender("Vietcombank"))

        val originalCreatedAt = matchedPhone.createdAtMs
        nowMs.addAndGet(60_000L)
        assertTrue(repository.addWatchedSenders(listOf(WatchedSenderInput("0987654321"))).isEmpty())
        assertEquals(originalCreatedAt, repository.isWatchedSmsSender("0987654321")!!.createdAtMs)
    }

    @Test
    fun removeWatchedSenderDeletesSenderAndMessagesWithoutAffectingOtherSenders() {
        repository.addWatchedSenders(
            listOf(
                WatchedSenderInput("0987654321"),
                WatchedSenderInput("0911222333"),
            ),
        )
        repository.upsertAnalyzedSms(
            AnalyzedSmsEntity(
                accountKey = "user:1",
                id = "a1",
                canonicalSender = "0987654321",
                rawSender = "0987654321",
                body = "Msg A",
                receivedAtMs = 1_000L,
                status = AnalyzedSmsEntity.STATUS_COMPLETED,
                verdict = "SCAM_RISK",
                updatedAtMs = 1_000L,
            ),
        )
        repository.upsertAnalyzedSms(
            AnalyzedSmsEntity(
                accountKey = "user:1",
                id = "b1",
                canonicalSender = "0911222333",
                rawSender = "0911222333",
                body = "Msg B",
                receivedAtMs = 2_000L,
                status = AnalyzedSmsEntity.STATUS_COMPLETED,
                verdict = "LOW_RISK",
                updatedAtMs = 2_000L,
            ),
        )

        assertTrue(repository.removeWatchedSender("+84 987 654 321"))
        assertNull(repository.isWatchedSmsSender("0987654321"))
        assertTrue(repository.getMessagesForSender("0987654321").isEmpty())
        assertNull(repository.getMessageById("a1"))
        assertNotNull(repository.isWatchedSmsSender("0911222333"))
        assertEquals(1, repository.getMessagesForSender("0911222333").size)
        assertFalse(repository.removeWatchedSender("0987654321"))
    }

    @Test
    fun messagesOrderAscDeleteAndSummariesComputeCountsAndSorting() {
        nowMs.set(1_000L)
        repository.addWatchedSenders(listOf(WatchedSenderInput("0987654321", contactName = "A")))
        nowMs.set(3_000L)
        repository.addWatchedSenders(listOf(WatchedSenderInput("VPBank")))
        nowMs.set(2_000L)
        repository.addWatchedSenders(listOf(WatchedSenderInput("0911222333")))

        repository.upsertAnalyzedSms(
            AnalyzedSmsEntity(
                accountKey = "user:1",
                id = "m-late",
                canonicalSender = "0987654321",
                rawSender = "0987654321",
                body = "Second message",
                receivedAtMs = 5_000L,
                status = AnalyzedSmsEntity.STATUS_FAILED,
                errorType = AnalyzedSmsEntity.ERROR_TYPE_NETWORK,
                errorMessage = "Lỗi mạng",
                updatedAtMs = 5_100L,
            ),
        )
        repository.upsertAnalyzedSms(
            AnalyzedSmsEntity(
                accountKey = "user:1",
                id = "m-early",
                canonicalSender = "0987654321",
                rawSender = "0987654321",
                body = "First message",
                receivedAtMs = 2_500L,
                status = AnalyzedSmsEntity.STATUS_COMPLETED,
                verdict = "SCAM_RISK",
                riskScore = 95.0,
                tierExecuted = 2,
                scamType = "PHISHING",
                summary = "Lừa đảo",
                safetyGuidance = "Chặn ngay",
                decidedByStage = "AI_TIER_2",
                checkId = "99",
                reasonsJson = "[]",
                aiDetailsJson = "{}",
                localLatencyMs = 15L,
                updatedAtMs = 2_600L,
            ),
        )
        repository.upsertAnalyzedSms(
            AnalyzedSmsEntity(
                accountKey = "user:1",
                id = "m-mid",
                canonicalSender = "0987654321",
                rawSender = "0987654321",
                body = "Analyzing message",
                receivedAtMs = 4_000L,
                status = AnalyzedSmsEntity.STATUS_ANALYZING,
                updatedAtMs = 4_050L,
            ),
        )

        val ordered = repository.getMessagesForSender("0987654321")
        assertEquals(listOf("m-early", "m-mid", "m-late"), ordered.map { it.id })

        val recordMap = repository.toRecordMap(ordered.first())
        val expectedKeys = setOf(
            "id",
            "canonicalSender",
            "rawSender",
            "source",
            "body",
            "receivedAtMs",
            "status",
            "verdict",
            "riskScore",
            "tierExecuted",
            "scamType",
            "summary",
            "safetyGuidance",
            "decidedByStage",
            "checkId",
            "reasonsJson",
            "aiDetailsJson",
            "localLatencyMs",
            "errorType",
            "errorMessage",
            "updatedAtMs",
        )
        assertEquals(expectedKeys, recordMap.keys)

        val summaries = repository.getWatchedSenderSummaries()
        assertEquals(listOf("0987654321", "VPBANK", "0911222333"), summaries.map { it["canonicalSender"] })

        val top = summaries[0]
        assertEquals(3, top["messageCount"])
        assertEquals("0987654321", top["rawSender"])
        assertEquals("0987654321", top["displaySender"])
        assertEquals(1_000L, top["createdAtMs"])
        assertEquals(1_000L, top["addedAtMs"])
        assertEquals("m-late", top["latestMessageId"])
        assertEquals("Second message", top["latestBody"])
        assertEquals(5_000L, top["latestTimestampMs"])
        assertEquals(AnalyzedSmsEntity.STATUS_FAILED, top["latestStatus"])
        assertNull(top["latestVerdict"])
        assertEquals(1, top["scamCount"])
        assertEquals(2, top["unanalyzedCount"])
        assertEquals(true, top["hasAnalyzing"])

        val vpbank = summaries[1]
        assertEquals(0, vpbank["messageCount"])
        assertNull(vpbank["latestMessageId"])
        assertEquals(0L, vpbank["latestTimestampMs"])

        assertTrue(repository.deleteAnalyzedSms("m-late"))
        assertNull(repository.getMessageById("m-late"))
        assertEquals(2, repository.getMessagesForSender("0987654321").size)
    }

    @Test
    fun listenerNotifiesStrictlyAfterCommit() {
        val notifications = AtomicInteger(0)
        val listener: () -> Unit = {
            assertFalse(database.inTransaction())
            notifications.incrementAndGet()
        }
        repository.addListener(listener)

        repository.addWatchedSenders(listOf(WatchedSenderInput("0987654321")))
        assertEquals(1, notifications.get())

        repository.addWatchedSenders(listOf(WatchedSenderInput("0987654321")))
        assertEquals(1, notifications.get())

        repository.saveSettings(smsEnabled = true, zaloEnabled = true, zaloWhitelist = listOf("Me"))
        assertEquals(2, notifications.get())

        repository.removeListener(listener)
        repository.removeWatchedSender("0987654321")
        assertEquals(2, notifications.get())
    }

    @Test
    fun backgroundClientAnalyzesWatchedSmsPersistsResultNotifiesAndSupportsRetry() {
        repository.addWatchedSenders(listOf(WatchedSenderInput("0987654321")))
        val observedRequests = CopyOnWriteArrayList<String>()
        val observedAuth = CopyOnWriteArrayList<String>()
        val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        server.createContext("/api/scam-checks") { exchange ->
            observedRequests.add(String(exchange.requestBody.readBytes(), Charsets.UTF_8))
            observedAuth.add(exchange.requestHeaders.getFirst("Authorization").orEmpty())
            val payload = """
                {
                  "isSuccess": true,
                  "data": {
                    "checkId": 777,
                    "verdict": "SCAM_RISK",
                    "decidedByStage": "AI_TIER_2",
                    "categoryCode": "BANK_IMPERSONATION",
                    "confidence": 0.96,
                    "explanation": "Giả danh ngân hàng.",
                    "safetyGuidance": "Không truy cập đường dẫn.",
                    "reasons": [{"code":"AI_VERDICT","sourceStage":"AI_TIER_2","detail":"Scam"}],
                    "aiDetails": {
                      "tierExecuted": 2,
                      "verdict": {
                        "riskLevel": "SCAM_RISK",
                        "riskScore": 96.0,
                        "scamType": "Giả mạo ngân hàng",
                        "summary": "Nguy cơ lừa đảo rất cao."
                      }
                    }
                  }
                }
            """.trimIndent().toByteArray(Charsets.UTF_8)
            exchange.responseHeaders.add("Content-Type", "application/json")
            exchange.sendResponseHeaders(200, payload.size.toLong())
            exchange.responseBody.use { it.write(payload) }
        }
        server.start()
        try {
            WatcherStore.saveDefaultApiBaseUrl(context, "http://127.0.0.1:${server.address.port}")

            // 1. Unwatched sender is ignored (no DB rows, no HTTP calls)
            ScamCheckBackgroundClient.processIncomingBlocking(
                appContext = context,
                message = IncomingMessage(
                    source = MessageChannelSource.SMS,
                    sender = "0900000000",
                    body = "Unwatched",
                    receivedAtMs = 10_000L,
                ),
                isGroupSummary = false,
                receivedElapsedMs = 0L,
            )
            assertEquals(0, observedRequests.size)
            assertTrue(repository.getMessagesForSender("0900000000").isEmpty())

            // 2. Missing JWT fails cleanly and records FAILED status for retry
            ScamCheckBackgroundClient.processIncomingBlocking(
                appContext = context,
                message = IncomingMessage(
                    source = MessageChannelSource.SMS,
                    sender = "+84 987 654 321",
                    body = "Tai khoan bi khoa tai http://bit.ly/fake",
                    receivedAtMs = 20_000L,
                ),
                isGroupSummary = false,
                receivedElapsedMs = 0L,
            )
            assertEquals(0, observedRequests.size)
            val afterMissingToken = repository.getMessagesForSender("0987654321")
            assertEquals(1, afterMissingToken.size)
            val failedEntity = afterMissingToken.single()
            assertEquals(AnalyzedSmsEntity.STATUS_FAILED, failedEntity.status)
            assertEquals(AnalyzedSmsEntity.ERROR_TYPE_ANALYSIS, failedEntity.errorType)
            assertTrue(failedEntity.errorMessage.isNotBlank())

            // 3. After syncing JWT (falling back via PostCallConfigStore), retry succeeds and posts deep-link alert
            PostCallConfigStore.saveAuthToken(context, "jwt-from-postcall")
            ScamCheckBackgroundClient.retryAnalysisBlocking(context, failedEntity.id)

            assertEquals(1, observedRequests.size)
            assertEquals(listOf("Bearer jwt-from-postcall"), observedAuth)
            val requestJson = JSONObject(observedRequests.single())
            assertEquals("MESSAGE", requestJson.getString("inputType"))
            assertEquals(
                "[SMS - +84 987 654 321] Tai khoan bi khoa tai http://bit.ly/fake",
                requestJson.getString("content"),
            )

            val retried = repository.getMessageById(failedEntity.id)
            assertNotNull(retried)
            assertEquals(AnalyzedSmsEntity.STATUS_COMPLETED, retried!!.status)
            assertEquals("SCAM_RISK", retried.verdict)
            assertEquals("777", retried.checkId)
            assertEquals(96.0, retried.riskScore, 0.001)
            assertEquals(2, retried.tierExecuted)
            assertEquals("Giả mạo ngân hàng", retried.scamType)
            assertEquals("Nguy cơ lừa đảo rất cao.", retried.summary)
            assertEquals("Không truy cập đường dẫn.", retried.safetyGuidance)
            assertEquals("AI_TIER_2", retried.decidedByStage)
            assertEquals("", retried.errorType)
            assertEquals("", retried.errorMessage)

            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val watcherSbn = manager.activeNotifications.firstOrNull {
                it.id == ScamShieldNotificationPublisher.ID_WATCHER_ALERT
            }
            assertNotNull(watcherSbn)
            val launchIntent = shadowOf(watcherSbn!!.notification.contentIntent).savedIntent
            assertEquals(ScamShieldNotificationPublisher.ACTION_OPEN_SMS_DETAIL, launchIntent.action)
            assertEquals(
                failedEntity.id,
                launchIntent.getStringExtra(ScamShieldNotificationPublisher.EXTRA_OPEN_SMS_RECORD_ID),
            )
        } finally {
            server.stop(0)
        }
    }
}
