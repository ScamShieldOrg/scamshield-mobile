package com.scamshield.scamshield_mobile.watcher

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.util.Log

object NativeSmsBlockIntents {
    private const val TAG = "ScamShieldSmsBlock"

    fun createSmsThreadIntent(rawSender: String): Intent? {
        val cleaned = rawSender.trim()
        if (cleaned.isEmpty()) return null
        return Intent(Intent.ACTION_VIEW, Uri.parse("smsto:${Uri.encode(cleaned)}")).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
    }

    fun openSmsThread(context: Context, rawSender: String): Boolean {
        val cleaned = rawSender.trim()
        if (cleaned.isEmpty()) return false
        val encoded = Uri.encode(cleaned)
        val candidates = listOf(
            Intent(Intent.ACTION_VIEW, Uri.parse("smsto:$encoded")).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            },
            Intent(Intent.ACTION_VIEW, Uri.parse("sms:$encoded")).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            },
        )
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
