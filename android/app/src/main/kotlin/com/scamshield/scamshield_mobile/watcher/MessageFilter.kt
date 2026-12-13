package com.scamshield.scamshield_mobile.watcher

import java.util.Locale

enum class MessageChannelSource {
    SMS,
    ZALO,
}

data class IncomingMessage(
    val source: MessageChannelSource,
    val sender: String,
    val body: String,
    val receivedAtMs: Long,
)

data class WatcherConfig(
    val enabled: Boolean,
    val apiBaseUrl: String,
    val smsPrefixes: List<String>,
    val zaloWhitelist: List<String>,
)

sealed class FilterDecision {
    data class Accept(val reason: String) : FilterDecision()
    data class Skip(val reason: String) : FilterDecision()
}

class DedupCache(private val windowMs: Long = 5_000L) {
    private val seen = LinkedHashMap<String, Long>()

    @Synchronized
    fun checkAndMark(key: String, nowMs: Long): Boolean {
        val iterator = seen.entries.iterator()
        while (iterator.hasNext()) {
            val entry = iterator.next()
            if (nowMs - entry.value > windowMs) {
                iterator.remove()
            }
        }
        val previous = seen[key]
        if (previous != null && nowMs - previous <= windowMs) {
            return true
        }
        seen[key] = nowMs
        return false
    }

    @Synchronized
    fun clear() {
        seen.clear()
    }
}

object MessageFilter {
    private val urlRegex = Regex(
        """(https?://\S+|bit\.ly/\S+|tinyurl\.com/\S+|\b[a-z0-9-]+\.(vn|com|net|org|xyz|top|click|info)/\S*)""",
        RegexOption.IGNORE_CASE,
    )
    private val bankAccountRegex = Regex("""\b\d{9,16}\b""")
    private val scamKeywords = listOf(
        "trúng thưởng",
        "trung thuong",
        "chuyển khoản",
        "chuyen khoan",
        "khóa tài khoản",
        "khoa tai khoan",
        "mã otp",
        "otp",
        "công an",
        "cong an",
        "tòa án",
        "toa an",
        "nhận quà",
        "nhan qua",
        "xác minh",
        "xac minh",
        "stk",
        "số tài khoản",
        "so tai khoan",
        "cộng tác viên",
        "cong tac vien",
        "việc nhẹ lương cao",
        "viec nhe luong cao",
    )

    private val multiWhitespaceRegex = Regex("""\s+""")

    fun normalizeSender(raw: String): String {
        val collapsed = raw.trim().replace(multiWhitespaceRegex, " ")
        if (collapsed.isEmpty()) {
            return ""
        }
        val hasLetters = collapsed.any { it.isLetter() }
        if (hasLetters) {
            return collapsed.uppercase(Locale.ROOT)
        }
        val digits = collapsed.filter { it.isDigit() }
        if (digits.startsWith("0084") && digits.length >= 12) {
            val subscriber = digits.substring(4).removePrefix("0")
            return if (subscriber.isNotEmpty()) "0$subscriber" else "0" + digits.substring(4)
        }
        if (digits.startsWith("84") && digits.length >= 10) {
            val subscriber = digits.substring(2).removePrefix("0")
            return if (subscriber.isNotEmpty()) "0$subscriber" else "0" + digits.substring(2)
        }
        return digits
    }

    fun normalizePhone(raw: String): String = normalizeSender(raw)

    fun isHighRiskVerdict(verdict: String): Boolean {
        return when (verdict.trim().uppercase(Locale.ROOT)) {
            "SCAM_RISK", "HIGH", "SCAM", "SUSPICIOUS", "DANGEROUS" -> true
            else -> false
        }
    }

    fun normalizeBody(raw: String): String {
        return raw.trim().replace(multiWhitespaceRegex, " ").lowercase(Locale.ROOT)
    }

    fun isZaloHiddenPlaceholder(body: String): Boolean {
        val norm = normalizeBody(body)
        if (norm == "bạn có tin nhắn mới" || norm == "ban co tin nhan moi") {
            return true
        }
        return (norm.startsWith("bạn có ") || norm.startsWith("ban co ")) &&
            (norm.endsWith("tin nhắn mới") || norm.endsWith("tin nhan moi"))
    }

    fun matchesZaloPrefilter(body: String): Boolean {
        if (urlRegex.containsMatchIn(body)) return true
        if (bankAccountRegex.containsMatchIn(body)) return true
        val lower = body.lowercase(Locale.ROOT)
        return scamKeywords.any { lower.contains(it) }
    }

    fun evaluate(
        message: IncomingMessage,
        config: WatcherConfig,
        dedupCache: DedupCache,
        isGroupSummary: Boolean = false,
        nowMs: Long = message.receivedAtMs,
    ): FilterDecision {
        if (!config.enabled) {
            return FilterDecision.Skip("watcher_disabled")
        }
        val body = message.body.trim()
        if (body.isEmpty()) {
            return FilterDecision.Skip("empty_body")
        }

        val reason: String = when (message.source) {
            MessageChannelSource.SMS -> {
                val watchedSenders = config.smsPrefixes
                    .map { normalizeSender(it) }
                    .filter { it.isNotEmpty() }
                if (watchedSenders.isEmpty()) {
                    return FilterDecision.Skip("no_watched_senders")
                }
                val normSender = normalizeSender(message.sender)
                val matched = normSender.isNotEmpty() && watchedSenders.any { entry -> normSender == entry }
                if (!matched) {
                    return FilterDecision.Skip("sender_not_watched")
                }
                "sms_sender_matched"
            }

            MessageChannelSource.ZALO -> {
                if (isGroupSummary) {
                    return FilterDecision.Skip("zalo_group_summary")
                }
                if (isZaloHiddenPlaceholder(body)) {
                    return FilterDecision.Skip("zalo_hidden_preview")
                }
                val senderNorm = message.sender.trim().lowercase(Locale.ROOT)
                val whitelisted = config.zaloWhitelist
                    .map { it.trim().lowercase(Locale.ROOT) }
                    .filter { it.isNotEmpty() }
                    .any { it == senderNorm }
                if (whitelisted) {
                    return FilterDecision.Skip("zalo_whitelisted")
                }
                if (!matchesZaloPrefilter(body)) {
                    return FilterDecision.Skip("zalo_prefilter_benign")
                }
                "zalo_prefilter_matched"
            }
        }

        val dedupSender = if (message.source == MessageChannelSource.SMS) {
            normalizeSender(message.sender)
        } else {
            message.sender.trim().lowercase(Locale.ROOT)
        }
        val dedupKey = "${message.source.name}|$dedupSender|${normalizeBody(body)}"
        if (dedupCache.checkAndMark(dedupKey, nowMs)) {
            return FilterDecision.Skip("duplicate_within_5s")
        }
        return FilterDecision.Accept(reason)
    }
}
