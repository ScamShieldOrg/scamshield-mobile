package com.scamshield.scamshield_mobile.callerid

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayInputStream
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

class CallerIdDirectoryClientTest {
    @Test
    fun resolveResourceUrlHandlesBaseUrlsWithAndWithoutApiSuffix() {
        val withoutApi = CallerIdDirectoryClient.resolveResourceUrl(
            apiBaseUrl = "http://10.0.2.2:8080",
            resourcePath = "/resources/blacklist",
            queryParams = linkedMapOf("resourceType" to "PHONE", "page" to "0", "size" to "50"),
        )
        val withApi = CallerIdDirectoryClient.resolveResourceUrl(
            apiBaseUrl = "http://10.0.2.2:8080/api/",
            resourcePath = "/resources/blacklist",
            queryParams = linkedMapOf("resourceType" to "PHONE", "page" to "0", "size" to "50"),
        )

        assertEquals(
            "http://10.0.2.2:8080/api/resources/blacklist?resourceType=PHONE&page=0&size=50",
            withoutApi,
        )
        assertEquals(withoutApi, withApi)
    }

    @Test
    fun parseBlacklistPageParsesPhoneIndicatorsAndFiltersOutNonPhoneAndInvalidEntries() {
        val json = """
            {
              "isSuccess": true,
              "message": "Lấy danh sách đen thành công",
              "data": {
                "data": [
                  {
                    "id": 1,
                    "resourceType": "PHONE",
                    "title": "+84 901 234 567",
                    "categoryName": "Giả mạo công an",
                    "severityLabel": "Nghiêm trọng",
                    "warningCount": 12,
                    "description": "Gọi đe dọa khóa tài khoản"
                  },
                  {
                    "id": 2,
                    "resourceType": "URL",
                    "title": "https://fake-bank.example",
                    "categoryName": "Website giả mạo",
                    "warningCount": 5
                  },
                  {
                    "id": 3,
                    "resourceType": "PHONE_NUMBER",
                    "title": "0911222333",
                    "categoryName": "Legacy type"
                  },
                  {
                    "id": 4,
                    "resourceType": "PHONE",
                    "title": "123",
                    "categoryName": "Quá ngắn"
                  },
                  {
                    "id": 5,
                    "resourceType": "PHONE",
                    "title": "19001234",
                    "categoryName": null,
                    "severityLabel": null,
                    "warningCount": 0,
                    "description": null
                  }
                ],
                "currentPage": 0,
                "hasNext": true
              }
            }
        """.trimIndent()

        val page = CallerIdDirectoryClient.parseBlacklistPage(json)

        assertTrue(page.hasNext)
        assertEquals(0, page.currentPage)
        assertEquals(2, page.items.size)

        val first = page.items[0]
        assertEquals("0901234567", first.canonicalNumber)
        assertEquals("+84 901 234 567", first.displayNumber)
        assertEquals("Giả mạo công an", first.categoryName)
        assertEquals("Nghiêm trọng", first.severityLabel)
        assertEquals(12L, first.warningCount)
        assertEquals("Gọi đe dọa khóa tài khoản", first.description)

        val second = page.items[1]
        assertEquals("19001234", second.canonicalNumber)
        assertEquals("", second.categoryName)
        assertEquals("", second.severityLabel)
        assertEquals("", second.description)
    }

