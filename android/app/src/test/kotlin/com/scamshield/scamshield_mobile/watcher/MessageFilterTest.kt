package com.scamshield.scamshield_mobile.watcher

import com.scamshield.scamshield_mobile.network.AnalysisFailureKind
import com.scamshield.scamshield_mobile.network.AnalysisHttpException
import com.scamshield.scamshield_mobile.network.ClassifiedAnalysisException
import com.scamshield.scamshield_mobile.watcher.db.AnalyzedSmsEntity
import com.sun.net.httpserver.HttpServer
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.net.InetSocketAddress
import java.net.UnknownHostException
import java.util.Locale
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicInteger

class MessageFilterTest {
    private val defaultConfig = WatcherConfig(
        enabled = true,
        apiBaseUrl = "http://10.0.2.2:8080/api",
        smsPrefixes = listOf("0987654321", "+84999888777", "VPBank"),
        zaloWhitelist = listOf("Gia dinh", "Me"),
    )

    @Test
    fun normalizeSenderHandlesPhoneVariantsShortcodesAndBrandnames() {
        assertEquals("0987654321", MessageFilter.normalizeSender(" +84 987-654-321 "))
        assertEquals("0987654321", MessageFilter.normalizeSender("84987654321"))
        assertEquals("0987654321", MessageFilter.normalizeSender("0084987654321"))
        assertEquals("0987654321", MessageFilter.normalizeSender("0987 654 321"))
        assertEquals("8400", MessageFilter.normalizeSender("8400"))
        assertEquals("19001234", MessageFilter.normalizeSender("1900 1234"))
        assertEquals("VIETCOMBANK SMS", MessageFilter.normalizeSender("  Vietcombank   SMS "))
        assertEquals("VPBANK", MessageFilter.normalizeSender("vpbank"))
        assertEquals("", MessageFilter.normalizeSender("   "))
        assertEquals("", MessageFilter.normalizeSender("---"))
        assertEquals(MessageFilter.normalizeSender("+84987654321"), MessageFilter.normalizePhone("+84987654321"))
    }

    @Test
    fun smsRequiresExactNormalizedMatchAndRejectsPrefixOnlyMatches() {
        val dedup = DedupCache(5_000L)
        val exactPhone = MessageFilter.evaluate(
            message = IncomingMessage(
                source = MessageChannelSource.SMS,
                sender = "+84 987-654-321",
                body = "Chuc mung trung thuong",
                receivedAtMs = 1_000L,
            ),
            config = defaultConfig,
            dedupCache = dedup,
        )
        assertEquals(FilterDecision.Accept("sms_sender_matched"), exactPhone)

        val exactBrand = MessageFilter.evaluate(
            message = IncomingMessage(
                source = MessageChannelSource.SMS,
                sender = "  vpbank ",
                body = "Thong bao giao dich",
                receivedAtMs = 2_000L,
            ),
            config = defaultConfig,
            dedupCache = dedup,
        )
        assertEquals(FilterDecision.Accept("sms_sender_matched"), exactBrand)

        val prefixOnlyConfig = defaultConfig.copy(smsPrefixes = listOf("0987", "VPBank"))
        val rejectedPhonePrefix = MessageFilter.evaluate(
            message = IncomingMessage(
                source = MessageChannelSource.SMS,
                sender = "+84 987-654-321",
                body = "Tin nhan",
                receivedAtMs = 3_000L,
            ),
            config = prefixOnlyConfig,
            dedupCache = dedup,
        )
        assertEquals(FilterDecision.Skip("sender_not_watched"), rejectedPhonePrefix)

        val rejectedBrandPrefix = MessageFilter.evaluate(
            message = IncomingMessage(
                source = MessageChannelSource.SMS,
                sender = "VPBank Alert",
                body = "Tin nhan",
                receivedAtMs = 4_000L,
            ),
            config = prefixOnlyConfig,
            dedupCache = dedup,
        )
        assertEquals(FilterDecision.Skip("sender_not_watched"), rejectedBrandPrefix)
    }

