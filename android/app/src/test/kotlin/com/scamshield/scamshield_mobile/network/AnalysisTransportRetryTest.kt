package com.scamshield.scamshield_mobile.network

import com.scamshield.scamshield_mobile.voip.AnalyzedCallRecord
import com.scamshield.scamshield_mobile.voip.PostCallAnalysisClient
import com.sun.net.httpserver.HttpServer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.BufferedInputStream
import java.io.ByteArrayInputStream
import java.io.FileNotFoundException
import java.io.IOException
import java.io.InputStream
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.SocketException
import java.net.SocketTimeoutException
import java.net.UnknownHostException
import java.util.Locale
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicInteger

class AnalysisTransportRetryTest {
    private fun sampleRecord(clientRecordingId: String = "stable-client-uuid-1234"): AnalyzedCallRecord {
        return AnalyzedCallRecord(
            id = "rec-transport-1",
            clientRecordingId = clientRecordingId,
            callNumber = "0947979716",
            direction = AnalyzedCallRecord.DIRECTION_INCOMING,
            answeredAtMs = 1_700_000_000_000L,
            endedAtMs = 1_700_000_015_000L,
            durationSec = 15L,
            filename = "call_test.m4a",
            audioUri = "content://media/test",
            status = AnalyzedCallRecord.STATUS_ANALYZING,
        )
    }

    private data class RawHttpRequest(
        val headers: Map<String, String>,
        val body: String,
    )

    private fun readRawHttpRequest(input: InputStream): RawHttpRequest {
        val buffered = BufferedInputStream(input)
        val headerBytes = ArrayList<Byte>(512)
        var matched = 0
        while (true) {
            val b = buffered.read()
            if (b < 0) break
            headerBytes.add(b.toByte())
            matched = when {
                matched == 0 && b == '\r'.code -> 1
                matched == 1 && b == '\n'.code -> 2
                matched == 2 && b == '\r'.code -> 3
                matched == 3 && b == '\n'.code -> 4
                b == '\r'.code -> 1
                else -> 0
            }
            if (matched == 4) break
        }
        val headerText = String(headerBytes.toByteArray(), Charsets.ISO_8859_1)
        val lines = headerText.split("\r\n").filter { it.isNotEmpty() }
        val headers = LinkedHashMap<String, String>()
        for (line in lines.drop(1)) {
            val sep = line.indexOf(':')
            if (sep > 0) {
                headers[line.substring(0, sep).trim().lowercase(Locale.ROOT)] =
                    line.substring(sep + 1).trim()
            }
        }
        val contentLength = headers["content-length"]?.toIntOrNull() ?: 0
        val bodyBytes = ByteArray(contentLength)
        var readTotal = 0
        while (readTotal < contentLength) {
            val read = buffered.read(bodyBytes, readTotal, contentLength - readTotal)
            if (read < 0) break
            readTotal += read
        }
        return RawHttpRequest(
            headers = headers,
            body = String(bodyBytes, 0, readTotal, Charsets.UTF_8),
        )
    }

