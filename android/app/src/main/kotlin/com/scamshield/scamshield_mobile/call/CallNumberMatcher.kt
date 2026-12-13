package com.scamshield.scamshield_mobile.call

data class CallScreenConfig(
    val enabled: Boolean,
    val blacklist: List<String>,
)

data class CallLogEntry(
    val timestampMs: Long,
    val rawNumber: String,
    val normalizedNumber: String,
    val action: String,
    val reason: String,
    val latencyMs: Long,
)

sealed class CallScreenDecision {
    abstract val normalizedNumber: String
    abstract val reason: String

    data class Block(
        override val normalizedNumber: String,
        override val reason: String,
    ) : CallScreenDecision()

    data class Allow(
        override val normalizedNumber: String,
        override val reason: String,
    ) : CallScreenDecision()
}

object CallNumberMatcher {
    fun normalize(raw: String?): String {
        if (raw.isNullOrBlank()) return ""
        var value = raw.trim()
        if (value.startsWith("tel:", ignoreCase = true) ||
            value.startsWith("sip:", ignoreCase = true)
        ) {
            value = value.substring(4)
        }
        value = value.substringBefore(';').substringBefore('?').substringBefore('@')
        val digits = value.filter { it in '0'..'9' }
        if (digits.isEmpty()) return ""
        if (digits.startsWith("0084") && digits.length >= 12) {
            val subscriber = digits.substring(4).removePrefix("0")
            return "0$subscriber"
        }
        if (digits.startsWith("84") && digits.length >= 10) {
            val subscriber = digits.substring(2).removePrefix("0")
            return "0$subscriber"
        }
        return digits
    }

    fun setBlocked(
        current: List<String>,
        rawNumber: String,
        blocked: Boolean,
    ): Pair<List<String>, Boolean> {
        val canonical = normalize(rawNumber)
        if (canonical.isEmpty()) return current to false
        val withoutTarget = current.filterNot { normalize(it) == canonical }
        return if (blocked) {
            (withoutTarget + canonical) to true
        } else {
            withoutTarget to false
        }
    }

    fun evaluate(rawNumber: String?, config: CallScreenConfig): CallScreenDecision {
        val normalized = normalize(rawNumber)
        if (!config.enabled) {
            return CallScreenDecision.Allow(normalized, "screening_disabled")
        }
        if (normalized.isEmpty()) {
            return CallScreenDecision.Allow("", "empty_number")
        }
        val normalizedBlacklist = config.blacklist
            .map { normalize(it) }
            .filter { it.isNotEmpty() }
            .toSet()

        if (normalized in normalizedBlacklist) {
            return CallScreenDecision.Block(normalized, "blacklist_exact_match")
        }
        return CallScreenDecision.Allow(normalized, "clean_number")
    }
}