    @Test
    fun smsSkipsUnwatchedSenderAndEmptyWatchedList() {
        val dedup = DedupCache(5_000L)
        val unwatched = MessageFilter.evaluate(
            message = IncomingMessage(
                source = MessageChannelSource.SMS,
                sender = "0123456789",
                body = "Tin nhan binh thuong",
                receivedAtMs = 1_000L,
            ),
            config = defaultConfig,
            dedupCache = dedup,
        )
        assertEquals(FilterDecision.Skip("sender_not_watched"), unwatched)

        val emptyListDecision = MessageFilter.evaluate(
            message = IncomingMessage(
                source = MessageChannelSource.SMS,
                sender = "0987654321",
                body = "Tin nhan",
                receivedAtMs = 2_000L,
            ),
            config = defaultConfig.copy(smsPrefixes = emptyList()),
            dedupCache = dedup,
        )
        assertEquals(FilterDecision.Skip("no_watched_senders"), emptyListDecision)
    }

    @Test
    fun smsDeduplicatesWithinFiveSecondsAcrossFormatVariants() {
        val dedup = DedupCache(5_000L)
        val first = MessageFilter.evaluate(
            message = IncomingMessage(
                source = MessageChannelSource.SMS,
                sender = "+84987654321",
                body = "Truy cap http://bit.ly/fake",
                receivedAtMs = 10_000L,
            ),
            config = defaultConfig,
            dedupCache = dedup,
        )
        val second = MessageFilter.evaluate(
            message = IncomingMessage(
                source = MessageChannelSource.SMS,
                sender = "0987 654 321",
                body = "  truy cap   http://bit.ly/fake ",
                receivedAtMs = 12_000L,
            ),
            config = defaultConfig,
            dedupCache = dedup,
        )
        val afterWindow = MessageFilter.evaluate(
            message = IncomingMessage(
                source = MessageChannelSource.SMS,
                sender = "0987654321",
                body = "Truy cap http://bit.ly/fake",
                receivedAtMs = 16_000L,
            ),
            config = defaultConfig,
            dedupCache = dedup,
        )
        assertTrue(first is FilterDecision.Accept)
        assertEquals(FilterDecision.Skip("duplicate_within_5s"), second)
        assertTrue(afterWindow is FilterDecision.Accept)
    }

    @Test
    fun zaloSkipsGroupSummaryHiddenPreviewAndWhitelistedSender() {
        val dedup = DedupCache(5_000L)
        val summary = MessageFilter.evaluate(
            message = IncomingMessage(MessageChannelSource.ZALO, "Nguoi la", "http://bit.ly/a", 1_000L),
            config = defaultConfig,
            dedupCache = dedup,
            isGroupSummary = true,
        )
        val hidden = MessageFilter.evaluate(
            message = IncomingMessage(MessageChannelSource.ZALO, "Nguoi la", "Bạn có tin nhắn mới", 2_000L),
            config = defaultConfig,
            dedupCache = dedup,
        )
        val whitelisted = MessageFilter.evaluate(
            message = IncomingMessage(MessageChannelSource.ZALO, "Gia dinh", "Chuyen khoan STK 1234567890", 3_000L),
            config = defaultConfig,
            dedupCache = dedup,
        )
        assertEquals(FilterDecision.Skip("zalo_group_summary"), summary)
        assertEquals(FilterDecision.Skip("zalo_hidden_preview"), hidden)
        assertEquals(FilterDecision.Skip("zalo_whitelisted"), whitelisted)
    }

