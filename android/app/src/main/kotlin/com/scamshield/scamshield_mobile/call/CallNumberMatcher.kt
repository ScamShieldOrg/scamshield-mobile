package com.scamshield.scamshield_mobile.call

data class CallScreenConfig(
    val enabled: Boolean,
    val blacklist: List<String>,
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
        val trimmed = raw.trim()
        val digits = trimmed.filter { it.isDigit() }
        if (digits.isEmpty()) return ""
        if (digits.startsWith("84") && digits.length >= 10) {
            return "0" + digits.substring(2)
        }
        return digits
    }

    fun toggleBlacklist(current: List<String>, rawNumber: String): Pair<List<String>, Boolean> {
        val canonical = normalize(rawNumber)
        if (canonical.isEmpty()) return current to false
        val exists = current.any { normalize(it) == canonical }
        val updated = if (exists) {
            current.filterNot { normalize(it) == canonical }
        } else {
            current + canonical
        }
        return updated to !exists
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
