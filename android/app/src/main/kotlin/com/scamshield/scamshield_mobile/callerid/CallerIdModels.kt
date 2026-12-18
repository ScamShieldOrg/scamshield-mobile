package com.scamshield.scamshield_mobile.callerid

sealed class CallerIdMatch {
    abstract val canonicalNumber: String
    abstract val displayNumber: String

    data class Blacklist(
        override val canonicalNumber: String,
        override val displayNumber: String,
        val categoryName: String = "",
        val severityLabel: String = "",
        val warningCount: Long = 0L,
        val description: String = "",
    ) : CallerIdMatch()

    data class Whitelist(
        override val canonicalNumber: String,
        override val displayNumber: String,
        val organizationName: String,
        val brandName: String = "",
        val verificationReason: String = "",
    ) : CallerIdMatch()
}

data class CallerIdDirectorySnapshot(
    val blacklistByCanonical: Map<String, CallerIdMatch.Blacklist>,
    val whitelistByCanonical: Map<String, CallerIdMatch.Whitelist>,
    val syncedAtMs: Long,
)

sealed class LocalLookupResult {
    data class CacheHit(val match: CallerIdMatch) : LocalLookupResult()
    data object CachedMiss : LocalLookupResult()
    data object NotCached : LocalLookupResult()
}

sealed class OnlineLookupOutcome {
    data class Matched(val match: CallerIdMatch) : OnlineLookupOutcome()
    data object NotFound : OnlineLookupOutcome()
    data object Failed : OnlineLookupOutcome()
}