    @Test
    fun zaloAcceptsEligibleMessagesAndSkipsShortNonTextTruncatedOrDuplicate() {
        val dedup = DedupCache(5_000L)
        val eligible = MessageFilter.evaluate(
            message = IncomingMessage(
                MessageChannelSource.ZALO,
                "Khach hang",
                "hế lô thằng cu e chuyển tiền vào tài khoản của t nhé",
                1_000L,
            ),
            config = defaultConfig,
            dedupCache = dedup,
        )
        assertEquals(FilterDecision.Accept("zalo_eligible"), eligible)

        val duplicate = MessageFilter.evaluate(
            message = IncomingMessage(
                MessageChannelSource.ZALO,
                "khach hang",
                "  hế lô thằng cu e chuyển tiền vào tài khoản của t nhé ",
                3_000L,
            ),
            config = defaultConfig,
            dedupCache = dedup,
        )
        assertEquals(FilterDecision.Skip("duplicate_within_5s"), duplicate)

        val disabled = MessageFilter.evaluate(
            message = IncomingMessage(
                MessageChannelSource.ZALO,
                "Khach hang",
                "hế lô thằng cu e chuyển tiền vào tài khoản của t nhé",
                10_000L,
            ),
            config = defaultConfig.copy(enabled = false),
            dedupCache = dedup,
        )
        assertEquals(FilterDecision.Skip("watcher_disabled"), disabled)

        val shortOk = MessageFilter.evaluate(
            message = IncomingMessage(MessageChannelSource.ZALO, "Khach hang", "ok", 11_000L),
            config = defaultConfig,
            dedupCache = dedup,
        )
        val shortVi = MessageFilter.evaluate(
            message = IncomingMessage(MessageChannelSource.ZALO, "Khach hang", "ừ em", 12_000L),
            config = defaultConfig,
            dedupCache = dedup,
        )
        val emojiOnly = MessageFilter.evaluate(
            message = IncomingMessage(MessageChannelSource.ZALO, "Khach hang", "😂😂😂👍🔥🎉", 13_000L),
            config = defaultConfig,
            dedupCache = dedup,
        )
        assertEquals(FilterDecision.Skip("zalo_too_short"), shortOk)
        assertEquals(FilterDecision.Skip("zalo_too_short"), shortVi)
        assertEquals(FilterDecision.Skip("zalo_too_short"), emojiOnly)

        val truncatedEllipsisChar = MessageFilter.evaluate(
            message = IncomingMessage(
                MessageChannelSource.ZALO,
                "Khach hang",
                "a".repeat(119) + "\u2026",
                14_000L,
            ),
            config = defaultConfig,
            dedupCache = dedup,
        )
        val truncatedThreeDots = MessageFilter.evaluate(
            message = IncomingMessage(
                MessageChannelSource.ZALO,
                "Khach hang",
                "b".repeat(117) + "...",
                15_000L,
            ),
            config = defaultConfig,
            dedupCache = dedup,
        )
        val tooLong = MessageFilter.evaluate(
            message = IncomingMessage(
                MessageChannelSource.ZALO,
                "Khach hang",
                "c".repeat(1001),
                16_000L,
            ),
            config = defaultConfig,
            dedupCache = dedup,
        )
        val shortTrailingDots = MessageFilter.evaluate(
            message = IncomingMessage(
                MessageChannelSource.ZALO,
                "Khach hang",
                "chuyển tiền gấp nhé...",
                17_000L,
            ),
            config = defaultConfig,
            dedupCache = dedup,
        )
        assertEquals(FilterDecision.Skip("zalo_truncated_or_too_long"), truncatedEllipsisChar)
        assertEquals(FilterDecision.Skip("zalo_truncated_or_too_long"), truncatedThreeDots)
        assertEquals(FilterDecision.Skip("zalo_truncated_or_too_long"), tooLong)
        assertEquals(FilterDecision.Accept("zalo_eligible"), shortTrailingDots)
    }

    @Test
    fun backgroundClientRestoresGuestSessionOnceOn401AndLeavesTokenUnchangedOnOtherErrors() {
        var storedToken: String? = "expired-token"
        var restoreCount = 0
        var sendCount = 0

        val okResult = ScamCheckBackgroundClient.executeWithGuestSessionRetry(
            readStoredToken = { storedToken },
            writeStoredToken = { storedToken = it },
            restoreSession = {
                restoreCount += 1
                "fresh-token-$restoreCount"
            },
            sendWithToken = { token ->
                sendCount += 1
                if (token == "expired-token") {
                    throw HttpStatusException(401, "HTTP 401: expired")
                }
                org.json.JSONObject().put("ok", true)
            },
        )
        assertTrue(okResult.getBoolean("ok"))
        assertEquals(1, restoreCount)
        assertEquals(2, sendCount)
        assertEquals("fresh-token-1", storedToken)

        // Repeated 401 after refresh stays bounded to 1 retry
        storedToken = "still-bad"
        var boundedRestores = 0
        var boundedSends = 0
        var threwOnSecond401 = false
        try {
            ScamCheckBackgroundClient.executeWithGuestSessionRetry(
                readStoredToken = { storedToken },
                writeStoredToken = { storedToken = it },
                restoreSession = {
                    boundedRestores += 1
                    "new-bad"
                },
                sendWithToken = {
                    boundedSends += 1
                    throw HttpStatusException(401, "HTTP 401")
                },
            )
        } catch (error: HttpStatusException) {
            threwOnSecond401 = (error.statusCode == 401)
        }
        assertTrue(threwOnSecond401)
        assertEquals(1, boundedRestores)
        assertEquals(2, boundedSends)

        // Non-401 error (e.g. 500) must NOT reset or restore the stored guest token
        storedToken = "good-token"
        var restoresOn500 = 0
        var threw500 = false
        try {
            ScamCheckBackgroundClient.executeWithGuestSessionRetry(
                readStoredToken = { storedToken },
                writeStoredToken = { storedToken = it },
                restoreSession = {
                    restoresOn500 += 1
                    "should-not-run"
                },
                sendWithToken = { throw HttpStatusException(500, "HTTP 500") },
            )
        } catch (error: HttpStatusException) {
            threw500 = (error.statusCode == 500)
        }
        assertTrue(threw500)
        assertEquals(0, restoresOn500)
        assertEquals("good-token", storedToken)
    }