    @Test
    fun parseWhitelistPageExtractsHotlinesAndPhoneVerifiedIndicatorsWithDeduplication() {
        val json = """
            {
              "isSuccess": true,
              "message": "Lấy danh sách trắng thành công",
              "data": {
                "data": [
                  {
                    "id": 10,
                    "name": "Ngân hàng TMCP Ngoại thương Việt Nam",
                    "brandName": "Vietcombank",
                    "verificationReason": "Tài khoản chính thức",
                    "officialHotlines": ["1900 545 413", "+84 24 3824 3524", "123"],
                    "verifiedIndicators": [
                      {"id": 1, "resourceType": "PHONE", "value": "02438243524"},
                      {"id": 2, "resourceType": "PHONE", "value": "+84909888777"},
                      {"id": 3, "resourceType": "URL", "value": "vietcombank.com.vn"},
                      {"id": 4, "resourceType": "SMS_BRANDNAME", "value": "Vietcombank"}
                    ]
                  }
                ],
                "currentPage": 1,
                "hasNext": false
              }
            }
        """.trimIndent()

        val page = CallerIdDirectoryClient.parseWhitelistPage(json)

        assertFalse(page.hasNext)
        assertEquals(1, page.currentPage)
        assertEquals(3, page.items.size)

        val byCanonical = page.items.associateBy { it.canonicalNumber }
        assertTrue(byCanonical.containsKey("1900545413"))
        assertTrue(byCanonical.containsKey("02438243524"))
        assertTrue(byCanonical.containsKey("0909888777"))
        assertEquals("Ngân hàng TMCP Ngoại thương Việt Nam", byCanonical["1900545413"]?.organizationName)
        assertEquals("Vietcombank", byCanonical["0909888777"]?.brandName)
        assertEquals("Tài khoản chính thức", byCanonical["0909888777"]?.verificationReason)
    }

    @Test
    fun buildLookupKeywordStripsLeadingZeroForMobileNumbersAndPreservesHotlines() {
        assertEquals("901234567", CallerIdDirectoryClient.buildLookupKeyword("0901234567"))
        assertEquals("901234567", CallerIdDirectoryClient.buildLookupKeyword("+84 901 234 567"))
        assertEquals("2438243524", CallerIdDirectoryClient.buildLookupKeyword("00842438243524"))
        assertEquals("1900545413", CallerIdDirectoryClient.buildLookupKeyword("1900545413"))
        assertEquals("18001090", CallerIdDirectoryClient.buildLookupKeyword("18001090"))
    }

    @Test
    fun lookupOnlineGuardsAgainstSubstringFalsePositivesAndPrefersBlacklistOverWhitelist() {
        val requestedUrls = mutableListOf<String>()
        val substringOnlyResponse = """
            {
              "isSuccess": true,
              "data": {
                "data": [
                  {
                    "resourceType": "PHONE",
                    "title": "09012345678",
                    "categoryName": "Khác số cuối",
                    "warningCount": 9
                  }
                ],
                "hasNext": false
              }
            }
        """.trimIndent()
        val emptyWhitelist = """{"isSuccess": true, "data": {"data": [], "hasNext": false}}"""

        val noFalsePositive = CallerIdDirectoryClient.lookupOnlineInternal(
            apiBaseUrl = "https://api.scamshield.vn/api",
            rawNumber = "+84 901 234 567",
            httpGet = { url, _ ->
                synchronized(requestedUrls) { requestedUrls.add(url) }
                if (url.contains("/resources/blacklist")) substringOnlyResponse else emptyWhitelist
            },
        )
        assertNull(noFalsePositive)
        assertTrue(requestedUrls.any { it.contains("/api/resources/blacklist") && it.contains("keyword=901234567") && it.contains("resourceType=PHONE") })
        assertTrue(requestedUrls.any { it.contains("/api/resources/whitelist") && it.contains("keyword=901234567") })

        val exactBlacklist = """
            {
              "isSuccess": true,
              "data": {
                "data": [
                  {
                    "resourceType": "PHONE",
                    "title": "0901234567",
                    "categoryName": "Lừa đảo",
                    "warningCount": 5
                  }
                ],
                "hasNext": false
              }
            }
        """.trimIndent()
        val exactWhitelist = """
            {
              "isSuccess": true,
              "data": {
                "data": [
                  {
                    "name": "Tổ chức X",
                    "officialHotlines": ["+84901234567"]
                  }
                ],
                "hasNext": false
              }
            }
        """.trimIndent()

        val conflictMatch = CallerIdDirectoryClient.lookupOnlineInternal(
            apiBaseUrl = "https://api.scamshield.vn",
            rawNumber = "+84901234567",
            httpGet = { url, _ ->
                if (url.contains("/resources/blacklist")) exactBlacklist else exactWhitelist
            },
        )
        assertNotNull(conflictMatch)
        assertTrue(conflictMatch is CallerIdMatch.Blacklist)
        assertEquals("0901234567", conflictMatch?.canonicalNumber)
    }

