package com.scamshield.scamshield_mobile.callerid

import android.util.Log
import com.scamshield.scamshield_mobile.call.CallNumberMatcher
import com.scamshield.scamshield_mobile.voip.PostCallConfigStore
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URI
import java.net.URL
import java.net.URLEncoder
import java.util.Locale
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
    internal const val LOOKUP_PAGE_SIZE = 25
    private const val SYNC_TIMEOUT_MS = 10_000
    private const val DEFAULT_LOOKUP_TIMEOUT_MS = 2_500
    private const val MAX_CONNECT_TIMEOUT_MS = 1_500
    internal const val MAX_LOOKUP_RESPONSE_BYTES = 256 * 1024
    internal const val MAX_SYNC_RESPONSE_BYTES = 2 * 1024 * 1024

    private data class PageFetchResult<T>(
        val ok: Boolean,
        val items: List<T>,
        val hasNext: Boolean,
    )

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

    internal fun sanitizeUrlForLog(urlString: String): String {
        return try {
            val path = URL(urlString).path
            if (path.isNullOrBlank()) "/" else path
        } catch (_: Exception) {
            val withoutQuery = urlString.substringBefore('?').substringBefore('#')
            val schemeEnd = withoutQuery.indexOf("://")
            if (schemeEnd >= 0) {
                val pathStart = withoutQuery.indexOf('/', schemeEnd + 3)
                if (pathStart >= 0) withoutQuery.substring(pathStart) else "/"
            } else {
                "<invalid-url>"
            }
        }
    }

    internal fun isAllowedUrl(urlString: String, allowCleartext: Boolean): Boolean {
        val parsed = try {
            URI(urlString.trim())
        } catch (_: Exception) {
            return false
        }
        val scheme = parsed.scheme?.lowercase(Locale.ROOT).orEmpty()
        val host = parsed.host?.trim().orEmpty()
        if (host.isEmpty()) return false
        return when (scheme) {
            "https" -> true
            "http" -> allowCleartext
            else -> false
        }
    }

    internal fun readBoundedUtf8(input: InputStream, maxBytes: Int): String? {
        if (maxBytes <= 0) return null
        val output = ByteArrayOutputStream()
        val buffer = ByteArray(8192)
        var total = 0
        while (true) {
            val read = input.read(buffer)
            if (read < 0) break
            total += read
            if (total > maxBytes) {
                return null
            }
            output.write(buffer, 0, read)
        }
        return output.toString(Charsets.UTF_8.name())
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
        return parseBlacklistPageResult(json)
            ?: CallerIdParsedPage(emptyList(), hasNext = false, currentPage = 0)
    }

    fun parseWhitelistPage(json: String): CallerIdParsedPage<CallerIdMatch.Whitelist> {
        return parseWhitelistPageResult(json)
            ?: CallerIdParsedPage(emptyList(), hasNext = false, currentPage = 0)
    }

    internal fun parseBlacklistPageResult(json: String): CallerIdParsedPage<CallerIdMatch.Blacklist>? {
        val root = try {
            JSONObject(json)
        } catch (_: Exception) {
            return null
        }
        if (root.has("isSuccess") && !root.optBoolean("isSuccess", true)) {
            return null
        }
        val pageObj = root.optJSONObject("data") ?: return null
        val array = pageObj.optJSONArray("data") ?: return null
        val hasNext = pageObj.optBoolean("hasNext", false)
        val currentPage = pageObj.optInt("currentPage", 0)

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

    internal fun parseWhitelistPageResult(json: String): CallerIdParsedPage<CallerIdMatch.Whitelist>? {
        val root = try {
            JSONObject(json)
        } catch (_: Exception) {
            return null
        }
        if (root.has("isSuccess") && !root.optBoolean("isSuccess", true)) {
            return null
        }
        val pageObj = root.optJSONObject("data") ?: return null
        val array = pageObj.optJSONArray("data") ?: return null
        val hasNext = pageObj.optBoolean("hasNext", false)
        val currentPage = pageObj.optInt("currentPage", 0)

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
        allowCleartext: Boolean = false,
    ): CallerIdDirectorySnapshot? = fetchDirectoryInternal(
        apiBaseUrl = apiBaseUrl,
        maxPages = maxPages,
        syncedAtMs = System.currentTimeMillis(),
        allowCleartext = allowCleartext,
        httpGet = { url, timeoutMs ->
            executeGet(
                urlString = url,
                timeoutMs = timeoutMs,
                maxBytes = MAX_SYNC_RESPONSE_BYTES,
                allowCleartext = allowCleartext,
            )
        },
    )

    internal fun fetchDirectoryInternal(
        apiBaseUrl: String,
        maxPages: Int = 5,
        syncedAtMs: Long = System.currentTimeMillis(),
        allowCleartext: Boolean = true,
        httpGet: (String, Int) -> String? = { url, timeoutMs ->
            executeGet(
                urlString = url,
                timeoutMs = timeoutMs,
                maxBytes = MAX_SYNC_RESPONSE_BYTES,
                allowCleartext = allowCleartext,
            )
        },
    ): CallerIdDirectorySnapshot? {
        if (apiBaseUrl.isBlank()) return null
        val boundedPages = maxPages.coerceAtLeast(1)

        val blacklistMap = LinkedHashMap<String, CallerIdMatch.Blacklist>()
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
            if (!isAllowedUrl(url, allowCleartext)) {
                logWarn("SYNC_DISALLOWED_URL path=${sanitizeUrlForLog(url)}")
                return null
            }
            val body = httpGet(url, SYNC_TIMEOUT_MS) ?: return null
            if (exceedsByteLimit(body, MAX_SYNC_RESPONSE_BYTES)) {
                logWarn("SYNC_BODY_LIMIT_EXCEEDED path=${sanitizeUrlForLog(url)}")
                return null
            }
            val parsed = parseBlacklistPageResult(body) ?: return null
            for (item in parsed.items) {
                blacklistMap.putIfAbsent(item.canonicalNumber, item)
            }
            if (!parsed.hasNext) break
        }

        val whitelistMap = LinkedHashMap<String, CallerIdMatch.Whitelist>()
        for (page in 0 until boundedPages) {
            val url = resolveResourceUrl(
                apiBaseUrl = apiBaseUrl,
                resourcePath = "/resources/whitelist",
                queryParams = linkedMapOf(
                    "page" to page.toString(),
                    "size" to SYNC_PAGE_SIZE.toString(),
                ),
            )
            if (!isAllowedUrl(url, allowCleartext)) {
                logWarn("SYNC_DISALLOWED_URL path=${sanitizeUrlForLog(url)}")
                return null
            }
            val body = httpGet(url, SYNC_TIMEOUT_MS) ?: return null
            if (exceedsByteLimit(body, MAX_SYNC_RESPONSE_BYTES)) {
                logWarn("SYNC_BODY_LIMIT_EXCEEDED path=${sanitizeUrlForLog(url)}")
                return null
            }
            val parsed = parseWhitelistPageResult(body) ?: return null
            for (item in parsed.items) {
                whitelistMap.putIfAbsent(item.canonicalNumber, item)
            }
            if (!parsed.hasNext) break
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
        allowCleartext: Boolean = false,
    ): CallerIdMatch? = when (
        val outcome = lookupOnlineWithOutcome(
            apiBaseUrl = apiBaseUrl,
            rawNumber = rawNumber,
            timeoutMs = timeoutMs,
            allowCleartext = allowCleartext,
        )
    ) {
        is OnlineLookupOutcome.Matched -> outcome.match
        OnlineLookupOutcome.NotFound, OnlineLookupOutcome.Failed -> null
    }

    fun lookupOnlineWithOutcome(
        apiBaseUrl: String,
        rawNumber: String,
        timeoutMs: Int = DEFAULT_LOOKUP_TIMEOUT_MS,
        allowCleartext: Boolean = false,
    ): OnlineLookupOutcome = lookupOnlineWithOutcomeInternal(
        apiBaseUrl = apiBaseUrl,
        rawNumber = rawNumber,
        timeoutMs = timeoutMs,
        allowCleartext = allowCleartext,
        httpGet = { url, t ->
            executeGet(
                urlString = url,
                timeoutMs = t,
                maxBytes = MAX_LOOKUP_RESPONSE_BYTES,
                allowCleartext = allowCleartext,
            )
        },
    )

    internal fun lookupOnlineInternal(
        apiBaseUrl: String,
        rawNumber: String,
        timeoutMs: Int = DEFAULT_LOOKUP_TIMEOUT_MS,
        allowCleartext: Boolean = true,
        httpGet: (String, Int) -> String? = { url, t ->
            executeGet(
                urlString = url,
                timeoutMs = t,
                maxBytes = MAX_LOOKUP_RESPONSE_BYTES,
                allowCleartext = allowCleartext,
            )
        },
    ): CallerIdMatch? = when (
        val outcome = lookupOnlineWithOutcomeInternal(
            apiBaseUrl = apiBaseUrl,
            rawNumber = rawNumber,
            timeoutMs = timeoutMs,
            allowCleartext = allowCleartext,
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
        allowCleartext: Boolean = true,
        httpGet: (String, Int) -> String? = { url, t ->
            executeGet(
                urlString = url,
                timeoutMs = t,
                maxBytes = MAX_LOOKUP_RESPONSE_BYTES,
                allowCleartext = allowCleartext,
            )
        },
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
        if (!isAllowedUrl(blacklistUrl, allowCleartext) || !isAllowedUrl(whitelistUrl, allowCleartext)) {
            logWarn("LOOKUP_DISALLOWED_URL path=${sanitizeUrlForLog(blacklistUrl)}")
            return OnlineLookupOutcome.Failed
        }

        val blacklistFuture = lookupPool.submit(
            Callable<PageFetchResult<CallerIdMatch.Blacklist>> {
                val body = httpGet(blacklistUrl, effectiveTimeoutMs)
                    ?: return@Callable PageFetchResult(ok = false, items = emptyList(), hasNext = false)
                if (exceedsByteLimit(body, MAX_LOOKUP_RESPONSE_BYTES)) {
                    logWarn("LOOKUP_BODY_LIMIT_EXCEEDED path=${sanitizeUrlForLog(blacklistUrl)}")
                    return@Callable PageFetchResult(ok = false, items = emptyList(), hasNext = false)
                }
                val parsed = parseBlacklistPageResult(body)
                    ?: return@Callable PageFetchResult(ok = false, items = emptyList(), hasNext = false)
                PageFetchResult(ok = true, items = parsed.items, hasNext = parsed.hasNext)
            },
        )
        val whitelistFuture = lookupPool.submit(
            Callable<PageFetchResult<CallerIdMatch.Whitelist>> {
                val body = httpGet(whitelistUrl, effectiveTimeoutMs)
                    ?: return@Callable PageFetchResult(ok = false, items = emptyList(), hasNext = false)
                if (exceedsByteLimit(body, MAX_LOOKUP_RESPONSE_BYTES)) {
                    logWarn("LOOKUP_BODY_LIMIT_EXCEEDED path=${sanitizeUrlForLog(whitelistUrl)}")
                    return@Callable PageFetchResult(ok = false, items = emptyList(), hasNext = false)
                }
                val parsed = parseWhitelistPageResult(body)
                    ?: return@Callable PageFetchResult(ok = false, items = emptyList(), hasNext = false)
                PageFetchResult(ok = true, items = parsed.items, hasNext = parsed.hasNext)
            },
        )

        val waitBudgetMs = effectiveTimeoutMs.toLong() + 300L
        val deadlineNs = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(waitBudgetMs)

        val blacklistRemainingNs = (deadlineNs - System.nanoTime()).coerceAtLeast(1L)
        val blacklistResult = try {
            blacklistFuture.get(blacklistRemainingNs, TimeUnit.NANOSECONDS)
        } catch (error: InterruptedException) {
            Thread.currentThread().interrupt()
            blacklistFuture.cancel(true)
            whitelistFuture.cancel(true)
            return OnlineLookupOutcome.Failed
        } catch (_: Exception) {
            blacklistFuture.cancel(true)
            PageFetchResult(ok = false, items = emptyList(), hasNext = false)
        }

        val blacklistExact = selectExactMatch(
            canonicalNumber = canonical,
            blacklistCandidates = blacklistResult.items,
            whitelistCandidates = emptyList(),
        )
        if (blacklistExact != null) {
            whitelistFuture.cancel(true)
            return OnlineLookupOutcome.Matched(blacklistExact)
        }

        val whitelistRemainingNs = (deadlineNs - System.nanoTime()).coerceAtLeast(1L)
        val whitelistResult = try {
            whitelistFuture.get(whitelistRemainingNs, TimeUnit.NANOSECONDS)
        } catch (error: InterruptedException) {
            Thread.currentThread().interrupt()
            whitelistFuture.cancel(true)
            return OnlineLookupOutcome.Failed
        } catch (_: Exception) {
            whitelistFuture.cancel(true)
            PageFetchResult(ok = false, items = emptyList(), hasNext = false)
        }

        val whitelistExact = selectExactMatch(
            canonicalNumber = canonical,
            blacklistCandidates = emptyList(),
            whitelistCandidates = whitelistResult.items,
        )
        if (whitelistExact != null) {
            return OnlineLookupOutcome.Matched(whitelistExact)
        }

        return if (
            blacklistResult.ok &&
            whitelistResult.ok &&
            !blacklistResult.hasNext &&
            !whitelistResult.hasNext
        ) {
            OnlineLookupOutcome.NotFound
        } else {
            OnlineLookupOutcome.Failed
        }
    }

    internal fun executeGet(
        urlString: String,
        timeoutMs: Int,
        maxBytes: Int = MAX_LOOKUP_RESPONSE_BYTES,
        allowCleartext: Boolean = true,
    ): String? {
        val safePath = sanitizeUrlForLog(urlString)
        if (!isAllowedUrl(urlString, allowCleartext)) {
            logWarn("HTTP_DISALLOWED_URL path=$safePath")
            return null
        }
        val effectiveTimeoutMs = timeoutMs.coerceAtLeast(200)
        val connection = try {
            (URL(urlString).openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                instanceFollowRedirects = false
                connectTimeout = minOf(effectiveTimeoutMs, MAX_CONNECT_TIMEOUT_MS)
                readTimeout = effectiveTimeoutMs
                setRequestProperty("Accept", "application/json")
                setRequestProperty("ngrok-skip-browser-warning", "true")
            }
        } catch (error: Exception) {
            logWarn("HTTP_OPEN_FAILED path=$safePath err=${error.message}")
            return null
        }
        return try {
            val code = connection.responseCode
            if (code !in 200..299) {
                logWarn("HTTP_STATUS_$code path=$safePath")
                return null
            }
            val declaredLength = connection.contentLengthLong
            if (declaredLength > maxBytes.toLong()) {
                logWarn("HTTP_BODY_TOO_LARGE path=$safePath bytes=$declaredLength")
                return null
            }
            connection.inputStream.use { stream ->
                readBoundedUtf8(stream, maxBytes)
            }.also { body ->
                if (body == null) {
                    logWarn("HTTP_BODY_LIMIT_EXCEEDED path=$safePath limit=$maxBytes")
                }
            }
        } catch (error: Exception) {
            logWarn("HTTP_GET_FAILED path=$safePath err=${error.message}")
            null
        } finally {
            connection.disconnect()
        }
    }

    private fun logWarn(message: String) {
        try {
            Log.w(TAG, message)
        } catch (_: RuntimeException) {
        }
    }

    private fun exceedsByteLimit(body: String, maxBytes: Int): Boolean {
        if (body.length > maxBytes) return true
        if (body.length * 3 <= maxBytes) return false
        return body.toByteArray(Charsets.UTF_8).size > maxBytes
    }

    private fun JSONObject.optNonNullString(key: String, fallback: String = ""): String {
        return if (!has(key) || isNull(key)) fallback else optString(key, fallback)
    }

    private fun JSONObject.optNonNullLong(key: String, fallback: Long = 0L): Long {
        return if (!has(key) || isNull(key)) fallback else optLong(key, fallback)
    }
}
