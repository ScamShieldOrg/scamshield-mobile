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
    const val MIN_VALID_PHONE_DIGITS = 6

    private fun stripTelecomUri(trimmed: String): Pair<String, Boolean> {
        val isUri = trimmed.startsWith("tel:", ignoreCase = true) ||
            trimmed.startsWith("sip:", ignoreCase = true)
        if (!isUri) return trimmed to false
        val stripped = trimmed
            .substring(4)
            .substringBefore(';')
            .substringBefore('?')
            .substringBefore('@')
            .trim()
        return stripped to true
    }

    private fun normalizeDigits(value: String): String {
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

    fun sanitizePhoneNumber(raw: String?): String? {
        if (raw.isNullOrBlank()) return null
        val (trimmed, isUri) = stripTelecomUri(raw.trim())
        if (trimmed.isEmpty() || trimmed.startsWith('-')) return null
        if (trimmed.any { it !in '0'..'9' && it !in "+-(). " }) return null
        val canonical = normalizeDigits(trimmed)
        if (canonical.length < MIN_VALID_PHONE_DIGITS) return null
        return if (isUri) canonical else trimmed
    }

    fun hasValidPhoneNumber(raw: String?): Boolean = sanitizePhoneNumber(raw) != null

    fun normalize(raw: String?): String {
        if (raw.isNullOrBlank()) return ""
        val (withoutScheme, _) = stripTelecomUri(raw.trim())
        val value = withoutScheme.substringBefore(';').substringBefore('?').substringBefore('@')
        return normalizeDigits(value)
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