    @Test
    fun fetchDirectoryPaginatesAndFailsClosedWhenInitialFetchFails() {
        val page0Blacklist = """
            {
              "isSuccess": true,
              "data": {
                "data": [{"resourceType": "PHONE", "title": "0901111111", "categoryName": "A", "warningCount": 2}],
                "currentPage": 0,
                "hasNext": true
              }
            }
        """.trimIndent()
        val page1Blacklist = """
            {
              "isSuccess": true,
              "data": {
                "data": [{"resourceType": "PHONE", "title": "+84902222222", "categoryName": "B", "warningCount": 4}],
                "currentPage": 1,
                "hasNext": false
              }
            }
        """.trimIndent()
        val page0Whitelist = """
            {
              "isSuccess": true,
              "data": {
                "data": [{"name": "Ngân hàng A", "brandName": "BankA", "officialHotlines": ["19001111"]}],
                "currentPage": 0,
                "hasNext": false
              }
            }
        """.trimIndent()

        val snapshot = CallerIdDirectoryClient.fetchDirectoryInternal(
            apiBaseUrl = "https://api.scamshield.vn/api",
            maxPages = 5,
            syncedAtMs = 1_750_000_000_000L,
            httpGet = { url, _ ->
                when {
                    url.contains("/resources/blacklist") && url.contains("page=0") -> page0Blacklist
                    url.contains("/resources/blacklist") && url.contains("page=1") -> page1Blacklist
                    url.contains("/resources/whitelist") && url.contains("page=0") -> page0Whitelist
                    else -> null
                }
            },
        )

        assertNotNull(snapshot)
        assertEquals(2, snapshot!!.blacklistByCanonical.size)
        assertEquals(1, snapshot.whitelistByCanonical.size)
        assertEquals(1_750_000_000_000L, snapshot.syncedAtMs)
        assertTrue(snapshot.blacklistByCanonical.containsKey("0901111111"))
        assertTrue(snapshot.blacklistByCanonical.containsKey("0902222222"))
        assertTrue(snapshot.whitelistByCanonical.containsKey("19001111"))

        val failedSnapshot = CallerIdDirectoryClient.fetchDirectoryInternal(
            apiBaseUrl = "https://api.scamshield.vn",
            httpGet = { _, _ -> null },
        )
        assertNull(failedSnapshot)
    }

    @Test
    fun lookupOnlineWithOutcomeDistinguishesNotFoundFromTransportFailure() {
        val emptyPage = """{"isSuccess": true, "data": {"data": [], "hasNext": false}}"""

        val notFound = CallerIdDirectoryClient.lookupOnlineWithOutcomeInternal(
            apiBaseUrl = "https://api.scamshield.vn/api",
            rawNumber = "0988777666",
            httpGet = { _, _ -> emptyPage },
        )
        assertEquals(OnlineLookupOutcome.NotFound, notFound)

        val partialFailure = CallerIdDirectoryClient.lookupOnlineWithOutcomeInternal(
            apiBaseUrl = "https://api.scamshield.vn/api",
            rawNumber = "0988777666",
            httpGet = { url, _ ->
                if (url.contains("/resources/blacklist")) null else emptyPage
            },
        )
        assertEquals(OnlineLookupOutcome.Failed, partialFailure)
    }

