package com.scamshield.scamshield_mobile.callerid

import com.scamshield.scamshield_mobile.notifications.WatcherAlertNotificationFormatter

data class CallerIdDisplayContent(
    val isBlacklist: Boolean,
    val brandBadge: String,
    val statusHeadline: String,
    val primaryTitle: String,
    val subtitleLine: String,
    val formattedNumber: String,
    val notificationTitle: String,
    val notificationBody: String,
    val summaryLine: String,
    val showBlockAction: Boolean,
    val accentColorArgb: Int,
)

object CallerIdDisplayFormatter {
    const val BRAND_BADGE = "Nhận diện bởi ScamShield"
    const val BLACKLIST_HEADLINE = "Số điện thoại có nguy cơ lừa đảo"
    const val BLACKLIST_DEFAULT_SUBTITLE = "Cảnh báo từ danh sách đen ScamShield"
    const val WHITELIST_HEADLINE = "Đã xác minh"
    const val WHITELIST_DEFAULT_SUBTITLE = "Đã xác minh · Số điện thoại chính thức"
    const val WHITELIST_GENERIC_NOTIFICATION_TITLE = "Cuộc gọi đã xác minh"
    const val BLACKLIST_ACCENT_COLOR = 0xFFB91C1C.toInt()
    const val WHITELIST_ACCENT_COLOR = 0xFF1E3A8A.toInt()

    fun format(match: CallerIdMatch, canBlock: Boolean): CallerIdDisplayContent {
        val rawCandidate = match.displayNumber.trim().ifEmpty { match.canonicalNumber.trim() }
        val formattedNumber = WatcherAlertNotificationFormatter.formatSender(rawCandidate)
            .ifBlank { match.displayNumber.trim().ifEmpty { match.canonicalNumber.trim() } }

        return when (match) {
            is CallerIdMatch.Blacklist -> formatBlacklist(match, formattedNumber, canBlock)
            is CallerIdMatch.Whitelist -> formatWhitelist(match, formattedNumber)
        }
    }

    private fun formatBlacklist(
        match: CallerIdMatch.Blacklist,
        formattedNumber: String,
        canBlock: Boolean,
    ): CallerIdDisplayContent {
        val subtitleParts = buildList {
            val trimmedCategory = match.categoryName.trim()
            if (trimmedCategory.isNotEmpty()) {
                add(trimmedCategory)
            }
            if (match.warningCount > 0L) {
                add("${match.warningCount} báo cáo")
            }
        }
        val subtitleLine = if (subtitleParts.isNotEmpty()) {
            subtitleParts.joinToString(" · ")
        } else {
            BLACKLIST_DEFAULT_SUBTITLE
        }
        val notificationBody = if (formattedNumber.isNotEmpty()) {
            "$formattedNumber · $subtitleLine · $BRAND_BADGE"
        } else {
            "$subtitleLine · $BRAND_BADGE"
        }
        val summaryLine = if (formattedNumber.isNotEmpty()) {
            "$BLACKLIST_HEADLINE: $formattedNumber"
        } else {
            BLACKLIST_HEADLINE
        }
        return CallerIdDisplayContent(
            isBlacklist = true,
            brandBadge = BRAND_BADGE,
            statusHeadline = BLACKLIST_HEADLINE,
            primaryTitle = BLACKLIST_HEADLINE,
            subtitleLine = subtitleLine,
            formattedNumber = formattedNumber,
            notificationTitle = BLACKLIST_HEADLINE,
            notificationBody = notificationBody,
            summaryLine = summaryLine,
            showBlockAction = canBlock,
            accentColorArgb = BLACKLIST_ACCENT_COLOR,
        )
    }

    private fun formatWhitelist(
        match: CallerIdMatch.Whitelist,
        formattedNumber: String,
    ): CallerIdDisplayContent {
        val primaryTitle = match.organizationName.trim()
            .ifEmpty { match.brandName.trim() }
            .ifEmpty { WHITELIST_HEADLINE }
        val trimmedBrand = match.brandName.trim()
        val subtitleLine = if (
            trimmedBrand.isNotEmpty() &&
            !trimmedBrand.equals(primaryTitle, ignoreCase = true)
        ) {
            "$WHITELIST_HEADLINE · $trimmedBrand"
        } else {
            WHITELIST_DEFAULT_SUBTITLE
        }
        val notificationTitle = if (primaryTitle != WHITELIST_HEADLINE) {
            "$WHITELIST_HEADLINE: $primaryTitle"
        } else {
            WHITELIST_GENERIC_NOTIFICATION_TITLE
        }
        val notificationBody = if (formattedNumber.isNotEmpty()) {
            "$formattedNumber · $WHITELIST_HEADLINE · $BRAND_BADGE"
        } else {
            "$WHITELIST_HEADLINE · $BRAND_BADGE"
        }
        val summaryLine = if (formattedNumber.isNotEmpty()) {
            "$notificationTitle ($formattedNumber)"
        } else {
            notificationTitle
        }
        return CallerIdDisplayContent(
            isBlacklist = false,
            brandBadge = BRAND_BADGE,
            statusHeadline = WHITELIST_HEADLINE,
            primaryTitle = primaryTitle,
            subtitleLine = subtitleLine,
            formattedNumber = formattedNumber,
            notificationTitle = notificationTitle,
            notificationBody = notificationBody,
            summaryLine = summaryLine,
            showBlockAction = false,
            accentColorArgb = WHITELIST_ACCENT_COLOR,
        )
    }
}
