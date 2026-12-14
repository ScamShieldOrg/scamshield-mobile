package com.scamshield.scamshield_mobile.callerid

import android.util.Log
import com.scamshield.scamshield_mobile.call.CallNumberMatcher
import com.scamshield.scamshield_mobile.voip.PostCallConfigStore
import org.json.JSONObject
import java.io.BufferedReader
import java.io.InputStreamReader
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.util.concurrent.Callable
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

data class CallerIdParsedPage<T>(
    val items: List<T>,
    val hasNext: Boolean,
    val currentPage: Int,
)

object CallerIdDirectoryClient {
    private const val TAG = "ScamShieldCallerId"
    const val MIN_CALLER_ID_DIGITS = 4
    private const val RESOURCE_TYPE_PHONE = "PHONE"
    private const val SYNC_PAGE_SIZE = 50
    private const val LOOKUP_PAGE_SIZE = 10
    private const val SYNC_TIMEOUT_MS = 10_000
    private const val DEFAULT_LOOKUP_TIMEOUT_MS = 2_500

    private val lookupPool = Executors.newFixedThreadPool(4) { runnable ->
        Thread(runnable, "scamshield-callerid-http").apply { isDaemon = true }
    }

    fun resolveResourceUrl(
        apiBaseUrl: String,
        resourcePath: String,
        queryParams: Map<String, String> = emptyMap(),
    ): String {
        val root = PostCallConfigStore.stripApiSuffix(apiBaseUrl)
        val normalizedPath = if (resourcePath.startsWith("/")) resourcePath else "/$resourcePath"
        val base = "$root/api$normalizedPath"
        if (queryParams.isEmpty()) return base
        val query = queryParams.entries
            .filter { it.value.isNotEmpty() }
            .joinToString("&") { (k, v) ->
                "${URLEncoder.encode(k, "UTF-8")}=${URLEncoder.encode(v, "UTF-8")}"
            }
        return if (query.isEmpty()) base else "$base?$query"
    }

    fun buildLookupKeyword(canonicalNumber: String): String {
        val cleaned = CallNumberMatcher.normalize(canonicalNumber)
        return if (cleaned.startsWith("0") && cleaned.length >= 9) {
            cleaned.substring(1)
        } else {
            cleaned
        }
    }

    fun selectExactMatch(
        canonicalNumber: String,
        blacklistCandidates: List<CallerIdMatch.Blacklist>,
        whitelistCandidates: List<CallerIdMatch.Whitelist>,
    ): CallerIdMatch? {
        val target = CallNumberMatcher.normalize(canonicalNumber)
        if (target.length < MIN_CALLER_ID_DIGITS) return null
        blacklistCandidates.firstOrNull { candidate ->
            CallNumberMatcher.normalize(candidate.canonicalNumber) == target
        }?.let { return it }
        whitelistCandidates.firstOrNull { candidate ->
            CallNumberMatcher.normalize(candidate.canonicalNumber) == target
        }?.let { return it }
        return null
    }

    fun parseBlacklistPage(json: String): CallerIdParsedPage<CallerIdMatch.Blacklist> {
        val root = try {
            JSONObject(json)
        } catch (_: Exception) {
            return CallerIdParsedPage(emptyList(), hasNext = false, currentPage = 0)
        }
        if (root.has("isSuccess") && !root.optBoolean("isSuccess", true)) {
            return CallerIdParsedPage(emptyList(), hasNext = false, currentPage = 0)
        }
        val pageObj = root.optJSONObject("data")
            ?: return CallerIdParsedPage(emptyList(), hasNext = false, currentPage = 0)
        val hasNext = pageObj.optBoolean("hasNext", false)
        val currentPage = pageObj.optInt("currentPage", 0)
        val array = pageObj.optJSONArray("data")
            ?: return CallerIdParsedPage(emptyList(), hasNext = hasNext, currentPage = currentPage)

        val items = ArrayList<CallerIdMatch.Blacklist>(array.length())
        for (i in 0 until array.length()) {
            val obj = array.optJSONObject(i) ?: continue
            val resourceType = obj.optNonNullString("resourceType").trim()
            if (!resourceType.equals(RESOURCE_TYPE_PHONE, ignoreCase = true)) {
                continue
            }
            val title = obj.optNonNullString("title").trim()
            val canonical = CallNumberMatcher.normalize(title)
            if (canonical.length < MIN_CALLER_ID_DIGITS) {
                continue
            }
            items.add(
                CallerIdMatch.Blacklist(
                    canonicalNumber = canonical,
                    displayNumber = title,
                    categoryName = obj.optNonNullString("categoryName").trim(),
                    severityLabel = obj.optNonNullString("severityLabel").trim(),
                    warningCount = obj.optNonNullLong("warningCount", 0L).coerceAtLeast(0L),
                    description = obj.optNonNullString("description").trim(),
                ),
            )
        }
        return CallerIdParsedPage(items = items, hasNext = hasNext, currentPage = currentPage)
    }

