package com.scamshield.scamshield_mobile.watcher

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class MessageFilterTest {
    private val defaultConfig = WatcherConfig(
        enabled = true,
        apiBaseUrl = "http://10.0.2.2:8080/api",
        smsPrefixes = listOf("0987", "+84999"),
        zaloWhitelist = listOf("Gia dinh", "Me"),
    )

    @Test
    fun smsMatchesWatchedPrefixAndNormalizesPlus84() {
        val dedup = DedupCache(5_000L)
        val decision = MessageFilter.evaluate(
            message = IncomingMessage(
                source = MessageChannelSource.SMS,
                sender = "+84 987-654-321",
                body = "Chuc mung trung thuong",
                receivedAtMs = 1_000L,
            ),
            config = defaultConfig,
            dedupCache = dedup,
        )
        assertTrue(decision is FilterDecision.Accept)
    }

    @Test
    fun smsSkipsUnwatchedPrefix() {
        val dedup = DedupCache(5_000L)
        val decision = MessageFilter.evaluate(
            message = IncomingMessage(
                source = MessageChannelSource.SMS,
                sender = "0123456789",
                body = "Tin nhan binh thuong",
                receivedAtMs = 1_000L,
            ),
            config = defaultConfig,
            dedupCache = dedup,
        )
        assertEquals(FilterDecision.Skip("prefix_not_watched"), decision)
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
    fun zaloPrefilterAcceptsUrlOrBankAccountAndSkipsBenign() {
        val dedup = DedupCache(5_000L)
        val benign = MessageFilter.evaluate(
            message = IncomingMessage(MessageChannelSource.ZALO, "Khach hang", "Chieu nay 3h hop nhe", 1_000L),
            config = defaultConfig,
            dedupCache = dedup,
        )
        val withUrl = MessageFilter.evaluate(
            message = IncomingMessage(MessageChannelSource.ZALO, "Khach hang", "Nhan qua tai http://bit.ly/fake", 2_000L),
            config = defaultConfig,
            dedupCache = dedup,
        )
        val withBank = MessageFilter.evaluate(
            message = IncomingMessage(MessageChannelSource.ZALO, "Khach hang", "Chuyen vao 19034567890123", 3_000L),
            config = defaultConfig,
            dedupCache = dedup,
        )
        assertEquals(FilterDecision.Skip("zalo_prefilter_benign"), benign)
        assertTrue(withUrl is FilterDecision.Accept)
        assertTrue(withBank is FilterDecision.Accept)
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
}
