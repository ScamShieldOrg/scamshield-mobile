package com.scamshield.scamshield_mobile.watcher

enum class SmsNotificationInterval(val minutes: Int, val labelVi: String) {
    ALL(0, "Tất cả"),
    ONE_HOUR(60, "1 giờ"),
    FOUR_HOURS(240, "4 giờ"),
    EIGHT_HOURS(480, "8 giờ"),
    ONE_DAY(1440, "1 ngày");

    val isDigest: Boolean get() = minutes > 0

    companion object {
        fun fromMinutes(minutes: Int?): SmsNotificationInterval =
            entries.firstOrNull { it.minutes == minutes } ?: ALL

        fun resolveNextLastDigestAtMs(
            oldIntervalMinutes: Int?,
            newIntervalMinutes: Int,
            oldLastDigestAtMs: Long,
            nowMs: Long,
        ): Long {
            val oldInterval = fromMinutes(oldIntervalMinutes)
            val nextInterval = fromMinutes(newIntervalMinutes)
            return when {
                !nextInterval.isDigest -> 0L
                !oldInterval.isDigest -> nowMs
                oldLastDigestAtMs > 0L -> oldLastDigestAtMs
                else -> nowMs
            }
        }
    }
}