    fun parseWhitelistPage(json: String): CallerIdParsedPage<CallerIdMatch.Whitelist> {
        val root = try {
            JSONObject(json)
        } catch (_: Exception) {
            return CallerIdParsedPage(emptyList(), hasNext = false, currentPage = 0)
        }
        if (root.has("isSuccess") && !root.optBoolean("isSuccess", true)) {
            return CallerIdParsedPage(emptyList(), hasNext = false, currentPage = 0)
        }
        val pageObj = root.optJSONObject("data")
            ?: return CallerIdParsedPage(emptyList(), hasNext = false, currentPage = 0)
        val hasNext = pageObj.optBoolean("hasNext", false)
        val currentPage = pageObj.optInt("currentPage", 0)
        val array = pageObj.optJSONArray("data")
            ?: return CallerIdParsedPage(emptyList(), hasNext = hasNext, currentPage = currentPage)

        val items = ArrayList<CallerIdMatch.Whitelist>()
        for (i in 0 until array.length()) {
            val obj = array.optJSONObject(i) ?: continue
            val orgName = obj.optNonNullString("name").trim()
            val brandName = obj.optNonNullString("brandName").trim()
            val verificationReason = obj.optNonNullString("verificationReason").trim()

            val numbersByCanonical = LinkedHashMap<String, String>()
            val hotlines = obj.optJSONArray("officialHotlines")
            if (hotlines != null) {
                for (j in 0 until hotlines.length()) {
                    if (hotlines.isNull(j)) continue
                    val raw = hotlines.optString(j, "").trim()
                    val canonical = CallNumberMatcher.normalize(raw)
                    if (canonical.length >= MIN_CALLER_ID_DIGITS && !numbersByCanonical.containsKey(canonical)) {
                        numbersByCanonical[canonical] = raw
                    }
                }
            }
            val indicators = obj.optJSONArray("verifiedIndicators")
            if (indicators != null) {
                for (j in 0 until indicators.length()) {
                    val indicator = indicators.optJSONObject(j) ?: continue
                    val resourceType = indicator.optNonNullString("resourceType").trim()
                    if (!resourceType.equals(RESOURCE_TYPE_PHONE, ignoreCase = true)) {
                        continue
                    }
                    val raw = indicator.optNonNullString("value").trim()
                    val canonical = CallNumberMatcher.normalize(raw)
                    if (canonical.length >= MIN_CALLER_ID_DIGITS && !numbersByCanonical.containsKey(canonical)) {
                        numbersByCanonical[canonical] = raw
                    }
                }
            }
            for ((canonical, displayNumber) in numbersByCanonical) {
                items.add(
                    CallerIdMatch.Whitelist(
                        canonicalNumber = canonical,
                        displayNumber = displayNumber,
                        organizationName = orgName,
                        brandName = brandName,
                        verificationReason = verificationReason,
                    ),
                )
            }
        }
        return CallerIdParsedPage(items = items, hasNext = hasNext, currentPage = currentPage)
    }

    fun fetchDirectory(
        apiBaseUrl: String,
        maxPages: Int = 5,
    ): CallerIdDirectorySnapshot? = fetchDirectoryInternal(
        apiBaseUrl = apiBaseUrl,
        maxPages = maxPages,
        syncedAtMs = System.currentTimeMillis(),
        httpGet = ::executeGet,
    )

