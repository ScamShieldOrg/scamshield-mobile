package com.scamshield.scamshield_mobile.network

import org.json.JSONException
import org.json.JSONObject
import java.io.IOException
import java.net.SocketTimeoutException
import java.util.Locale

enum class AnalysisFailureKind(val wireValue: String) {
    NETWORK("NETWORK"),
    ANALYSIS("ANALYSIS"),
}

data class ClassifiedAnalysisError(
    val kind: AnalysisFailureKind,
    val retryable: Boolean,
    val userMessage: String,
)

class ClassifiedAnalysisException(
    val classified: ClassifiedAnalysisError,
    cause: Throwable? = null,
) : IllegalStateException(classified.userMessage, cause)

class AnalysisHttpException(
    val statusCode: Int,
    val serverMessage: String = "",
    val isBackendJsonError: Boolean = false,
) : IllegalStateException(
    if (serverMessage.isNotBlank()) "HTTP $statusCode: $serverMessage" else "HTTP $statusCode",
)

class LocalAudioAccessException(
    val userMessage: String,
    cause: Throwable? = null,
) : IllegalStateException(userMessage, cause)

class AnalysisAttemptAbortedException : RuntimeException("Analysis attempt cancelled")

object AnalysisTransportRetry {
    const val MAX_AUTO_RETRIES = 1
    const val DEFAULT_RETRY_DELAY_MS = 1_500L

    private const val MAX_USER_MESSAGE_LENGTH = 240

    private val TECHNICAL_SUBSTRINGS = listOf(
        "http://",
        "https://",
        "unable to resolve host",
        "no address associated with hostname",
        "hostname",
        "failed to connect",
        "connection refused",
        "connection reset",
        "connection closed",
        "connection aborted",
        "software caused connection abort",
        "network is unreachable",
        "no route to host",
        "socket",
        "exception",
        "throwable",
        "timeout",
        "timed out",
        "ssl",
        "tls",
        "broken pipe",
        "json",
        "multipart",
        "unexpected end of stream",
        "unexpected end of file",
        "bad gateway",
        "service unavailable",
        "gateway timeout",
        "127.0.0.1",
        "10.0.2.2",
        "localhost",
        ".railway.app",
        ".ngrok",
        "<html",
        "<!doctype",
        "<body",
        "java.",
        "javax.",
        "kotlin.",
        "android.",
        "okhttp",
    )

    private val HTTP_STATUS_REGEX = Regex("""\bhttp\s+\d{3}\b""", RegexOption.IGNORE_CASE)
    private val EOF_WORD_REGEX = Regex("""\beof\b""", RegexOption.IGNORE_CASE)
    private val IPV4_REGEX = Regex("""\b(?:\d{1,3}\.){3}\d{1,3}\b""")
    private val HOST_DOMAIN_REGEX = Regex(
        """(?:^|[\s"'(/\\:@])[a-z0-9-]+(?:\.[a-z0-9-]+)*\.(?:railway\.app|ngrok(?:-free)?\.(?:app|dev|io)|com|vn|net|org|io|dev|app)\b""",
        RegexOption.IGNORE_CASE,
    )

    fun parseBackendJsonError(body: String): Pair<Boolean, String> {
        val trimmed = body.trimStart('\uFEFF').trim()
        if (trimmed.isEmpty() || !trimmed.startsWith("{")) {
            return false to ""
        }
        return try {
            val json = JSONObject(trimmed)
            val isExplicitFailure = json.has("isSuccess") &&
                !json.isNull("isSuccess") &&
                json.opt("isSuccess") == false
            if (!isExplicitFailure) {
                return false to ""
            }
            val message = if (json.has("message") && !json.isNull("message")) {
                json.optString("message", "").trim()
            } else {
                ""
            }
            true to message
        } catch (_: JSONException) {
            false to ""
        }
    }

    fun sanitizeUserMessage(raw: String?, fallback: String): String {
        val cleaned = raw?.trim().orEmpty()
        if (cleaned.isEmpty() || cleaned.length > MAX_USER_MESSAGE_LENGTH) {
            return fallback
        }
        if (cleaned.contains('\n') || cleaned.contains('\r')) {
            return fallback
        }
        val lower = cleaned.lowercase(Locale.ROOT)
        if (TECHNICAL_SUBSTRINGS.any { lower.contains(it) }) {
            return fallback
        }
        if (
            HTTP_STATUS_REGEX.containsMatchIn(cleaned) ||
            EOF_WORD_REGEX.containsMatchIn(cleaned) ||
            IPV4_REGEX.containsMatchIn(cleaned) ||
            HOST_DOMAIN_REGEX.containsMatchIn(cleaned)
        ) {
            return fallback
        }
        return cleaned
    }