    @Test
    fun smsScanWorkerTruncatesLargeMultibytePayloadWithinWorkDataLimit() {
        val hugeVietnameseBody = "Cảnh báo chuyển khoản khẩn cấp ệ😀 ".repeat(500)
        val truncated = SmsScanWorker.truncateUtf8(hugeVietnameseBody, 6_000)
        assertTrue(truncated.toByteArray(Charsets.UTF_8).size <= 6_000)
        assertTrue(truncated.isNotEmpty())
        assertTrue(!Character.isHighSurrogate(truncated.last()))

        val request = SmsScanWorker.buildRequest(
            message = IncomingMessage(
                source = MessageChannelSource.SMS,
                sender = "0901234567",
                body = hugeVietnameseBody,
                receivedAtMs = 1_700_000_000_000L,
            ),
            isGroupSummary = false,
            receivedElapsedMs = 12_345L,
        )
        assertTrue(request.workSpec.input.getString("body")!!.toByteArray(Charsets.UTF_8).size <= 6_000)
    }

    @Test
    fun backgroundClientRetriesEmpty502WithConnectionCloseAndBubbles401ForGuestRefresh() {
        val scamCheckCalls = AtomicInteger(0)
        val connectionHeaders = CopyOnWriteArrayList<String>()
        val authCalls = AtomicInteger(0)

        val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        server.createContext("/scam-checks") { exchange ->
            exchange.requestBody.readBytes()
            connectionHeaders.add(exchange.requestHeaders.getFirst("Connection").orEmpty())
            val attempt = scamCheckCalls.incrementAndGet()
            if (attempt == 1) {
                exchange.sendResponseHeaders(502, -1)
                exchange.close()
            } else {
                val payload = """{"isSuccess":true,"data":{"verdict":"LOW_RISK"}}""".toByteArray(Charsets.UTF_8)
                exchange.responseHeaders.add("Content-Type", "application/json")
                exchange.sendResponseHeaders(200, payload.size.toLong())
                exchange.responseBody.use { it.write(payload) }
            }
        }
        server.createContext("/scam-checks-auth") { exchange ->
            exchange.requestBody.readBytes()
            authCalls.incrementAndGet()
            val token = exchange.requestHeaders.getFirst("X-Guest-Session").orEmpty()
            if (token == "expired-token") {
                val payload = """{"isSuccess":false,"message":"Unauthorized"}""".toByteArray(Charsets.UTF_8)
                exchange.responseHeaders.add("Content-Type", "application/json")
                exchange.sendResponseHeaders(401, payload.size.toLong())
                exchange.responseBody.use { it.write(payload) }
            } else {
                val payload = """{"isSuccess":true,"data":{"verdict":"SCAM_RISK"}}""".toByteArray(Charsets.UTF_8)
                exchange.responseHeaders.add("Content-Type", "application/json")
                exchange.sendResponseHeaders(200, payload.size.toLong())
                exchange.responseBody.use { it.write(payload) }
            }
        }
        server.start()
        try {
            val payload = org.json.JSONObject()
                .put("inputType", "MESSAGE")
                .put("content", "test message")
            val retried = ScamCheckBackgroundClient.postJsonWithTransportRetry(
                urlString = "http://127.0.0.1:${server.address.port}/scam-checks",
                body = payload,
                token = "guest-token",
                timeoutMs = 3_000,
                retryDelayMs = 0L,
            )
            assertEquals(2, scamCheckCalls.get())
            assertEquals("close", connectionHeaders[1].lowercase(Locale.ROOT))
            assertEquals("LOW_RISK", retried.getJSONObject("data").getString("verdict"))

            var storedToken: String? = "expired-token"
            var restores = 0
            val refreshed = ScamCheckBackgroundClient.executeWithGuestSessionRetry(
                readStoredToken = { storedToken },
                writeStoredToken = { storedToken = it },
                restoreSession = {
                    restores += 1
                    "fresh-token"
                },
                sendWithToken = { token ->
                    ScamCheckBackgroundClient.postJsonWithTransportRetry(
                        urlString = "http://127.0.0.1:${server.address.port}/scam-checks-auth",
                        body = payload,
                        token = token,
                        timeoutMs = 3_000,
                        retryDelayMs = 0L,
                    )
                },
            )
            assertEquals(1, restores)
            assertEquals(2, authCalls.get())
            assertEquals("fresh-token", storedToken)
            assertEquals("SCAM_RISK", refreshed.getJSONObject("data").getString("verdict"))
        } finally {
            server.stop(0)
        }
    }

