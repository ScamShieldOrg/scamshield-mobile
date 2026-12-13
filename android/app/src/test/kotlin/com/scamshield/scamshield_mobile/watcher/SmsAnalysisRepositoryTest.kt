package com.scamshield.scamshield_mobile.watcher

import android.app.Notification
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

            // 3. Unbound PostCall token or token bound to another account is ignored;
            // only a token bound to user:1 allows retry to succeed and post deep-link alert
            PostCallConfigStore.saveAuthToken(context, "jwt-from-postcall")
            WatcherStore.saveAuthToken(context, "jwt-other-account", accountKey = "user:2")
            assertNull(ScamCheckBackgroundClient.resolveAuthToken(context, "user:1"))
            ScamCheckBackgroundClient.retryAnalysisBlocking(context, failedEntity.id)
            assertEquals(0, observedRequests.size)
            assertEquals(AnalyzedSmsEntity.STATUS_FAILED, repository.getMessageById(failedEntity.id)!!.status)

            WatcherStore.saveAuthToken(context, "jwt-user-1", accountKey = "user:1")
            ScamCheckBackgroundClient.retryAnalysisBlocking(context, failedEntity.id)

            assertEquals(1, observedRequests.size)
            assertEquals(listOf("Bearer jwt-user-1"), observedAuth)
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

    @Test
    fun backgroundClientAnalyzesHighRiskZaloPersistsRecordAndPostsDeepLinkAlert() {
        assertTrue(repository.saveSettings(smsEnabled = true, zaloEnabled = true, zaloWhitelist = listOf("Gia dinh")))
        WatcherStore.saveAuthToken(context, "jwt-zalo-token", accountKey = "user:1")

        val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        server.createContext("/api/scam-checks") { exchange ->
            val requestBody = String(exchange.requestBody.readBytes(), Charsets.UTF_8)
            val isScam = requestBody.contains("chuyển tiền")
            val payload = if (isScam) {
                """
                {
                  "isSuccess": true,
                  "data": {
                    "checkId": 888,
                    "verdict": "SCAM_RISK",
                    "decidedByStage": "AI_TIER_2",
                    "categoryCode": "SOCIAL_ENGINEERING",
                    "confidence": 0.93,
                    "explanation": "Dấu hiệu lừa đảo chuyển tiền qua Zalo.",
                    "safetyGuidance": "Gọi xác nhận trực tiếp trước khi chuyển tiền.",
                    "aiDetails": {
                      "tierExecuted": 2,
                      "verdict": {
                        "riskLevel": "SCAM_RISK",
                        "riskScore": 93.0,
                        "scamType": "Lừa đảo mạo danh người quen",
                        "summary": "Tin nhắn Zalo yêu cầu chuyển tiền đáng ngờ."
                      }
                    }
                  }
                }
                """.trimIndent()
            } else {
                """
                {
                  "isSuccess": true,
                  "data": {
                    "checkId": 889,
                    "verdict": "LOW_RISK",
                    "decidedByStage": "AI_TIER_1",
                    "explanation": "Tin nhắn trò chuyện bình thường."
                  }
                }
                """.trimIndent()
            }.toByteArray(Charsets.UTF_8)
            exchange.responseHeaders.add("Content-Type", "application/json")
            exchange.sendResponseHeaders(200, payload.size.toLong())
            exchange.responseBody.use { it.write(payload) }
        }
        server.start()
        try {
            WatcherStore.saveDefaultApiBaseUrl(context, "http://127.0.0.1:${server.address.port}")

            // Low-risk Zalo message persists to DB and posts safe notification with deep-link recordId
            ScamCheckBackgroundClient.processIncomingBlocking(
                appContext = context,
                message = IncomingMessage(
                    source = MessageChannelSource.ZALO,
                    sender = "Hiếu San",
                    body = "Chiều nay 3h họp nhóm ở văn phòng nhé",
                    receivedAtMs = 10_000L,
                ),
                isGroupSummary = false,
                receivedElapsedMs = 0L,
            )
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val safeMessages = repository.getMessagesForSender("ZALO:HIẾU SAN")
            assertEquals(1, safeMessages.size)
            val safeRecord = safeMessages.single()
            assertEquals(AnalyzedSmsEntity.SOURCE_ZALO, safeRecord.source)
            assertEquals("LOW_RISK", safeRecord.verdict)
            assertEquals("Hiếu San", safeRecord.rawSender)

            val safeSbn = manager.activeNotifications.firstOrNull {
                it.id == ScamShieldNotificationPublisher.ID_WATCHER_ALERT &&
                    it.tag == "watcher_sms:${safeRecord.id}"
            }
            assertNotNull(safeSbn)
            val safeTitle = safeSbn!!.notification.extras
                .getCharSequence(Notification.EXTRA_TITLE)
                ?.toString()
                .orEmpty()
            assertEquals("Tin nhắn Zalo an toàn: Hiếu San", safeTitle)
            val safeLaunchIntent = shadowOf(safeSbn.notification.contentIntent).savedIntent
            assertEquals(ScamShieldNotificationPublisher.ACTION_OPEN_SMS_DETAIL, safeLaunchIntent.action)
            assertEquals(
                safeRecord.id,
                safeLaunchIntent.getStringExtra(ScamShieldNotificationPublisher.EXTRA_OPEN_SMS_RECORD_ID),
            )

            // High-risk Zalo message from same sender persists with SOURCE_ZALO and posts alert notification with recordId
            ScamCheckBackgroundClient.processIncomingBlocking(
                appContext = context,
                message = IncomingMessage(
                    source = MessageChannelSource.ZALO,
                    sender = "Hiếu San",
                    body = "hế lô thằng cu e chuyển tiền vào tài khoản của t nhé",
                    receivedAtMs = 20_000L,
                ),
                isGroupSummary = false,
                receivedElapsedMs = 0L,
            )

            val watcherSbn = manager.activeNotifications.firstOrNull {
                it.id == ScamShieldNotificationPublisher.ID_WATCHER_ALERT &&
                    it.tag != "watcher_sms:${safeRecord.id}"
            }
            assertNotNull(watcherSbn)
            val alertTitle = watcherSbn!!.notification.extras
                .getCharSequence(Notification.EXTRA_TITLE)
                ?.toString()
                .orEmpty()
            assertEquals("Cảnh báo Zalo lừa đảo: Hiếu San", alertTitle)
            val launchIntent = shadowOf(watcherSbn.notification.contentIntent).savedIntent
            assertEquals(ScamShieldNotificationPublisher.ACTION_OPEN_SMS_DETAIL, launchIntent.action)
            val recordId = launchIntent.getStringExtra(ScamShieldNotificationPublisher.EXTRA_OPEN_SMS_RECORD_ID)
            assertNotNull(recordId)
            assertTrue(recordId!!.isNotBlank())

            val persisted = repository.getMessageById(recordId)
            assertNotNull(persisted)
            assertEquals(AnalyzedSmsEntity.SOURCE_ZALO, persisted!!.source)
            assertEquals("ZALO:HIẾU SAN", persisted.canonicalSender)
            assertEquals(AnalyzedSmsEntity.STATUS_COMPLETED, persisted.status)
            assertEquals("SCAM_RISK", persisted.verdict)
            assertEquals("Hiếu San", persisted.rawSender)
            assertEquals("hế lô thằng cu e chuyển tiền vào tài khoản của t nhé", persisted.body)
            assertEquals("888", persisted.checkId)
            assertEquals(93.0, persisted.riskScore, 0.001)

            // Summary includes Zalo sender even when watched_sms_senders is empty
            val summaries = repository.getWatchedSenderSummaries()
            assertEquals(1, summaries.size)
            val zaloSummary = summaries.single()
            assertEquals(AnalyzedSmsEntity.SOURCE_ZALO, zaloSummary["source"])
            assertEquals("ZALO:HIẾU SAN", zaloSummary["canonicalSender"])
            assertEquals("Hiếu San", zaloSummary["displaySender"])
            assertEquals("Hiếu San", zaloSummary["rawSender"])
            assertEquals(2, zaloSummary["messageCount"])
            assertEquals(1, zaloSummary["scamCount"])
            assertEquals("hế lô thằng cu e chuyển tiền vào tài khoản của t nhé", zaloSummary["latestBody"])
            assertEquals(20_000L, zaloSummary["latestTimestampMs"])
            assertEquals("SCAM_RISK", zaloSummary["latestVerdict"])

            // Thread lookup and deletion work cleanly for Zalo canonicals
            val allZaloForSender = repository.getMessagesForSender("ZALO:HIẾU SAN")
            assertEquals(2, allZaloForSender.size)
            assertEquals(listOf("LOW_RISK", "SCAM_RISK"), allZaloForSender.map { it.verdict })

            assertTrue(repository.removeWatchedSender("ZALO:HIẾU SAN"))
            assertTrue(repository.getMessagesForSender("ZALO:HIẾU SAN").isEmpty())
            assertTrue(repository.getWatchedSenderSummaries().isEmpty())
        } finally {
            server.stop(0)
        }
    }

    @Test
    fun summariesCombineSmsAndZaloWithoutCollisionAndSortByLatestTimestamp() {
        nowMs.set(5_000L)
        repository.addWatchedSenders(listOf(WatchedSenderInput("Hiếu San")))
        repository.upsertAnalyzedSms(
            AnalyzedSmsEntity(
                accountKey = "user:1",
                id = "sms-1",
                canonicalSender = "HIẾU SAN",
                rawSender = "Hiếu San",
                source = AnalyzedSmsEntity.SOURCE_SMS,
                body = "Tin SMS thuong",
                receivedAtMs = 10_000L,
                status = AnalyzedSmsEntity.STATUS_COMPLETED,
                verdict = "LOW_RISK",
                updatedAtMs = 10_100L,
            ),
        )
        repository.upsertAnalyzedSms(
            AnalyzedSmsEntity(
                accountKey = "user:1",
                id = "zalo-1",
                canonicalSender = "ZALO:HIẾU SAN",
                rawSender = "Hiếu San",
                source = AnalyzedSmsEntity.SOURCE_ZALO,
                body = "Tin Zalo canh bao",
                receivedAtMs = 30_000L,
                status = AnalyzedSmsEntity.STATUS_COMPLETED,
                verdict = "SCAM_RISK",
                updatedAtMs = 30_100L,
            ),
        )

        val summaries = repository.getWatchedSenderSummaries()
        assertEquals(2, summaries.size)
        assertEquals(AnalyzedSmsEntity.SOURCE_ZALO, summaries[0]["source"])
        assertEquals("ZALO:HIẾU SAN", summaries[0]["canonicalSender"])
        assertEquals("Hiếu San", summaries[0]["displaySender"])
        assertEquals(1, summaries[0]["messageCount"])
        assertEquals(1, summaries[0]["scamCount"])

        assertEquals(AnalyzedSmsEntity.SOURCE_SMS, summaries[1]["source"])
        assertEquals("HIẾU SAN", summaries[1]["canonicalSender"])
        assertEquals("Hiếu San", summaries[1]["displaySender"])
        assertEquals(1, summaries[1]["messageCount"])
        assertEquals(0, summaries[1]["scamCount"])
    }

    @Test
    fun legacyUnprefixedAndPrefixedZaloRecordsMergeIntoSingleThreadAndDeleteTogether() {
        repository.upsertAnalyzedSms(
            AnalyzedSmsEntity(
                accountKey = "user:1",
                id = "zalo-legacy",
                canonicalSender = "HIẾU SAN",
                rawSender = "Hiếu San",
                source = AnalyzedSmsEntity.SOURCE_ZALO,
                body = "mai bamos 15h chỗ cũ nhé cu",
                receivedAtMs = 10_000L,
                status = AnalyzedSmsEntity.STATUS_COMPLETED,
                verdict = "SCAM_RISK",
                updatedAtMs = 10_100L,
            ),
        )
        repository.upsertAnalyzedSms(
            AnalyzedSmsEntity(
                accountKey = "user:1",
                id = "zalo-prefixed",
                canonicalSender = "ZALO:HIẾU SAN",
                rawSender = "Hiếu San",
                source = AnalyzedSmsEntity.SOURCE_ZALO,
                body = "tin moi hon",
                receivedAtMs = 20_000L,
                status = AnalyzedSmsEntity.STATUS_COMPLETED,
                verdict = "SCAM_RISK",
                updatedAtMs = 20_100L,
            ),
        )

        val summaries = repository.getWatchedSenderSummaries()
        assertEquals(1, summaries.size)
        assertEquals("ZALO:HIẾU SAN", summaries.single()["canonicalSender"])
        assertEquals(2, summaries.single()["messageCount"])
        assertEquals("tin moi hon", summaries.single()["latestBody"])

        val messages = repository.getMessagesForSender("ZALO:HIẾU SAN")
        assertEquals(listOf("zalo-legacy", "zalo-prefixed"), messages.map { it.id })

        assertTrue(repository.removeWatchedSender("ZALO:HIẾU SAN"))
        assertTrue(repository.getMessagesForSender("ZALO:HIẾU SAN").isEmpty())
        assertTrue(repository.getWatchedSenderSummaries().isEmpty())
    }

    @Test
    fun backgroundClientZaloPersistsAnalyzingBeforeHttpResponseAndHandlesFailure() {
        assertTrue(repository.saveSettings(smsEnabled = true, zaloEnabled = true, zaloWhitelist = emptyList()))
        WatcherStore.saveAuthToken(context, "jwt-zalo-loading", accountKey = "user:1")

        val observedInFlightStatuses = CopyOnWriteArrayList<Pair<String?, Boolean?>>()
        val failNext = AtomicInteger(0)
        val notifications = AtomicInteger(0)
        val listener: () -> Unit = { notifications.incrementAndGet() }
        repository.addListener(listener)

        val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        server.createContext("/api/scam-checks") { exchange ->
            val inFlightSummary = repository.getWatchedSenderSummaries()
                .firstOrNull { it["canonicalSender"] == "ZALO:HIẾU SAN" }
            observedInFlightStatuses.add(
                (inFlightSummary?.get("latestStatus") as? String) to
                    (inFlightSummary?.get("hasAnalyzing") as? Boolean),
            )
            exchange.requestBody.readBytes()
            if (failNext.get() == 1) {
                val errPayload = """{"message":"Backend unavailable"}""".toByteArray(Charsets.UTF_8)
                exchange.responseHeaders.add("Content-Type", "application/json")
                exchange.sendResponseHeaders(500, errPayload.size.toLong())
                exchange.responseBody.use { it.write(errPayload) }
            } else {
                val okPayload = """
                    {
                      "isSuccess": true,
                      "data": {
                        "checkId": 901,
                        "verdict": "SCAM_RISK",
                        "decidedByStage": "AI_TIER_1",
                        "explanation": "Lừa đảo."
                      }
                    }
                """.trimIndent().toByteArray(Charsets.UTF_8)
                exchange.responseHeaders.add("Content-Type", "application/json")
                exchange.sendResponseHeaders(200, okPayload.size.toLong())
                exchange.responseBody.use { it.write(okPayload) }
            }
        }
        server.start()
        try {
            WatcherStore.saveDefaultApiBaseUrl(context, "http://127.0.0.1:${server.address.port}")

            // 1. Success path: STATUS_ANALYZING persisted before HTTP response, then STATUS_COMPLETED
            ScamCheckBackgroundClient.processIncomingBlocking(
                appContext = context,
                message = IncomingMessage(
                    source = MessageChannelSource.ZALO,
                    sender = "Hiếu San",
                    body = "Chuyển tiền gấp nhé",
                    receivedAtMs = 10_000L,
                ),
                isGroupSummary = false,
                receivedElapsedMs = 0L,
            )
            assertEquals(
                listOf(AnalyzedSmsEntity.STATUS_ANALYZING to true),
                observedInFlightStatuses,
            )
            assertTrue("Expected at least 2 store notifications (analyzing + completed)", notifications.get() >= 2)
            val completedRecord = repository.getMessagesForSender("ZALO:HIẾU SAN").single()
            assertEquals(AnalyzedSmsEntity.STATUS_COMPLETED, completedRecord.status)
            assertEquals("SCAM_RISK", completedRecord.verdict)

            // 2. HTTP error path: STATUS_ANALYZING persisted before HTTP response, then STATUS_FAILED
            failNext.set(1)
            ScamCheckBackgroundClient.processIncomingBlocking(
                appContext = context,
                message = IncomingMessage(
                    source = MessageChannelSource.ZALO,
                    sender = "Hiếu San",
                    body = "Tin nhắn lỗi máy chủ",
                    receivedAtMs = 20_000L,
                ),
                isGroupSummary = false,
                receivedElapsedMs = 0L,
            )
            assertEquals(
                listOf(
                    AnalyzedSmsEntity.STATUS_ANALYZING to true,
                    AnalyzedSmsEntity.STATUS_ANALYZING to true,
                ),
                observedInFlightStatuses,
            )
            val messages = repository.getMessagesForSender("ZALO:HIẾU SAN")
            assertEquals(2, messages.size)
            val failedRecord = messages.last()
            assertEquals(AnalyzedSmsEntity.STATUS_FAILED, failedRecord.status)
            assertEquals(AnalyzedSmsEntity.ERROR_TYPE_ANALYSIS, failedRecord.errorType)
            assertTrue(failedRecord.errorMessage.isNotBlank())
        } finally {
            repository.removeListener(listener)
            server.stop(0)
        }
    }

    @Test
    fun watcherStoreIgnoresExplicitApiBaseUrlInReleaseBuildsAndBindsTokensToAccount() {
        WatcherStore.saveDefaultApiBaseUrl(context, "https://prod.scamshield.vn")
        WatcherStore.saveConfig(
            context = context,
            enabled = true,
            apiBaseUrl = "http://192.168.1.99:8080/api",
            smsPrefixes = emptyList(),
            zaloWhitelist = emptyList(),
        )

        // Debuggable build honors explicit override
        assertEquals("http://192.168.1.99:8080/api", WatcherStore.resolveApiBaseUrl(context))

        // Release build ignores explicit override and uses synced default
        val originalFlags = context.applicationInfo.flags
        try {
            context.applicationInfo.flags = originalFlags and ApplicationInfo.FLAG_DEBUGGABLE.inv()
            assertEquals("https://prod.scamshield.vn/api", WatcherStore.resolveApiBaseUrl(context))
        } finally {
            context.applicationInfo.flags = originalFlags
        }

        // Account-bound token lookup and mismatch clearing
        WatcherStore.saveAuthToken(context, "jwt-a", accountKey = "user:1")
        assertEquals("jwt-a", WatcherStore.readAuthTokenForAccount(context, "user:1"))
        assertNull(WatcherStore.readAuthTokenForAccount(context, "user:2"))
        assertNull(WatcherStore.readAuthTokenForAccount(context, null))

        WatcherStore.clearAuthTokenIfAccountMismatch(context, "user:1")
        assertEquals("jwt-a", WatcherStore.readAuthTokenForAccount(context, "user:1"))

        WatcherStore.clearAuthTokenIfAccountMismatch(context, "user:2")
        assertNull(WatcherStore.readAuthTokenForAccount(context, "user:1"))
        assertNull(WatcherStore.readAuthToken(context))
    }

    @Test
    fun updateMessageIfPresentDoesNotRecreateDeletedRowAndSuppressesAlert() {
        val deletedEntity = AnalyzedSmsEntity(
            accountKey = "user:1",
            id = "deleted-sms-1",
            canonicalSender = "0987654321",
            rawSender = "0987654321",
            body = "Tin nhan se bi xoa",
            receivedAtMs = 10_000L,
            status = AnalyzedSmsEntity.STATUS_COMPLETED,
            verdict = "SCAM_RISK",
            updatedAtMs = 10_100L,
        )
        assertFalse(repository.updateMessageIfPresent(deletedEntity))
        assertNull(repository.getMessageById("deleted-sms-1"))

        // End-to-end: delete record while HTTP request is in flight -> no recreation, no notification
        repository.addWatchedSenders(listOf(WatchedSenderInput("0987654321")))
        WatcherStore.saveAuthToken(context, "jwt-user-1", accountKey = "user:1")
        val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        server.createContext("/api/scam-checks") { exchange ->
            exchange.requestBody.readBytes()
            val inFlight = repository.getMessagesForSender("0987654321").single()
            assertTrue(repository.deleteAnalyzedSms(inFlight.id))
            val payload = """
                {
                  "isSuccess": true,
                  "data": {
                    "checkId": 505,
                    "verdict": "SCAM_RISK",
                    "decidedByStage": "AI_TIER_1",
                    "explanation": "Lừa đảo."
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
            ScamCheckBackgroundClient.processIncomingBlocking(
                appContext = context,
                message = IncomingMessage(
                    source = MessageChannelSource.SMS,
                    sender = "0987654321",
                    body = "Chuyen khoan gap vao tai khoan nay",
                    receivedAtMs = 30_000L,
                ),
                isGroupSummary = false,
                receivedElapsedMs = 0L,
            )
            assertTrue(repository.getMessagesForSender("0987654321").isEmpty())
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            assertTrue(manager.activeNotifications.isEmpty())
            assertTrue(WatcherStore.readLogs(context).none { it["action"] == "ANALYZED" })
        } finally {
            server.stop(0)
        }
    }

    @Test
    fun recoverInterruptedAnalysesMarksStaleAnalyzingRecordsFailedAndSkipsActiveIds() {
        repository.upsertAnalyzedSms(
            AnalyzedSmsEntity(
                accountKey = "user:1",
                id = "stale-analyzing",
                canonicalSender = "0987654321",
                rawSender = "0987654321",
                body = "Stale",
                receivedAtMs = 1_000L,
                status = AnalyzedSmsEntity.STATUS_ANALYZING,
                updatedAtMs = 1_000L,
            ),
        )
        repository.upsertAnalyzedSms(
            AnalyzedSmsEntity(
                accountKey = "user:1",
                id = "active-analyzing",
                canonicalSender = "0987654321",
                rawSender = "0987654321",
                body = "Active",
                receivedAtMs = 2_000L,
                status = AnalyzedSmsEntity.STATUS_ANALYZING,
                updatedAtMs = 2_000L,
            ),
        )
        repository.upsertAnalyzedSms(
            AnalyzedSmsEntity(
                accountKey = "user:1",
                id = "already-done",
                canonicalSender = "0987654321",
                rawSender = "0987654321",
                body = "Done",
                receivedAtMs = 3_000L,
                status = AnalyzedSmsEntity.STATUS_COMPLETED,
                verdict = "LOW_RISK",
                updatedAtMs = 3_000L,
            ),
        )

        val recovered = repository.recoverInterruptedAnalyses(
            accountKey = "user:1",
            activeIds = setOf("active-analyzing"),
        )
        assertEquals(1, recovered)

        val stale = repository.getMessageById("stale-analyzing")!!
        assertEquals(AnalyzedSmsEntity.STATUS_FAILED, stale.status)
        assertEquals(AnalyzedSmsEntity.ERROR_TYPE_ANALYSIS, stale.errorType)
        assertEquals(SmsAnalysisRepository.INTERRUPTED_ANALYSIS_ERROR_MESSAGE, stale.errorMessage)

        assertEquals(AnalyzedSmsEntity.STATUS_ANALYZING, repository.getMessageById("active-analyzing")!!.status)
        assertEquals(AnalyzedSmsEntity.STATUS_COMPLETED, repository.getMessageById("already-done")!!.status)
    }

    @Test
    fun removeWatchedSmsSenderPreservesLegacyZaloMessagesAndRejectsColonInSanitizer() {
        assertNull(SmsAnalysisRepository.sanitizeWatchedSender("ZALO:HIẾU SAN"))
        assertNull(SmsAnalysisRepository.sanitizeWatchedSender("SMS:12345"))

        repository.addWatchedSenders(listOf(WatchedSenderInput("Hiếu San")))
        repository.upsertAnalyzedSms(
            AnalyzedSmsEntity(
                accountKey = "user:1",
                id = "sms-same-name",
                canonicalSender = "HIẾU SAN",
                rawSender = "Hiếu San",
                source = AnalyzedSmsEntity.SOURCE_SMS,
                body = "Tin SMS",
                receivedAtMs = 1_000L,
                status = AnalyzedSmsEntity.STATUS_COMPLETED,
                verdict = "LOW_RISK",
                updatedAtMs = 1_000L,
            ),
        )
        repository.upsertAnalyzedSms(
            AnalyzedSmsEntity(
                accountKey = "user:1",
                id = "zalo-legacy-same-name",
                canonicalSender = "HIẾU SAN",
                rawSender = "Hiếu San",
                source = AnalyzedSmsEntity.SOURCE_ZALO,
                body = "Tin Zalo cu",
                receivedAtMs = 2_000L,
                status = AnalyzedSmsEntity.STATUS_COMPLETED,
                verdict = "SCAM_RISK",
                updatedAtMs = 2_000L,
            ),
        )

        assertTrue(repository.removeWatchedSender("HIẾU SAN"))
        assertNull(repository.isWatchedSmsSender("Hiếu San"))
        assertNull(repository.getMessageById("sms-same-name"))
        assertNotNull(repository.getMessageById("zalo-legacy-same-name"))
        assertEquals(1, repository.getMessagesForSender("ZALO:HIẾU SAN").size)
    }
}