    fun classify(error: Throwable, retried: Boolean = false): ClassifiedAnalysisError {
        val retrySuffix = if (retried) " sau khi đã tự động thử lại" else ""
        return when (error) {
            is ClassifiedAnalysisException -> error.classified
            is LocalAudioAccessException -> ClassifiedAnalysisError(
                kind = AnalysisFailureKind.ANALYSIS,
                retryable = false,
                userMessage = error.userMessage.ifBlank { "Không đọc được file ghi âm gốc trên máy." },
            )
            is AnalysisHttpException -> classifyHttpError(error, retrySuffix)
            is SocketTimeoutException -> ClassifiedAnalysisError(
                kind = AnalysisFailureKind.NETWORK,
                retryable = true,
                userMessage = "Kết nối tới máy chủ phân tích quá thời gian chờ$retrySuffix. Vui lòng kiểm tra mạng và thử lại.",
            )
            is IOException -> ClassifiedAnalysisError(
                kind = AnalysisFailureKind.NETWORK,
                retryable = true,
                userMessage = "Lỗi đường truyền tới máy chủ phân tích$retrySuffix. Vui lòng kiểm tra kết nối mạng và thử lại.",
            )
            is JSONException -> ClassifiedAnalysisError(
                kind = AnalysisFailureKind.ANALYSIS,
                retryable = false,
                userMessage = "Máy chủ trả về kết quả phân tích không hợp lệ. Vui lòng thử lại sau.",
            )
            is IllegalStateException -> ClassifiedAnalysisError(
                kind = AnalysisFailureKind.ANALYSIS,
                retryable = false,
                userMessage = sanitizeUserMessage(
                    error.message,
                    "Đã xảy ra lỗi trong quá trình phân tích AI. Vui lòng thử lại sau.",
                ),
            )
            else -> ClassifiedAnalysisError(
                kind = AnalysisFailureKind.ANALYSIS,
                retryable = false,
                userMessage = "Đã xảy ra lỗi trong quá trình phân tích AI. Vui lòng thử lại sau.",
            )
        }
    }

    private fun classifyHttpError(
        error: AnalysisHttpException,
        retrySuffix: String,
    ): ClassifiedAnalysisError {
        return when (error.statusCode) {
            401 -> ClassifiedAnalysisError(
                kind = AnalysisFailureKind.ANALYSIS,
                retryable = false,
                userMessage = "Phiên đăng nhập đã hết hạn. Vui lòng đăng nhập lại.",
            )
            403 -> ClassifiedAnalysisError(
                kind = AnalysisFailureKind.ANALYSIS,
                retryable = false,
                userMessage = "Tài khoản không có quyền thực hiện phân tích này.",
            )
            409 -> ClassifiedAnalysisError(
                kind = AnalysisFailureKind.ANALYSIS,
                retryable = false,
                userMessage = "Bản ghi âm đang được máy chủ xử lý. Vui lòng chờ giây lát rồi thử lại.",
            )
            413 -> ClassifiedAnalysisError(
                kind = AnalysisFailureKind.ANALYSIS,
                retryable = false,
                userMessage = "File ghi âm vượt quá dung lượng cho phép để phân tích.",
            )
            429 -> ClassifiedAnalysisError(
                kind = AnalysisFailureKind.ANALYSIS,
                retryable = false,
                userMessage = "Bạn đã hết lượt phân tích hôm nay. Vui lòng thử lại sau.",
            )
            408, 502, 503, 504 -> if (error.isBackendJsonError) {
                ClassifiedAnalysisError(
                    kind = AnalysisFailureKind.ANALYSIS,
                    retryable = true,
                    userMessage = "Không thể hoàn tất phân tích AI trên máy chủ$retrySuffix. Vui lòng thử lại sau.",
                )
            } else {
                ClassifiedAnalysisError(
                    kind = AnalysisFailureKind.NETWORK,
                    retryable = true,
                    userMessage = "Mất kết nối tới máy chủ phân tích$retrySuffix. Vui lòng kiểm tra mạng và thử lại.",
                )
            }
            in 500..599 -> ClassifiedAnalysisError(
                kind = AnalysisFailureKind.ANALYSIS,
                retryable = false,
                userMessage = "Máy chủ gặp lỗi trong quá trình phân tích AI. Vui lòng thử lại sau.",
            )
            in 400..499 -> ClassifiedAnalysisError(
                kind = AnalysisFailureKind.ANALYSIS,
                retryable = false,
                userMessage = sanitizeUserMessage(
                    error.serverMessage,
                    "Dữ liệu không hợp lệ hoặc không thể phân tích.",
                ),
            )
            else -> ClassifiedAnalysisError(
                kind = AnalysisFailureKind.ANALYSIS,
                retryable = false,
                userMessage = "Không thể hoàn tất phân tích AI. Vui lòng thử lại sau.",
            )
        }
    }

    fun <T> executeWithSingleRetry(
        maxRetries: Int = MAX_AUTO_RETRIES,
        retryDelayMs: Long = DEFAULT_RETRY_DELAY_MS,
        shouldContinue: () -> Boolean = { true },
        onRetryScheduled: (nextAttemptIndex: Int, classified: ClassifiedAnalysisError, cause: Throwable) -> Unit = { _, _, _ -> },
        sleep: (Long) -> Unit = { delayMs ->
            if (delayMs > 0L) {
                Thread.sleep(delayMs)
            }
        },
        action: (attemptIndex: Int) -> T,
    ): T {
        val retries = maxOf(0, maxRetries)
        var attemptIndex = 0
        while (true) {
            try {
                return action(attemptIndex)
            } catch (interrupted: InterruptedException) {
                Thread.currentThread().interrupt()
                throw interrupted
            } catch (aborted: AnalysisAttemptAbortedException) {
                throw aborted
            } catch (error: Exception) {
                val classified = classify(error, retried = attemptIndex > 0)
                if (!classified.retryable || attemptIndex >= retries) {
                    if (error is ClassifiedAnalysisException) {
                        throw error
                    }
                    throw ClassifiedAnalysisException(classified, error)
                }
                if (!shouldContinue()) {
                    throw AnalysisAttemptAbortedException()
                }
                val nextAttemptIndex = attemptIndex + 1
                onRetryScheduled(nextAttemptIndex, classified, error)
                try {
                    sleep(retryDelayMs)
                } catch (interrupted: InterruptedException) {
                    Thread.currentThread().interrupt()
                    throw interrupted
                }
                if (!shouldContinue()) {
                    throw AnalysisAttemptAbortedException()
                }
                attemptIndex = nextAttemptIndex
            }
        }
    }
}