    @Test
    fun backgroundClientFormatsCleanVietnameseFailureDetailsWithoutHostnameLeaks() {
        val networkDetail = ScamCheckBackgroundClient.formatFailureDetail(
            UnknownHostException(
                """Unable to resolve host "scamshieldapp-production.up.railway.app": No address associated with hostname""",
            ),
        )
        assertTrue(networkDetail.startsWith("Lỗi đường truyền: "))
        val lowerNetwork = networkDetail.lowercase(Locale.ROOT)
        assertFalse(lowerNetwork.contains("scamshieldapp"))
        assertFalse(lowerNetwork.contains("railway"))
        assertFalse(lowerNetwork.contains("hostname"))

        val analysisDetail = ScamCheckBackgroundClient.formatFailureDetail(
            AnalysisHttpException(
                statusCode = 502,
                serverMessage = "AI service error at scamshieldapp-production.up.railway.app",
                isBackendJsonError = true,
            ),
        )
        assertTrue(analysisDetail.startsWith("Lỗi phân tích: "))
        assertFalse(analysisDetail.lowercase(Locale.ROOT).contains("railway"))
    }

    @Test
    fun postScamCheckJsonDoesNotAutoRetryOnGatewayOrTimeoutErrorsAndBubbles401() {
        val plain502Calls = AtomicInteger(0)
        val json502Calls = AtomicInteger(0)
        val timeoutCalls = AtomicInteger(0)
        val authCalls = AtomicInteger(0)

        val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        server.createContext("/plain-502") { exchange ->
            exchange.requestBody.readBytes()
            plain502Calls.incrementAndGet()
            exchange.sendResponseHeaders(502, -1)
            exchange.close()
        }
        server.createContext("/json-502") { exchange ->
            exchange.requestBody.readBytes()
            json502Calls.incrementAndGet()
            val payload = """{"isSuccess":false,"message":"AI service failed"}""".toByteArray(Charsets.UTF_8)
            exchange.responseHeaders.add("Content-Type", "application/json")
            exchange.sendResponseHeaders(502, payload.size.toLong())
            exchange.responseBody.use { it.write(payload) }
        }
        server.createContext("/timeout") { exchange ->
            exchange.requestBody.readBytes()
            timeoutCalls.incrementAndGet()
            try {
                Thread.sleep(600)
            } catch (_: InterruptedException) {
                Thread.currentThread().interrupt()
            }
            exchange.close()
        }
        server.createContext("/auth-401") { exchange ->
            exchange.requestBody.readBytes()
            authCalls.incrementAndGet()
            val token = exchange.requestHeaders.getFirst("X-Guest-Session").orEmpty()
            if (token == "expired-token") {
                val payload = """{"isSuccess":false,"message":"Unauthorized"}""".toByteArray(Charsets.UTF_8)
                exchange.responseHeaders.add("Content-Type", "application/json")
                exchange.sendResponseHeaders(401, payload.size.toLong())
                exchange.responseBody.use { it.write(payload) }
            } else {
                val payload = """{"isSuccess":true,"data":{"verdict":"LOW_RISK"}}""".toByteArray(Charsets.UTF_8)
                exchange.responseHeaders.add("Content-Type", "application/json")
                exchange.sendResponseHeaders(200, payload.size.toLong())
                exchange.responseBody.use { it.write(payload) }
            }
        }
        server.start()
        try {
            val payload = org.json.JSONObject()
                .put("inputType", "MESSAGE")
                .put("content", "test message")
            val base = "http://127.0.0.1:${server.address.port}"

            var plain502Error: ClassifiedAnalysisException? = null
            try {
                ScamCheckBackgroundClient.postScamCheckJson(
                    urlString = "$base/plain-502",
                    body = payload,
                    token = "guest-token",
                    timeoutMs = 2_000,
                )
            } catch (error: ClassifiedAnalysisException) {
                plain502Error = error
            }
            assertEquals(1, plain502Calls.get())
            assertEquals(AnalysisFailureKind.NETWORK, plain502Error?.classified?.kind)
            assertFalse(plain502Error?.classified?.userMessage.orEmpty().contains("tự động thử lại"))

            var json502Error: ClassifiedAnalysisException? = null
            try {
                ScamCheckBackgroundClient.postScamCheckJson(
                    urlString = "$base/json-502",
                    body = payload,
                    token = "guest-token",
                    timeoutMs = 2_000,
                )
            } catch (error: ClassifiedAnalysisException) {
                json502Error = error
            }
            assertEquals(1, json502Calls.get())
            assertEquals(AnalysisFailureKind.ANALYSIS, json502Error?.classified?.kind)

            var timeoutError: ClassifiedAnalysisException? = null
            try {
                ScamCheckBackgroundClient.postScamCheckJson(
                    urlString = "$base/timeout",
                    body = payload,
                    token = "guest-token",
                    timeoutMs = 150,
                )
            } catch (error: ClassifiedAnalysisException) {
                timeoutError = error
            }
            assertEquals(1, timeoutCalls.get())
            assertEquals(AnalysisFailureKind.NETWORK, timeoutError?.classified?.kind)
            assertFalse(timeoutError?.classified?.userMessage.orEmpty().contains("tự động thử lại"))

            var storedToken: String? = "expired-token"
            var restores = 0
            val refreshed = ScamCheckBackgroundClient.executeWithGuestSessionRetry(
                readStoredToken = { storedToken },
                writeStoredToken = { storedToken = it },
                restoreSession = {
                    restores += 1
                    "fresh-token"
                },
                sendWithToken = { token ->
                    ScamCheckBackgroundClient.postScamCheckJson(
                        urlString = "$base/auth-401",
                        body = payload,
                        token = token,
                        timeoutMs = 2_000,
                    )
                },
            )
            assertEquals(1, restores)
            assertEquals(2, authCalls.get())
            assertEquals("fresh-token", storedToken)
            assertEquals("LOW_RISK", refreshed.getJSONObject("data").getString("verdict"))
        } finally {
            server.stop(0)
        }
    }