    internal fun fetchDirectoryInternal(
        apiBaseUrl: String,
        maxPages: Int = 5,
        syncedAtMs: Long = System.currentTimeMillis(),
        httpGet: (String, Int) -> String? = ::executeGet,
    ): CallerIdDirectorySnapshot? {
        if (apiBaseUrl.isBlank()) return null
        val boundedPages = maxPages.coerceAtLeast(1)

        val blacklistMap = LinkedHashMap<String, CallerIdMatch.Blacklist>()
        var blacklistFirstPageOk = false
        for (page in 0 until boundedPages) {
            val url = resolveResourceUrl(
                apiBaseUrl = apiBaseUrl,
                resourcePath = "/resources/blacklist",
                queryParams = linkedMapOf(
                    "resourceType" to RESOURCE_TYPE_PHONE,
                    "page" to page.toString(),
                    "size" to SYNC_PAGE_SIZE.toString(),
                ),
            )
            val body = httpGet(url, SYNC_TIMEOUT_MS) ?: break
            val parsed = parseBlacklistPage(body)
            if (page == 0) blacklistFirstPageOk = true
            for (item in parsed.items) {
                blacklistMap.putIfAbsent(item.canonicalNumber, item)
            }
            if (!parsed.hasNext) break
        }

        val whitelistMap = LinkedHashMap<String, CallerIdMatch.Whitelist>()
        var whitelistFirstPageOk = false
        for (page in 0 until boundedPages) {
            val url = resolveResourceUrl(
                apiBaseUrl = apiBaseUrl,
                resourcePath = "/resources/whitelist",
                queryParams = linkedMapOf(
                    "page" to page.toString(),
                    "size" to SYNC_PAGE_SIZE.toString(),
                ),
            )
            val body = httpGet(url, SYNC_TIMEOUT_MS) ?: break
            val parsed = parseWhitelistPage(body)
            if (page == 0) whitelistFirstPageOk = true
            for (item in parsed.items) {
                whitelistMap.putIfAbsent(item.canonicalNumber, item)
            }
            if (!parsed.hasNext) break
        }

        if (!blacklistFirstPageOk || !whitelistFirstPageOk) {
            return null
        }

        return CallerIdDirectorySnapshot(
            blacklistByCanonical = blacklistMap,
            whitelistByCanonical = whitelistMap,
            syncedAtMs = syncedAtMs,
        )
    }

    fun lookupOnline(
        apiBaseUrl: String,
        rawNumber: String,
        timeoutMs: Int = DEFAULT_LOOKUP_TIMEOUT_MS,
    ): CallerIdMatch? = when (
        val outcome = lookupOnlineWithOutcome(
            apiBaseUrl = apiBaseUrl,
            rawNumber = rawNumber,
            timeoutMs = timeoutMs,
        )
    ) {
        is OnlineLookupOutcome.Matched -> outcome.match
        OnlineLookupOutcome.NotFound, OnlineLookupOutcome.Failed -> null
    }

    fun lookupOnlineWithOutcome(
        apiBaseUrl: String,
        rawNumber: String,
        timeoutMs: Int = DEFAULT_LOOKUP_TIMEOUT_MS,
    ): OnlineLookupOutcome = lookupOnlineWithOutcomeInternal(
        apiBaseUrl = apiBaseUrl,
        rawNumber = rawNumber,
        timeoutMs = timeoutMs,
        httpGet = ::executeGet,
    )

    internal fun lookupOnlineInternal(
        apiBaseUrl: String,
        rawNumber: String,
        timeoutMs: Int = DEFAULT_LOOKUP_TIMEOUT_MS,
        httpGet: (String, Int) -> String? = ::executeGet,
    ): CallerIdMatch? = when (
        val outcome = lookupOnlineWithOutcomeInternal(
            apiBaseUrl = apiBaseUrl,
            rawNumber = rawNumber,
            timeoutMs = timeoutMs,
            httpGet = httpGet,
        )
    ) {
        is OnlineLookupOutcome.Matched -> outcome.match
        OnlineLookupOutcome.NotFound, OnlineLookupOutcome.Failed -> null
    }