    @Test
    fun retriesOnceAfterTcpDropAndSucceedsWithSameClientRecordingIdAndConnectionClose() {
        val audioBytes = "fake-audio-payload-bytes".toByteArray(Charsets.UTF_8)
        val capturedRequests = CopyOnWriteArrayList<RawHttpRequest>()
        val acceptedCount = AtomicInteger(0)

        ServerSocket(0, 50, InetAddress.getByName("127.0.0.1")).use { server ->
            server.soTimeout = 5_000
            val worker = Thread {
                for (index in 0 until 2) {
                    val socket = server.accept()
                    socket.soTimeout = 5_000
                    val attempt = acceptedCount.incrementAndGet()
                    socket.use { conn ->
                        capturedRequests.add(readRawHttpRequest(conn.getInputStream()))
                        if (attempt == 1) {
                            return@use
                        }
                        val json = """{"isSuccess":true,"data":{"recordingId":"srv-tcp-recovered","verdict":"LOW_RISK"}}"""
                        val jsonBytes = json.toByteArray(Charsets.UTF_8)
                        val response = buildString {
                            append("HTTP/1.1 200 OK\r\n")
                            append("Content-Type: application/json\r\n")
                            append("Content-Length: ${jsonBytes.size}\r\n")
                            append("Connection: close\r\n\r\n")
                        }
                        conn.getOutputStream().write(response.toByteArray(Charsets.ISO_8859_1))
                        conn.getOutputStream().write(jsonBytes)
                        conn.getOutputStream().flush()
                    }
                }
            }.apply {
                isDaemon = true
                start()
            }

            val record = sampleRecord("client-id-tcp-001")
            val scheduledRetries = ArrayList<Pair<Int, AnalysisFailureKind>>()
            val response = AnalysisTransportRetry.executeWithSingleRetry(
                retryDelayMs = 0L,
                onRetryScheduled = { nextAttempt, classified, _ ->
                    scheduledRetries.add(nextAttempt to classified.kind)
                },
            ) { attemptIndex ->
                PostCallAnalysisClient.uploadMultipartStream(
                    endpointUrl = "http://127.0.0.1:${server.localPort}/api/audio/recordings/analyze",
                    accessToken = "jwt-token",
                    record = record,
                    existingTranscript = null,
                    audioSize = audioBytes.size.toLong(),
                    attemptIndex = attemptIndex,
                    openAudioStream = { ByteArrayInputStream(audioBytes) },
                    connectTimeoutMs = 3_000,
                    readTimeoutMs = 3_000,
                )
            }

            worker.join(5_000)
            assertEquals(2, acceptedCount.get())
            assertEquals(listOf(1 to AnalysisFailureKind.NETWORK), scheduledRetries)
            assertEquals("srv-tcp-recovered", response.getJSONObject("data").getString("recordingId"))
            assertEquals(2, capturedRequests.size)
            assertTrue(capturedRequests[0].body.contains("client-id-tcp-001"))
            assertTrue(capturedRequests[1].body.contains("client-id-tcp-001"))
            assertEquals("close", capturedRequests[1].headers["connection"]?.lowercase(Locale.ROOT))
        }
    }

    @Test
    fun retriesOnceAfterEmptyHttp502GatewayDropAndSucceedsOnSecondAttempt() {
        val audioBytes = "fake-audio-502-payload".toByteArray(Charsets.UTF_8)
        val requestCount = AtomicInteger(0)
        val bodies = CopyOnWriteArrayList<String>()
        val connectionHeaders = CopyOnWriteArrayList<String>()

        val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        server.createContext("/api/audio/recordings/analyze") { exchange ->
            val bodyText = exchange.requestBody.readBytes().toString(Charsets.UTF_8)
            bodies.add(bodyText)
            connectionHeaders.add(exchange.requestHeaders.getFirst("Connection").orEmpty())
            val attempt = requestCount.incrementAndGet()
            if (attempt == 1) {
                exchange.sendResponseHeaders(502, -1)
                exchange.close()
            } else {
                val payload = """{"isSuccess":true,"data":{"recordingId":"srv-502-ok","verdict":"SCAM_RISK"}}"""
                    .toByteArray(Charsets.UTF_8)
                exchange.responseHeaders.add("Content-Type", "application/json")
                exchange.sendResponseHeaders(200, payload.size.toLong())
                exchange.responseBody.use { it.write(payload) }
            }
        }
        server.start()
        try {
            val record = sampleRecord("client-id-502-002")
            val scheduledRetries = ArrayList<Pair<Int, AnalysisFailureKind>>()
            val response = AnalysisTransportRetry.executeWithSingleRetry(
                retryDelayMs = 0L,
                onRetryScheduled = { nextAttempt, classified, _ ->
                    scheduledRetries.add(nextAttempt to classified.kind)
                },
            ) { attemptIndex ->
                PostCallAnalysisClient.uploadMultipartStream(
                    endpointUrl = "http://127.0.0.1:${server.address.port}/api/audio/recordings/analyze",
                    accessToken = "jwt-token",
                    record = record,
                    existingTranscript = null,
                    audioSize = audioBytes.size.toLong(),
                    attemptIndex = attemptIndex,
                    openAudioStream = { ByteArrayInputStream(audioBytes) },
                    connectTimeoutMs = 3_000,
                    readTimeoutMs = 3_000,
                )
            }

            assertEquals(2, requestCount.get())
            assertEquals(listOf(1 to AnalysisFailureKind.NETWORK), scheduledRetries)
            assertEquals("srv-502-ok", response.getJSONObject("data").getString("recordingId"))
            assertTrue(bodies[0].contains("client-id-502-002"))
            assertTrue(bodies[1].contains("client-id-502-002"))
            assertEquals("close", connectionHeaders[1].lowercase(Locale.ROOT))
        } finally {
            server.stop(0)
        }
    }