    @Test
    fun applyScamCheckResponseParsesFullAiDetailsAndDeterministicFallback() {
        val baseEntity = AnalyzedSmsEntity(
            accountKey = "user:1",
            id = "sms-1",
            canonicalSender = "0987654321",
            rawSender = "+84987654321",
            body = "Truy cap http://bit.ly/fake",
            receivedAtMs = 1_750_000_000_000L,
            status = AnalyzedSmsEntity.STATUS_ANALYZING,
            updatedAtMs = 1_750_000_000_000L,
        )

        val aiResponseData = JSONObject().apply {
            put("checkId", 4201)
            put("verdict", "SCAM_RISK")
            put("decidedByStage", "AI_TIER_2")
            put("categoryCode", "PHISHING")
            put("confidence", 0.94)
            put("explanation", "Giải thích từ hệ thống")
            put("safetyGuidance", "Không nhấn vào đường dẫn lạ.")
            put(
                "reasons",
                JSONArray().put(
                    JSONObject()
                        .put("code", "AI_VERDICT")
                        .put("sourceStage", "AI_TIER_2")
                        .put("detail", "Phishing link"),
                ),
            )
            put(
                "aiDetails",
                JSONObject().apply {
                    put("tierExecuted", 2)
                    put(
                        "verdict",
                        JSONObject().apply {
                            put("riskLevel", "SCAM_RISK")
                            put("riskScore", 91.5)
                            put("scamType", "Giả mạo ngân hàng")
                            put("summary", "Tin nhắn giả mạo ngân hàng yêu cầu truy cập link.")
                        },
                    )
                },
            )
        }

        val parsedAi = ScamCheckBackgroundClient.applyScamCheckResponse(baseEntity, aiResponseData, nowMs = 9999L)
        assertEquals(AnalyzedSmsEntity.STATUS_COMPLETED, parsedAi.status)
        assertEquals("4201", parsedAi.checkId)
        assertEquals("SCAM_RISK", parsedAi.verdict)
        assertEquals(91.5, parsedAi.riskScore, 0.001)
        assertEquals(2, parsedAi.tierExecuted)
        assertEquals("Giả mạo ngân hàng", parsedAi.scamType)
        assertEquals("Tin nhắn giả mạo ngân hàng yêu cầu truy cập link.", parsedAi.summary)
        assertEquals("Không nhấn vào đường dẫn lạ.", parsedAi.safetyGuidance)
        assertEquals("AI_TIER_2", parsedAi.decidedByStage)
        assertTrue(parsedAi.reasonsJson.contains("AI_VERDICT"))
        assertTrue(parsedAi.aiDetailsJson.contains("tierExecuted"))
        assertEquals("", parsedAi.errorType)
        assertEquals("", parsedAi.errorMessage)
        assertEquals(9999L, parsedAi.updatedAtMs)

        val fallbackData = JSONObject().apply {
            put("checkId", 55)
            put("verdict", "SCAM_RISK")
            put("decidedByStage", "AI_TIER_1")
            put("categoryCode", "OTP_THEFT")
            put("confidence", 0.82)
            put("explanation", "Chứa dấu hiệu chiếm đoạt OTP.")
            put("safetyGuidance", "Không chia sẻ OTP.")
        }
        val parsedFallback = ScamCheckBackgroundClient.applyScamCheckResponse(baseEntity, fallbackData, nowMs = 10000L)
        assertEquals("55", parsedFallback.checkId)
        assertEquals("OTP_THEFT", parsedFallback.scamType)
        assertEquals(82.0, parsedFallback.riskScore, 0.001)
        assertEquals(1, parsedFallback.tierExecuted)
        assertEquals("Chứa dấu hiệu chiếm đoạt OTP.", parsedFallback.summary)
    }