    @Test
    fun fetchDirectoryFailsClosedOnHtmlMalformedJsonIsSuccessFalseMissingArrayAndMidPaginationFailure() {
        val validBlacklistPage0 = """
            {
              "isSuccess": true,
              "data": {
                "data": [{"resourceType": "PHONE", "title": "0901111111", "categoryName": "A", "warningCount": 1}],
                "currentPage": 0,
                "hasNext": true
              }
            }
        """.trimIndent()
        val validBlacklistSingle = """
            {
              "isSuccess": true,
              "data": {
                "data": [{"resourceType": "PHONE", "title": "0901111111", "categoryName": "A", "warningCount": 1}],
                "currentPage": 0,
                "hasNext": false
              }
            }
        """.trimIndent()
        val validWhitelistPage0 = """
            {
              "isSuccess": true,
              "data": {
                "data": [{"name": "Org A", "officialHotlines": ["19001111"]}],
                "currentPage": 0,
                "hasNext": true
              }
            }
        """.trimIndent()
        val validWhitelistSingle = """
            {
              "isSuccess": true,
              "data": {
                "data": [{"name": "Org A", "officialHotlines": ["19001111"]}],
                "currentPage": 0,
                "hasNext": false
              }
            }
        """.trimIndent()

        // HTTP 200 HTML response -> fail-closed
        assertNull(
            CallerIdDirectoryClient.fetchDirectoryInternal(
                apiBaseUrl = "https://api.scamshield.vn",
                httpGet = { _, _ -> "<html><body>502 Bad Gateway</body></html>" },
            ),
        )

        // Malformed JSON -> fail-closed
        assertNull(
            CallerIdDirectoryClient.fetchDirectoryInternal(
                apiBaseUrl = "https://api.scamshield.vn",
                httpGet = { _, _ -> "{truncated json" },
            ),
        )

        // isSuccess: false -> fail-closed
        assertNull(
            CallerIdDirectoryClient.fetchDirectoryInternal(
                apiBaseUrl = "https://api.scamshield.vn",
                httpGet = { _, _ -> """{"isSuccess": false, "data": {"data": [], "hasNext": false}}""" },
            ),
        )

        // Missing data.data array -> fail-closed
        assertNull(
            CallerIdDirectoryClient.fetchDirectoryInternal(
                apiBaseUrl = "https://api.scamshield.vn",
                httpGet = { _, _ -> """{"isSuccess": true, "data": {"currentPage": 0, "hasNext": false}}""" },
            ),
        )

        // Mid-pagination blacklist page=1 returns null -> fail-closed
        assertNull(
            CallerIdDirectoryClient.fetchDirectoryInternal(
                apiBaseUrl = "https://api.scamshield.vn",
                httpGet = { url, _ ->
                    when {
                        url.contains("/resources/blacklist") && url.contains("page=0") -> validBlacklistPage0
                        url.contains("/resources/blacklist") && url.contains("page=1") -> null
                        url.contains("/resources/whitelist") -> validWhitelistSingle
                        else -> null
                    }
                },
            ),
        )

        // Mid-pagination blacklist page=1 returns malformed JSON -> fail-closed
        assertNull(
            CallerIdDirectoryClient.fetchDirectoryInternal(
                apiBaseUrl = "https://api.scamshield.vn",
                httpGet = { url, _ ->
                    when {
                        url.contains("/resources/blacklist") && url.contains("page=0") -> validBlacklistPage0
                        url.contains("/resources/blacklist") && url.contains("page=1") -> "not-json"
                        url.contains("/resources/whitelist") -> validWhitelistSingle
                        else -> null
                    }
                },
            ),
        )

        // Mid-pagination whitelist page=1 fails -> fail-closed
        assertNull(
            CallerIdDirectoryClient.fetchDirectoryInternal(
                apiBaseUrl = "https://api.scamshield.vn",
                httpGet = { url, _ ->
                    when {
                        url.contains("/resources/blacklist") -> validBlacklistSingle
                        url.contains("/resources/whitelist") && url.contains("page=0") -> validWhitelistPage0
                        url.contains("/resources/whitelist") && url.contains("page=1") ->
                            """{"isSuccess": false, "data": {"data": [], "hasNext": false}}"""
                        else -> null
                    }
                },
            ),
        )
    }