    @Test
    fun failsAsNetworkErrorAfterBothTcpDropsWithoutLeakingTechnicalDetails() {
        val audioBytes = "fake-audio-double-drop".toByteArray(Charsets.UTF_8)
        val acceptedCount = AtomicInteger(0)
        val clientAttempts = AtomicInteger(0)

        ServerSocket(0, 50, InetAddress.getByName("127.0.0.1")).use { server ->
            server.soTimeout = 5_000
            val worker = Thread {
                for (index in 0 until 2) {
                    try {
                        val socket = server.accept()
                        socket.soTimeout = 5_000
                        acceptedCount.incrementAndGet()
                        socket.use { conn ->
                            readRawHttpRequest(conn.getInputStream())
                        }
                    } catch (_: IOException) {
                        break
                    }
                }
            }.apply {
                isDaemon = true
                start()
            }

            try {
                AnalysisTransportRetry.executeWithSingleRetry(retryDelayMs = 0L) { attemptIndex ->
                    clientAttempts.incrementAndGet()
                    PostCallAnalysisClient.uploadMultipartStream(
                        endpointUrl = "http://127.0.0.1:${server.localPort}/api/audio/recordings/analyze",
                        accessToken = "jwt-token",
                        record = sampleRecord("client-id-double-drop"),
                        existingTranscript = null,
                        audioSize = audioBytes.size.toLong(),
                        attemptIndex = attemptIndex,
                        openAudioStream = { ByteArrayInputStream(audioBytes) },
                        connectTimeoutMs = 3_000,
                        readTimeoutMs = 3_000,
                    )
                }
                fail("Expected ClassifiedAnalysisException after two TCP drops")
            } catch (error: ClassifiedAnalysisException) {
                worker.join(5_000)
                assertEquals(2, clientAttempts.get())
                assertEquals(2, acceptedCount.get())
                assertTrue(
                    "Expected SocketException or EOFException, got ${error.cause}",
                    error.cause is SocketException || error.cause is java.io.EOFException,
                )
                assertEquals(AnalysisFailureKind.NETWORK, error.classified.kind)
                assertTrue(error.classified.retryable)
                val lower = error.classified.userMessage.lowercase(Locale.ROOT)
                assertFalse(lower.contains("127.0.0.1"))
                assertFalse(lower.contains("socket"))
                assertFalse(lower.contains("exception"))
                assertFalse(lower.contains("eof"))
            }
        }
    }

    @Test
    fun failsAsNetworkErrorAfterTwoUnknownHostErrorsAndNeverLeaksHostname() {
        var attempts = 0
        try {
            AnalysisTransportRetry.executeWithSingleRetry(retryDelayMs = 0L) {
                attempts += 1
                throw UnknownHostException(
                    """Unable to resolve host "scamshieldapp-production.up.railway.app": No address associated with hostname""",
                )
            }
            fail("Expected ClassifiedAnalysisException after two DNS failures")
        } catch (error: ClassifiedAnalysisException) {
            assertEquals(2, attempts)
            assertEquals(AnalysisFailureKind.NETWORK, error.classified.kind)
            assertTrue(error.classified.retryable)
            val lower = error.classified.userMessage.lowercase(Locale.ROOT)
            assertFalse(lower.contains("scamshieldapp"))
            assertFalse(lower.contains("railway"))
            assertFalse(lower.contains("hostname"))
            assertFalse(lower.contains("unknownhostexception"))
            assertFalse(lower.contains("unable to resolve"))
        }
    }

