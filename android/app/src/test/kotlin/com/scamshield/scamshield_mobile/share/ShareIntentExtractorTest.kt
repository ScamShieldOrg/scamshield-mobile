package com.scamshield.scamshield_mobile.share

import android.content.ClipData
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.ActivityInfo
import android.net.Uri
import android.text.SpannableString
import androidx.test.core.app.ApplicationProvider
import com.scamshield.scamshield_mobile.MainActivity
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33])
class ShareIntentExtractorTest {
    @Test
    fun ignoresNullAndNonSendIntents() {
        assertFalse(ShareIntentExtractor.isActionSendIntent(null))
        assertNull(ShareIntentExtractor.extract(null))

        val mainIntent = Intent(Intent.ACTION_MAIN).apply {
            type = "text/plain"
            putExtra(Intent.EXTRA_TEXT, "0912345678")
        }
        assertFalse(ShareIntentExtractor.isActionSendIntent(mainIntent))
        assertNull(ShareIntentExtractor.extract(mainIntent))

        val viewIntent = Intent(Intent.ACTION_VIEW, Uri.parse("https://scam.example"))
        assertFalse(ShareIntentExtractor.isActionSendIntent(viewIntent))
        assertNull(ShareIntentExtractor.extract(viewIntent))
    }

    @Test
    fun ignoresSendIntentLaunchedFromHistory() {
        val intent = Intent(Intent.ACTION_SEND).apply {
            type = "text/plain"
            putExtra(Intent.EXTRA_TEXT, "Tin nhan cu")
            addFlags(Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY)
        }
        assertFalse(ShareIntentExtractor.isActionSendIntent(intent))
        assertNull(ShareIntentExtractor.extract(intent))
    }

    @Test
    fun extractsPlainTextFromStringAndCharSequenceExtras() {
        val stringIntent = Intent(Intent.ACTION_SEND).apply {
            type = "text/plain"
            putExtra(Intent.EXTRA_TEXT, "  Chuyen tien gap qua https://fake-bank.vn  ")
        }
        assertEquals(
            SharedCheckPayload.Text("Chuyen tien gap qua https://fake-bank.vn"),
            ShareIntentExtractor.extract(stringIntent),
        )

        val spannableIntent = Intent(Intent.ACTION_SEND).apply {
            type = "text/plain"
            putExtra(Intent.EXTRA_TEXT, SpannableString("Tai khoan bi khoa, goi 0912345678"))
        }
        assertEquals(
            SharedCheckPayload.Text("Tai khoan bi khoa, goi 0912345678"),
            ShareIntentExtractor.extract(spannableIntent),
        )
    }

    @Test
    fun mergesExtraSubjectWithExtraTextAndFallsBackToClipDataText() {
        val withSubject = Intent(Intent.ACTION_SEND).apply {
            type = "text/plain"
            putExtra(Intent.EXTRA_SUBJECT, "Canh bao tai khoan")
            putExtra(Intent.EXTRA_TEXT, "Vui long xac minh tai https://example.vn")
        }
        assertEquals(
            SharedCheckPayload.Text("Canh bao tai khoan\nVui long xac minh tai https://example.vn"),
            ShareIntentExtractor.extract(withSubject),
        )

        val clipFallback = Intent(Intent.ACTION_SEND).apply {
            type = "text/plain"
            putExtra(Intent.EXTRA_TEXT, "   ")
            clipData = ClipData.newPlainText("sms", "Ma OTP cua ban la 123456")
        }
        assertEquals(
            SharedCheckPayload.Text("Ma OTP cua ban la 123456"),
            ShareIntentExtractor.extract(clipFallback),
        )

        val subjectOnly = Intent(Intent.ACTION_SEND).apply {
            type = "text/plain"
            putExtra(Intent.EXTRA_SUBJECT, "0987654321")
        }
        assertEquals(
            SharedCheckPayload.Text("0987654321"),
            ShareIntentExtractor.extract(subjectOnly),
        )
    }

    @Test
    fun returnsNullForBlankTextShareWhileRecognizingActionSend() {
        val blankIntent = Intent(Intent.ACTION_SEND).apply {
            type = "text/plain"
            putExtra(Intent.EXTRA_TEXT, "  \n\t ")
        }
        assertTrue(ShareIntentExtractor.isActionSendIntent(blankIntent))
        assertFalse(ShareIntentExtractor.isImageMimeType(blankIntent))
        assertNull(ShareIntentExtractor.extract(blankIntent))
    }

