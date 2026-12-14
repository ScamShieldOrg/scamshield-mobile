package com.scamshield.scamshield_mobile.share

import android.content.ClipData
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.ActivityInfo
import android.net.Uri
import android.os.Bundle
import android.text.SpannableString
import androidx.test.core.app.ApplicationProvider
import com.scamshield.scamshield_mobile.MainActivity
import io.flutter.plugin.common.EventChannel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowLooper
import java.util.concurrent.Executors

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

    @Test
    fun rejectsUnsafeNonContentAndOwnPackageImageUris() {
        val fileUri = Uri.parse("file:///data/user/0/com.scamshield.scamshield_mobile/files/secret.png")
        val resourceUri = Uri.parse("android.resource://com.scamshield.scamshield_mobile/drawable/ic_launcher")
        val ownProviderUri = Uri.parse("content://com.scamshield.scamshield_mobile.fileprovider/cache/tmp.png")
        val externalContentUri = Uri.parse("content://com.zalo.provider/screenshots/msg_2.png")

        assertFalse(ShareIntentExtractor.isSafeSharedImageUri(fileUri))
        assertFalse(ShareIntentExtractor.isSafeSharedImageUri(resourceUri))
        assertFalse(ShareIntentExtractor.isSafeSharedImageUri(ownProviderUri))
        assertTrue(ShareIntentExtractor.isSafeSharedImageUri(externalContentUri))

        for (badUri in listOf(fileUri, resourceUri, ownProviderUri)) {
            val intent = Intent(Intent.ACTION_SEND).apply {
                type = "image/png"
                putExtra(Intent.EXTRA_STREAM, badUri)
            }
            assertNull(ShareIntentExtractor.extract(intent))
        }
    }

    @Test
    fun shareCheckBridgeHandsOffPendingEventsSupersedesStaleOcrAndRestoresInitialState() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val pendingOcrCallbacks = mutableListOf<Pair<() -> Boolean, (String, String?, String?) -> Unit>>()
        val bridge = ShareCheckBridge(
            appContext = context,
            isHostDestroyed = { false },
            ocrExecutor = Executors.newSingleThreadExecutor(),
            imageOcrRunner = { _, _, _, isStillCurrent, emit ->
                pendingOcrCallbacks.add(isStillCurrent to emit)
            },
        )
        try {
            // Cold-start text share stored as pending until consumed or sink attached
            val firstIntent = Intent(Intent.ACTION_SEND).apply {
                type = "text/plain"
                putExtra(Intent.EXTRA_TEXT, "Link la https://scam.vn")
            }
            bridge.handleInitialIntent(firstIntent)
            val pending = bridge.consumePendingShare()
            assertNotNull(pending)
            assertEquals("ready", pending!!["status"])
            assertEquals("Link la https://scam.vn", pending["text"])
            assertNull(bridge.consumePendingShare())

            // Save & restore prevents replaying initial intent after recreation
            val saved = Bundle()
            bridge.saveState(saved)
            val restoredBridge = ShareCheckBridge(
                appContext = context,
                isHostDestroyed = { false },
            )
            try {
                restoredBridge.restoreState(saved)
                restoredBridge.handleInitialIntent(
                    Intent(Intent.ACTION_SEND).apply {
                        type = "text/plain"
                        putExtra(Intent.EXTRA_TEXT, "Should not replay")
                    },
                )
                assertNull(restoredBridge.consumePendingShare())
            } finally {
                restoredBridge.dispose()
            }

            // Live sink receives loading -> superseded by newer text share -> stale OCR completion dropped
            val received = mutableListOf<Map<*, *>>()
            val sink = object : EventChannel.EventSink {
                override fun success(event: Any?) {
                    received.add(event as Map<*, *>)
                }
                override fun error(errorCode: String?, errorMessage: String?, errorDetails: Any?) {}
                override fun endOfStream() {}
            }
            bridge.attachEventSink(sink)

            val imageIntent = Intent(Intent.ACTION_SEND).apply {
                type = "image/png"
                putExtra(Intent.EXTRA_STREAM, Uri.parse("content://com.zalo.provider/img1.png"))
            }
            bridge.handleNewIntent(imageIntent)
            ShadowLooper.idleMainLooper()
            assertEquals(1, received.size)
            assertEquals("loading", received[0]["status"])

            // Wait briefly for single-thread executor to capture callback
            val deadline = System.currentTimeMillis() + 2_000L
            while (pendingOcrCallbacks.isEmpty() && System.currentTimeMillis() < deadline) {
                Thread.sleep(10)
            }
            assertEquals(1, pendingOcrCallbacks.size)

            // Newer text share arrives before OCR completes
            val newerTextIntent = Intent(Intent.ACTION_SEND).apply {
                type = "text/plain"
                putExtra(Intent.EXTRA_TEXT, "Newer text wins")
            }
            bridge.handleNewIntent(newerTextIntent)
            ShadowLooper.idleMainLooper()
            assertEquals(2, received.size)
            assertEquals("Newer text wins", received[1]["text"])

            // Stale OCR completes late -> must be ignored
            assertFalse(pendingOcrCallbacks[0].first())
            pendingOcrCallbacks[0].second("ready", "Stale OCR result", null)
            ShadowLooper.idleMainLooper()
            assertEquals(2, received.size)
        } finally {
            bridge.dispose()
        }
    }
}