    @Test
    fun retriesOnceOnBackendJson502AndClassifiesFinalFailureAsAnalysis() {
        val audioBytes = "fake-audio-backend-502".toByteArray(Charsets.UTF_8)
        val requestCount = AtomicInteger(0)
        val connectionHeaders = CopyOnWriteArrayList<String>()

        val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        server.createContext("/api/audio/recordings/analyze") { exchange ->
            exchange.requestBody.readBytes()
            connectionHeaders.add(exchange.requestHeaders.getFirst("Connection").orEmpty())
            requestCount.incrementAndGet()
            val payload = """{"isSuccess":false,"message":"AI upstream failed at scamshieldapp-production.up.railway.app"}"""
                .toByteArray(Charsets.UTF_8)
            exchange.responseHeaders.add("Content-Type", "application/json")
            exchange.sendResponseHeaders(502, payload.size.toLong())
            exchange.responseBody.use { it.write(payload) }
        }
        server.start()
        try {
            try {
                AnalysisTransportRetry.executeWithSingleRetry(retryDelayMs = 0L) { attemptIndex ->
                    PostCallAnalysisClient.uploadMultipartStream(
                        endpointUrl = "http://127.0.0.1:${server.address.port}/api/audio/recordings/analyze",
                        accessToken = "jwt-token",
                        record = sampleRecord("client-id-backend-502"),
                        existingTranscript = null,
                        audioSize = audioBytes.size.toLong(),
                        attemptIndex = attemptIndex,
                        openAudioStream = { ByteArrayInputStream(audioBytes) },
                        connectTimeoutMs = 3_000,
                        readTimeoutMs = 3_000,
                    )
                }
                fail("Expected ClassifiedAnalysisException on persistent backend JSON 502")
            } catch (error: ClassifiedAnalysisException) {
                assertEquals(2, requestCount.get())
                assertEquals("close", connectionHeaders[1].lowercase(Locale.ROOT))
                assertEquals(AnalysisFailureKind.ANALYSIS, error.classified.kind)
                assertTrue(error.classified.retryable)
                val lower = error.classified.userMessage.lowercase(Locale.ROOT)
                assertFalse(lower.contains("scamshieldapp"))
                assertFalse(lower.contains("railway"))
                assertFalse(lower.contains("exception"))
                assertFalse(lower.contains("502"))
            }
        } finally {
            server.stop(0)
        }
    }

    @Test
    fun doesNotRetryNonRetryableHttpErrorsAndClassifiesAsAnalysis() {
        val audioBytes = "fake-audio-non-retry".toByteArray(Charsets.UTF_8)
        val counts = HashMap<String, AtomicInteger>()

        val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        val routes = listOf(
            "/401" to (401 to """{"isSuccess":false,"message":"Unauthorized"}"""),
            "/413" to (413 to """{"isSuccess":false,"message":"Payload too large"}"""),
            "/500" to (500 to """{"isSuccess":false,"message":"NullPointerException in controller"}"""),
            "/400-clean" to (400 to """{"isSuccess":false,"message":"Định dạng âm thanh không được hỗ trợ."}"""),
            "/400-leaky" to (400 to """{"isSuccess":false,"message":"Invalid JSON for https://scamshieldapp-production.up.railway.app"}"""),
        )
        for ((path, spec) in routes) {
            counts[path] = AtomicInteger(0)
            server.createContext(path) { exchange ->
                exchange.requestBody.readBytes()
                counts[path]!!.incrementAndGet()
                val payload = spec.second.toByteArray(Charsets.UTF_8)
                exchange.responseHeaders.add("Content-Type", "application/json")
                exchange.sendResponseHeaders(spec.first, payload.size.toLong())
                exchange.responseBody.use { it.write(payload) }
            }
        }
        server.start()
        try {
            for ((path, _) in routes) {
                try {
                    AnalysisTransportRetry.executeWithSingleRetry(retryDelayMs = 0L) { attemptIndex ->
                        PostCallAnalysisClient.uploadMultipartStream(
                            endpointUrl = "http://127.0.0.1:${server.address.port}$path",
                            accessToken = "jwt-token",
                            record = sampleRecord(),
                            existingTranscript = null,
                            audioSize = audioBytes.size.toLong(),
                            attemptIndex = attemptIndex,
                            openAudioStream = { ByteArrayInputStream(audioBytes) },
                            connectTimeoutMs = 3_000,
                            readTimeoutMs = 3_000,
                        )
                    }
                    fail("Expected failure for $path")
                } catch (error: ClassifiedAnalysisException) {
                    assertEquals("Expected single attempt for $path", 1, counts[path]!!.get())
                    assertEquals(AnalysisFailureKind.ANALYSIS, error.classified.kind)
                    assertFalse(error.classified.retryable)
                    when (path) {
                        "/401" -> assertEquals(
                            "Phiên đăng nhập đã hết hạn. Vui lòng đăng nhập lại.",
                            error.classified.userMessage,
                        )
                        "/413" -> assertEquals(
                            "File ghi âm vượt quá dung lượng cho phép để phân tích.",
                            error.classified.userMessage,
                        )
                        "/500" -> {
                            assertEquals(
                                "Máy chủ gặp lỗi trong quá trình phân tích AI. Vui lòng thử lại sau.",
                                error.classified.userMessage,
                            )
                            assertFalse(error.classified.userMessage.contains("NullPointerException"))
                        }
                        "/400-clean" -> assertEquals(
                            "Định dạng âm thanh không được hỗ trợ.",
                            error.classified.userMessage,
                        )
                        "/400-leaky" -> {
                            assertEquals(
                                "Dữ liệu không hợp lệ hoặc không thể phân tích.",
                                error.classified.userMessage,
                            )
                            assertFalse(error.classified.userMessage.contains("railway"))
                        }
                    }
                }
            }
        } finally {
            server.stop(0)
        }
    }