    @Test
    fun extractsImageFromExtraStreamAndOptionalCaption() {
        val uri = Uri.parse("content://com.zalo.provider/screenshots/msg_1.png")
        val imageOnly = Intent(Intent.ACTION_SEND).apply {
            type = "image/png"
            putExtra(Intent.EXTRA_STREAM, uri)
        }
        assertEquals(
            SharedCheckPayload.Image(uri = uri, caption = null),
            ShareIntentExtractor.extract(imageOnly),
        )

        val withCaption = Intent(Intent.ACTION_SEND).apply {
            type = "image/jpeg"
            putExtra(Intent.EXTRA_STREAM, uri)
            putExtra(Intent.EXTRA_TEXT, "Nho kiem tra tin nhan Zalo nay")
        }
        assertEquals(
            SharedCheckPayload.Image(uri = uri, caption = "Nho kiem tra tin nhan Zalo nay"),
            ShareIntentExtractor.extract(withCaption),
        )
    }

    @Test
    fun extractsImageFromClipDataUriFallbackAndRejectsMissingUri() {
        val uri = Uri.parse("content://media/external/images/media/42")
        val clipImage = Intent(Intent.ACTION_SEND).apply {
            type = "image/*"
            clipData = ClipData.newRawUri("screenshot", uri)
        }
        assertEquals(
            SharedCheckPayload.Image(uri = uri, caption = null),
            ShareIntentExtractor.extract(clipImage),
        )

        val missingUri = Intent(Intent.ACTION_SEND).apply {
            type = "image/png"
        }
        assertTrue(ShareIntentExtractor.isActionSendIntent(missingUri))
        assertTrue(ShareIntentExtractor.isImageMimeType(missingUri))
        assertNull(ShareIntentExtractor.extract(missingUri))
    }

    @Test
    fun combineSharedTextHandlesBlankAndDeduplication() {
        assertNull(ShareIntentExtractor.combineSharedText(null, null))
        assertNull(ShareIntentExtractor.combineSharedText("  ", "\n"))
        assertEquals("Body", ShareIntentExtractor.combineSharedText(null, "  Body  "))
        assertEquals("Title", ShareIntentExtractor.combineSharedText("  Title ", ""))
        assertEquals(
            "https://scam.vn",
            ShareIntentExtractor.combineSharedText("https://scam.vn", "https://scam.vn"),
        )
        assertEquals(
            "Thong bao: Tai khoan bi khoa",
            ShareIntentExtractor.combineSharedText("Thong bao", "Thong bao: Tai khoan bi khoa"),
        )
        assertEquals(
            "TB\nTBbank thong bao",
            ShareIntentExtractor.combineSharedText("TB", "TBbank thong bao"),
        )
    }

    @Test
    fun combineSharedImageTextHandlesCaptionAndOcrCombinations() {
        assertNull(ShareIntentExtractor.combineSharedImageText(null, null))
        assertNull(ShareIntentExtractor.combineSharedImageText("  ", " \n "))
        assertEquals(
            "Noi dung OCR",
            ShareIntentExtractor.combineSharedImageText(null, "  Noi dung OCR  "),
        )
        assertEquals(
            "Chu thich",
            ShareIntentExtractor.combineSharedImageText("  Chu thich ", ""),
        )
        assertEquals(
            "Chu thich\nNoi dung OCR",
            ShareIntentExtractor.combineSharedImageText("Chu thich", "Noi dung OCR"),
        )
        assertEquals(
            "Trung noi dung",
            ShareIntentExtractor.combineSharedImageText("Trung noi dung", "trung noi dung"),
        )
    }

    @Test
    fun mainActivityUsesSingleTaskWithDefaultPackageAffinity() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val activityInfo = context.packageManager.getActivityInfo(
            ComponentName(context, MainActivity::class.java),
            0,
        )
        assertEquals(ActivityInfo.LAUNCH_SINGLE_TASK, activityInfo.launchMode)
        assertEquals(context.packageName, activityInfo.taskAffinity)
    }
}
