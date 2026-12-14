package com.scamshield.scamshield_mobile.share

import android.content.Intent
import android.net.Uri
import androidx.core.content.IntentCompat
import java.util.Locale

sealed class SharedCheckPayload {
    data class Text(val text: String) : SharedCheckPayload()

    data class Image(val uri: Uri, val caption: String?) : SharedCheckPayload()
}

object ShareIntentExtractor {
    fun isActionSendIntent(intent: Intent?): Boolean {
        if (intent == null || intent.action != Intent.ACTION_SEND) {
            return false
        }
        return (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) == 0
    }

    fun isImageMimeType(intent: Intent?): Boolean {
        val mimeType = intent?.type?.trim()?.lowercase(Locale.ROOT).orEmpty()
        return mimeType.startsWith("image/")
    }

    fun extract(intent: Intent?): SharedCheckPayload? {
        if (!isActionSendIntent(intent)) {
            return null
        }
        val activeIntent = intent!!
        val mimeType = activeIntent.type?.trim()?.lowercase(Locale.ROOT).orEmpty()
        val rawSubject = safeGetCharSequenceExtra(activeIntent, Intent.EXTRA_SUBJECT)?.toString()
        val rawExtraText = safeGetCharSequenceExtra(activeIntent, Intent.EXTRA_TEXT)?.toString()
        val bodyText = rawExtraText?.takeIf { it.isNotBlank() } ?: extractClipText(activeIntent)
        val combinedText = combineSharedText(rawSubject, bodyText)
        val streamUri = extractStreamUri(activeIntent)

        if (mimeType.startsWith("image/")) {
            if (streamUri != null) {
                return SharedCheckPayload.Image(uri = streamUri, caption = combinedText)
            }
            return null
        }

        if (combinedText != null) {
            return SharedCheckPayload.Text(text = combinedText)
        }

        return null
    }

    fun combineSharedText(subject: String?, body: String?): String? {
        val cleanSubject = subject?.trim().orEmpty()
        val cleanBody = body?.trim().orEmpty()
        return when {
            cleanSubject.isEmpty() && cleanBody.isEmpty() -> null
            cleanSubject.isEmpty() -> cleanBody
            cleanBody.isEmpty() -> cleanSubject
            cleanBody.equals(cleanSubject, ignoreCase = true) -> cleanBody
            startsWithStandaloneSubject(cleanBody, cleanSubject) -> cleanBody
            else -> "$cleanSubject\n$cleanBody"
        }
    }

    fun combineSharedImageText(caption: String?, ocrText: String?): String? {
        val cleanCaption = caption?.trim().orEmpty()
        val cleanOcr = ocrText?.trim().orEmpty()
        return when {
            cleanCaption.isEmpty() && cleanOcr.isEmpty() -> null
            cleanCaption.isEmpty() -> cleanOcr
            cleanOcr.isEmpty() -> cleanCaption
            cleanOcr.equals(cleanCaption, ignoreCase = true) -> cleanCaption
            else -> "$cleanCaption\n$cleanOcr"
        }
    }

    private fun startsWithStandaloneSubject(body: String, subject: String): Boolean {
        if (!body.startsWith(subject, ignoreCase = true)) {
            return false
        }
        val nextChar = body.getOrNull(subject.length) ?: return true
        return nextChar.isWhitespace() || nextChar in ":-\u2013\u2014|"
    }

    private fun safeGetCharSequenceExtra(intent: Intent, name: String): CharSequence? =
        runCatching { intent.getCharSequenceExtra(name) }.getOrNull()

    private fun extractClipText(intent: Intent): String? {
        val clip = runCatching { intent.clipData }.getOrNull() ?: return null
        for (index in 0 until clip.itemCount) {
            val text = runCatching { clip.getItemAt(index)?.text?.toString()?.trim() }.getOrNull()
            if (!text.isNullOrEmpty()) {
                return text
            }
        }
        return null
    }

    private const val OWN_PACKAGE_PREFIX = "com.scamshield.scamshield_mobile"

    fun isSafeSharedImageUri(uri: Uri, ownPackageName: String = OWN_PACKAGE_PREFIX): Boolean {
        val scheme = uri.scheme?.trim()?.lowercase(Locale.ROOT) ?: return false
        if (scheme != "content") {
            return false
        }
        val authority = uri.authority?.trim()?.lowercase(Locale.ROOT).orEmpty()
        if (authority.isEmpty()) {
            return false
        }
        val ownLower = ownPackageName.trim().lowercase(Locale.ROOT)
        if (ownLower.isNotEmpty() && (authority == ownLower || authority.startsWith("$ownLower."))) {
            return false
        }
        return true
    }

    private fun extractStreamUri(intent: Intent): Uri? {
        val extraStream = runCatching {
            IntentCompat.getParcelableExtra(intent, Intent.EXTRA_STREAM, Uri::class.java)
        }.getOrNull()
        if (extraStream != null && isSafeSharedImageUri(extraStream)) {
            return extraStream
        }
        val clip = runCatching { intent.clipData }.getOrNull() ?: return null
        for (index in 0 until clip.itemCount) {
            val uri = runCatching { clip.getItemAt(index)?.uri }.getOrNull()
            if (uri != null && isSafeSharedImageUri(uri)) {
                return uri
            }
        }
        return null
    }
}