    @Test
    fun localAudioReadFailureClassifiesAsNonRetryableAnalysisError() {
        val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        server.createContext("/api/audio/recordings/analyze") { exchange ->
            exchange.requestBody.readBytes()
            exchange.sendResponseHeaders(200, 2)
            exchange.responseBody.use { it.write("{}".toByteArray(Charsets.UTF_8)) }
        }
        server.start()
        try {
            var openAttempts = 0
            try {
                AnalysisTransportRetry.executeWithSingleRetry(retryDelayMs = 0L) { attemptIndex ->
                    openAttempts += 1
                    PostCallAnalysisClient.uploadMultipartStream(
                        endpointUrl = "http://127.0.0.1:${server.address.port}/api/audio/recordings/analyze",
                        accessToken = "jwt-token",
                        record = sampleRecord(),
                        existingTranscript = null,
                        audioSize = 128L,
                        attemptIndex = attemptIndex,
                        openAudioStream = { throw FileNotFoundException("/storage/emulated/0/missing.m4a") },
                        connectTimeoutMs = 3_000,
                        readTimeoutMs = 3_000,
                    )
                }
                fail("Expected LocalAudioAccessException on missing local file")
            } catch (error: ClassifiedAnalysisException) {
                assertEquals(1, openAttempts)
                assertEquals(AnalysisFailureKind.ANALYSIS, error.classified.kind)
                assertFalse(error.classified.retryable)
                assertTrue(error.cause is LocalAudioAccessException)
                assertEquals("Không đọc được file ghi âm gốc trên máy.", error.classified.userMessage)
            }

            var readAttempts = 0
            try {
                AnalysisTransportRetry.executeWithSingleRetry(retryDelayMs = 0L) { attemptIndex ->
                    readAttempts += 1
                    PostCallAnalysisClient.uploadMultipartStream(
                        endpointUrl = "http://127.0.0.1:${server.address.port}/api/audio/recordings/analyze",
                        accessToken = "jwt-token",
                        record = sampleRecord(),
                        existingTranscript = null,
                        audioSize = 128L,
                        attemptIndex = attemptIndex,
                        openAudioStream = {
                            object : InputStream() {
                                override fun read(): Int = throw IOException("Local storage read failure")
                                override fun read(b: ByteArray, off: Int, len: Int): Int {
                                    throw IOException("Local storage read failure")
                                }
                            }
                        },
                        connectTimeoutMs = 3_000,
                        readTimeoutMs = 3_000,
                    )
                }
                fail("Expected LocalAudioAccessException on mid-stream local read IOException")
            } catch (error: ClassifiedAnalysisException) {
                assertEquals(1, readAttempts)
                assertEquals(AnalysisFailureKind.ANALYSIS, error.classified.kind)
                assertFalse(error.classified.retryable)
                assertTrue(error.cause is LocalAudioAccessException)
                assertEquals("Không đọc được file ghi âm gốc trên máy.", error.classified.userMessage)
            }
        } finally {
            server.stop(0)
        }
    }