    internal fun lookupOnlineWithOutcomeInternal(
        apiBaseUrl: String,
        rawNumber: String,
        timeoutMs: Int = DEFAULT_LOOKUP_TIMEOUT_MS,
        httpGet: (String, Int) -> String? = ::executeGet,
    ): OnlineLookupOutcome {
        if (apiBaseUrl.isBlank()) return OnlineLookupOutcome.Failed
        val canonical = CallNumberMatcher.normalize(rawNumber)
        if (canonical.length < MIN_CALLER_ID_DIGITS) return OnlineLookupOutcome.NotFound
        val keyword = buildLookupKeyword(canonical)
        val effectiveTimeoutMs = timeoutMs.coerceAtLeast(200)

        val blacklistUrl = resolveResourceUrl(
            apiBaseUrl = apiBaseUrl,
            resourcePath = "/resources/blacklist",
            queryParams = linkedMapOf(
                "resourceType" to RESOURCE_TYPE_PHONE,
                "keyword" to keyword,
                "page" to "0",
                "size" to LOOKUP_PAGE_SIZE.toString(),
            ),
        )
        val whitelistUrl = resolveResourceUrl(
            apiBaseUrl = apiBaseUrl,
            resourcePath = "/resources/whitelist",
            queryParams = linkedMapOf(
                "keyword" to keyword,
                "page" to "0",
                "size" to LOOKUP_PAGE_SIZE.toString(),
            ),
        )

        val blacklistFuture = lookupPool.submit(
            Callable<Pair<Boolean, List<CallerIdMatch.Blacklist>>> {
                val body = httpGet(blacklistUrl, effectiveTimeoutMs) ?: return@Callable (false to emptyList())
                val parsed = parseBlacklistPageResult(body) ?: return@Callable (false to emptyList())
                true to parsed.items
            },
        )
        val whitelistFuture = lookupPool.submit(
            Callable<Pair<Boolean, List<CallerIdMatch.Whitelist>>> {
                val body = httpGet(whitelistUrl, effectiveTimeoutMs) ?: return@Callable (false to emptyList())
                val parsed = parseWhitelistPageResult(body) ?: return@Callable (false to emptyList())
                true to parsed.items
            },
        )

        val waitBudgetMs = effectiveTimeoutMs.toLong() + 300L
        val (blacklistOk, blacklistItems) = try {
            blacklistFuture.get(waitBudgetMs, TimeUnit.MILLISECONDS)
        } catch (error: InterruptedException) {
            Thread.currentThread().interrupt()
            blacklistFuture.cancel(true)
            false to emptyList()
        } catch (_: Exception) {
            blacklistFuture.cancel(true)
            false to emptyList()
        }

        val (whitelistOk, whitelistItems) = try {
            whitelistFuture.get(waitBudgetMs, TimeUnit.MILLISECONDS)
        } catch (error: InterruptedException) {
            Thread.currentThread().interrupt()
            whitelistFuture.cancel(true)
            false to emptyList()
        } catch (_: Exception) {
            whitelistFuture.cancel(true)
            false to emptyList()
        }

        val exact = selectExactMatch(
            canonicalNumber = canonical,
            blacklistCandidates = blacklistItems,
            whitelistCandidates = whitelistItems,
        )
        if (exact != null) {
            return OnlineLookupOutcome.Matched(exact)
        }
        return if (blacklistOk && whitelistOk) {
            OnlineLookupOutcome.NotFound
        } else {
            OnlineLookupOutcome.Failed
        }
    }

    private fun parseBlacklistPageResult(json: String): CallerIdParsedPage<CallerIdMatch.Blacklist>? {
        val root = try {
            JSONObject(json)
        } catch (_: Exception) {
            return null
        }
        if (root.has("isSuccess") && !root.optBoolean("isSuccess", true)) {
            return null
        }
        if (root.optJSONObject("data") == null) {
            return null
        }
        return parseBlacklistPage(json)
    }

    private fun parseWhitelistPageResult(json: String): CallerIdParsedPage<CallerIdMatch.Whitelist>? {
        val root = try {
            JSONObject(json)
        } catch (_: Exception) {
            return null
        }
        if (root.has("isSuccess") && !root.optBoolean("isSuccess", true)) {
            return null
        }
        if (root.optJSONObject("data") == null) {
            return null
        }
        return parseWhitelistPage(json)
    }

    private fun executeGet(urlString: String, timeoutMs: Int): String? {
        val connection = try {
            (URL(urlString).openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                connectTimeout = timeoutMs
                readTimeout = timeoutMs
                setRequestProperty("Accept", "application/json")
                setRequestProperty("ngrok-skip-browser-warning", "true")
            }
        } catch (error: Exception) {
            Log.w(TAG, "HTTP_OPEN_FAILED url=$urlString err=${error.message}")
            return null
        }
        return try {
            val code = connection.responseCode
            if (code !in 200..299) {
                Log.w(TAG, "HTTP_STATUS_$code url=$urlString")
                return null
            }
            BufferedReader(InputStreamReader(connection.inputStream, Charsets.UTF_8)).use { reader ->
                reader.readText()
            }
        } catch (error: Exception) {
            Log.w(TAG, "HTTP_GET_FAILED url=$urlString err=${error.message}")
            null
        } finally {
            connection.disconnect()
        }
    }

    private fun JSONObject.optNonNullString(key: String, fallback: String = ""): String {
        return if (!has(key) || isNull(key)) fallback else optString(key, fallback)
    }

    private fun JSONObject.optNonNullLong(key: String, fallback: Long = 0L): Long {
        return if (!has(key) || isNull(key)) fallback else optLong(key, fallback)
    }
}