    @Test
    fun lookupOnlineReturnsImmediatelyOnBlacklistMatchWithoutWaitingForStalledWhitelist() {
        val exactBlacklist = """
            {
              "isSuccess": true,
              "data": {
                "data": [
                  {
                    "resourceType": "PHONE",
                    "title": "0901234567",
                    "categoryName": "Giả mạo công an",
                    "warningCount": 10
                  }
                ],
                "hasNext": false
              }
            }
        """.trimIndent()
        val whitelistBlockLatch = CountDownLatch(1)
        val startNs = System.nanoTime()

        val outcome = CallerIdDirectoryClient.lookupOnlineWithOutcomeInternal(
            apiBaseUrl = "https://api.scamshield.vn",
            rawNumber = "0901234567",
            timeoutMs = 2_000,
            httpGet = { url, _ ->
                if (url.contains("/resources/blacklist")) {
                    exactBlacklist
                } else {
                    try {
                        whitelistBlockLatch.await(3, TimeUnit.SECONDS)
                    } catch (_: InterruptedException) {
                        Thread.currentThread().interrupt()
                    }
                    null
                }
            },
        )
        val elapsedMs = TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - startNs)
        whitelistBlockLatch.countDown()

        assertTrue(outcome is OnlineLookupOutcome.Matched)
        assertTrue((outcome as OnlineLookupOutcome.Matched).match is CallerIdMatch.Blacklist)
        assertTrue("Expected early blacklist return (<800ms), got ${elapsedMs}ms", elapsedMs < 800L)
    }

    @Test
    fun lookupOnlineRespectsSingleSharedDeadlineWhenBothEndpointsStall() {
        val stallLatch = CountDownLatch(1)
        val timeoutMs = 200
        val startNs = System.nanoTime()

        val outcome = CallerIdDirectoryClient.lookupOnlineWithOutcomeInternal(
            apiBaseUrl = "https://api.scamshield.vn",
            rawNumber = "0988111222",
            timeoutMs = timeoutMs,
            httpGet = { _, _ ->
                try {
                    stallLatch.await(5, TimeUnit.SECONDS)
                } catch (_: InterruptedException) {
                    Thread.currentThread().interrupt()
                }
                null
            },
        )
        val elapsedMs = TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - startNs)
        stallLatch.countDown()

        assertEquals(OnlineLookupOutcome.Failed, outcome)
        // waitBudgetMs = 200 + 300 = 500ms; shared deadline must not double to ~1000ms
        assertTrue("Expected shared deadline (<850ms), got ${elapsedMs}ms", elapsedMs < 850L)
    }

    @Test
    fun lookupOnlineReturnsFailedWhenHasNextIsTrueWithoutExactMatchAndUsesPageSize25() {
        val requestedUrls = mutableListOf<String>()
        val pageNoMatchHasNext = """{"isSuccess": true, "data": {"data": [], "hasNext": true}}"""
        val pageNoMatchFinal = """{"isSuccess": true, "data": {"data": [], "hasNext": false}}"""

        val blacklistHasNextOutcome = CallerIdDirectoryClient.lookupOnlineWithOutcomeInternal(
            apiBaseUrl = "https://api.scamshield.vn",
            rawNumber = "0988333444",
            httpGet = { url, _ ->
                synchronized(requestedUrls) { requestedUrls.add(url) }
                if (url.contains("/resources/blacklist")) pageNoMatchHasNext else pageNoMatchFinal
            },
        )
        assertEquals(OnlineLookupOutcome.Failed, blacklistHasNextOutcome)
        assertTrue(requestedUrls.all { it.contains("size=25") })

        val whitelistHasNextOutcome = CallerIdDirectoryClient.lookupOnlineWithOutcomeInternal(
            apiBaseUrl = "https://api.scamshield.vn",
            rawNumber = "0988333444",
            httpGet = { url, _ ->
                if (url.contains("/resources/whitelist")) pageNoMatchHasNext else pageNoMatchFinal
            },
        )
        assertEquals(OnlineLookupOutcome.Failed, whitelistHasNextOutcome)
    }

    @Test
    fun securityHardeningRejectsCleartextHttpOversizedBodiesAndStripsQueryPiiFromLogs() {
        val calls = AtomicInteger(0)
        val cleartextLookup = CallerIdDirectoryClient.lookupOnlineWithOutcomeInternal(
            apiBaseUrl = "http://api.scamshield.vn",
            rawNumber = "0901234567",
            allowCleartext = false,
            httpGet = { _, _ ->
                calls.incrementAndGet()
                """{"isSuccess": true, "data": {"data": [], "hasNext": false}}"""
            },
        )
        assertEquals(OnlineLookupOutcome.Failed, cleartextLookup)
        assertEquals(0, calls.get())

        val cleartextSync = CallerIdDirectoryClient.fetchDirectoryInternal(
            apiBaseUrl = "http://api.scamshield.vn",
            allowCleartext = false,
            httpGet = { _, _ ->
                calls.incrementAndGet()
                """{"isSuccess": true, "data": {"data": [], "hasNext": false}}"""
            },
        )
        assertNull(cleartextSync)
        assertEquals(0, calls.get())

        assertTrue(CallerIdDirectoryClient.isAllowedUrl("https://api.scamshield.vn/api/resources/blacklist", allowCleartext = false))
        assertFalse(CallerIdDirectoryClient.isAllowedUrl("http://api.scamshield.vn/api/resources/blacklist", allowCleartext = false))
        assertTrue(CallerIdDirectoryClient.isAllowedUrl("http://10.0.2.2:8080/api/resources/blacklist", allowCleartext = true))
        assertFalse(CallerIdDirectoryClient.isAllowedUrl("file:///etc/passwd", allowCleartext = true))
        assertFalse(CallerIdDirectoryClient.isAllowedUrl("ftp://api.scamshield.vn/file", allowCleartext = true))

        // Oversized response body exceeds MAX_LOOKUP_RESPONSE_BYTES
        val oversizedBody = "x".repeat(CallerIdDirectoryClient.MAX_LOOKUP_RESPONSE_BYTES + 1)
        val emptyPage = """{"isSuccess": true, "data": {"data": [], "hasNext": false}}"""
        val oversizedOutcome = CallerIdDirectoryClient.lookupOnlineWithOutcomeInternal(
            apiBaseUrl = "https://api.scamshield.vn",
            rawNumber = "0901234567",
            httpGet = { url, _ ->
                if (url.contains("/resources/blacklist")) oversizedBody else emptyPage
            },
        )
        assertEquals(OnlineLookupOutcome.Failed, oversizedOutcome)

        // Direct bounded stream reader check
        val exactPayload = "a".repeat(128)
        assertEquals(
            exactPayload,
            CallerIdDirectoryClient.readBoundedUtf8(ByteArrayInputStream(exactPayload.toByteArray()), 128),
        )
        val tooLargePayload = "a".repeat(129)
        assertNull(
            CallerIdDirectoryClient.readBoundedUtf8(ByteArrayInputStream(tooLargePayload.toByteArray()), 128),
        )

        // Log sanitizer strips query params (phone number PII) and host
        val sanitized = CallerIdDirectoryClient.sanitizeUrlForLog(
            "https://api.scamshield.vn/api/resources/blacklist?resourceType=PHONE&keyword=901234567&page=0&size=25",
        )
        assertEquals("/api/resources/blacklist", sanitized)
        assertFalse(sanitized.contains("901234567"))
        assertFalse(sanitized.contains("keyword"))
    }
}