    @Test
    fun abortsBeforeAttemptTwoWhenShouldContinueIsFalse() {
        var attemptsImmediate = 0
        var retryCallbacksImmediate = 0
        var sleepsImmediate = 0
        try {
            AnalysisTransportRetry.executeWithSingleRetry(
                retryDelayMs = 50L,
                shouldContinue = { false },
                onRetryScheduled = { _, _, _ -> retryCallbacksImmediate += 1 },
                sleep = { sleepsImmediate += 1 },
            ) {
                attemptsImmediate += 1
                throw SocketException("Connection reset")
            }
            fail("Expected AnalysisAttemptAbortedException")
        } catch (_: AnalysisAttemptAbortedException) {
            assertEquals(1, attemptsImmediate)
            assertEquals(0, retryCallbacksImmediate)
            assertEquals(0, sleepsImmediate)
        }

        var allowContinue = true
        var attemptsAfterSleep = 0
        var retryCallbacksAfterSleep = 0
        var sleepsAfterSleep = 0
        try {
            AnalysisTransportRetry.executeWithSingleRetry(
                retryDelayMs = 50L,
                shouldContinue = { allowContinue },
                onRetryScheduled = { _, _, _ -> retryCallbacksAfterSleep += 1 },
                sleep = {
                    sleepsAfterSleep += 1
                    allowContinue = false
                },
            ) {
                attemptsAfterSleep += 1
                throw SocketTimeoutException("Read timed out")
            }
            fail("Expected AnalysisAttemptAbortedException after sleep")
        } catch (_: AnalysisAttemptAbortedException) {
            assertEquals(1, attemptsAfterSleep)
            assertEquals(1, retryCallbacksAfterSleep)
            assertEquals(1, sleepsAfterSleep)
        }
    }

    @Test
    fun interruptedExceptionIsNeverRetriedAndRestoresThreadInterruptFlag() {
        var attempts = 0
        try {
            AnalysisTransportRetry.executeWithSingleRetry(retryDelayMs = 0L) {
                attempts += 1
                throw InterruptedException("cancelled")
            }
            fail("Expected InterruptedException")
        } catch (_: InterruptedException) {
            assertEquals(1, attempts)
            assertTrue(Thread.currentThread().isInterrupted)
        } finally {
            Thread.interrupted()
        }
    }

    @Test
    fun parseBackendJsonErrorAndSanitizeUserMessageFilterLeaksWhilePreservingVietnamese() {
        assertEquals(true to "Lỗi định dạng", AnalysisTransportRetry.parseBackendJsonError("""{"isSuccess":false,"message":"Lỗi định dạng"}"""))
        assertEquals(true to "", AnalysisTransportRetry.parseBackendJsonError("""{"isSuccess":false,"message":null}"""))
        assertEquals(false to "", AnalysisTransportRetry.parseBackendJsonError("""{"isSuccess":true,"message":"ok"}"""))
        assertEquals(false to "", AnalysisTransportRetry.parseBackendJsonError("""{"status":"error","code":502,"message":"Application failed to respond"}"""))
        assertEquals(false to "", AnalysisTransportRetry.parseBackendJsonError("<html>502 Bad Gateway</html>"))
        assertEquals(false to "", AnalysisTransportRetry.parseBackendJsonError("   "))

        val fallback = "Dữ liệu không hợp lệ hoặc không thể phân tích."
        val leakyInputs = listOf(
            null,
            "   ",
            "https://scamshieldapp-production.up.railway.app/api",
            "http://10.0.2.2:8080/api",
            "Unable to resolve host \"scamshieldapp-production.up.railway.app\": No address associated with hostname",
            "Failed to connect to 127.0.0.1",
            "HTTP 502 Bad Gateway",
            "Unexpected EOF from server",
            "Broken pipe",
            "Connection reset by peer",
            "SSL handshake failed",
            "Malformed JSON payload",
            "Invalid multipart boundary",
            "demo.ngrok-free.dev",
            "api.scamshield.vn",
            "line 1\nline 2",
        )
        for (raw in leakyInputs) {
            assertEquals("Expected fallback for '$raw'", fallback, AnalysisTransportRetry.sanitizeUserMessage(raw, fallback))
        }

        val cleanVietnamese = "Nội dung ghi âm quá ngắn để phân tích."
        assertEquals(cleanVietnamese, AnalysisTransportRetry.sanitizeUserMessage(cleanVietnamese, fallback))
    }
}