    @Test
    fun postAuthenticatedScamCheckJsonSendsBearerAuthorizationHeader() {
        val observedAuthHeaders = CopyOnWriteArrayList<String>()
        val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        server.createContext("/scam-checks") { exchange ->
            exchange.requestBody.readBytes()
            observedAuthHeaders.add(exchange.requestHeaders.getFirst("Authorization").orEmpty())
            val payload = """{"isSuccess":true,"data":{"checkId":7,"verdict":"LOW_RISK"}}""".toByteArray(Charsets.UTF_8)
            exchange.responseHeaders.add("Content-Type", "application/json")
            exchange.sendResponseHeaders(200, payload.size.toLong())
            exchange.responseBody.use { it.write(payload) }
        }
        server.start()
        try {
            val response = ScamCheckBackgroundClient.postAuthenticatedScamCheckJson(
                urlString = "http://127.0.0.1:${server.address.port}/scam-checks",
                body = JSONObject().put("inputType", "MESSAGE").put("content", "[SMS - 0987654321] Hi"),
                bearerToken = "jwt-secret-token",
                timeoutMs = 3_000,
            )
            assertEquals("LOW_RISK", response.getJSONObject("data").getString("verdict"))
            assertEquals(listOf("Bearer jwt-secret-token"), observedAuthHeaders)
        } finally {
            server.stop(0)
        }
    }

    @Test
    fun dedupCacheRemoveAllowsImmediateReacceptance() {
        val cache = DedupCache(windowMs = 5_000L)
        val key = "SMS|0987654321|hello"
        assertFalse(cache.checkAndMark(key, 1_000L))
        assertTrue(cache.checkAndMark(key, 2_000L))
        cache.remove(key)
        assertFalse(cache.checkAndMark(key, 2_500L))
    }
}
