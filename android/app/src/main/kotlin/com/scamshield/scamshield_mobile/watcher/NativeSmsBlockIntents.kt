package com.scamshield.scamshield_mobile.watcher

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.util.Log

object NativeSmsBlockIntents {
    private const val TAG = "ScamShieldSmsBlock"
    private val STRIP_FORMATTING_REGEX = Regex("[\\s\\-().]+")

    fun normalizeDialableSmsTarget(rawSender: String): String? {
        val trimmed = rawSender.trim()
        if (trimmed.isEmpty() || trimmed.equals("SMS", ignoreCase = true)) {
            return null
        }
        if (trimmed.any { it.isLetter() }) {
            return null
        }
        val compact = trimmed.replace(STRIP_FORMATTING_REGEX, "")
        if (compact.isEmpty()) return null
        val hasLeadingPlus = compact.startsWith("+")
        val body = if (hasLeadingPlus) compact.substring(1) else compact
        if (body.length < 3 || body.any { !it.isDigit() }) {
            return null
        }
        return if (hasLeadingPlus) "+$body" else body
    }

    private fun buildCandidateIntents(rawSender: String): List<Intent> {
        val target = normalizeDialableSmsTarget(rawSender) ?: return emptyList()
        val encoded = Uri.encode(target, "+")
        return listOf(
            Intent(Intent.ACTION_SENDTO, Uri.parse("smsto:$encoded")).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            },
            Intent(Intent.ACTION_VIEW, Uri.parse("smsto:$encoded")).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            },
            Intent(Intent.ACTION_SENDTO, Uri.parse("sms:$encoded")).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            },
            Intent(Intent.ACTION_VIEW, Uri.parse("sms:$encoded")).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            },
        )
    }

    fun createSmsThreadIntent(rawSender: String): Intent? =
        buildCandidateIntents(rawSender).firstOrNull()

    fun resolveSmsThreadIntent(context: Context, rawSender: String): Intent? {
        val pm = context.packageManager ?: return null
        return buildCandidateIntents(rawSender).firstOrNull { candidate ->
            runCatching { pm.resolveActivity(candidate, 0) != null }.getOrDefault(false)
        }
    }

    fun openSmsThread(context: Context, rawSender: String): Boolean {
        val candidates = buildCandidateIntents(rawSender)
        if (candidates.isEmpty()) return false
        for (intent in candidates) {
            try {
                context.startActivity(intent)
                return true
            } catch (_: ActivityNotFoundException) {
                continue
            } catch (error: Exception) {
                Log.w(TAG, "OPEN_SMS_THREAD_FAILED: ${error.message}")
                return false
            }
        }
        return false
    }
}
