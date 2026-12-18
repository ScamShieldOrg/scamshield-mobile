package com.scamshield.scamshield_mobile.share

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.ExifInterface
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.atomic.AtomicInteger

internal class ShareCheckBridge(
    private val appContext: Context,
    private val isHostDestroyed: () -> Boolean,
    private val mainHandler: Handler = Handler(Looper.getMainLooper()),
    private val ocrExecutor: ExecutorService = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "scamshield-share-ocr").apply { isDaemon = true }
    },
    private val imageOcrRunner: (
        seq: Int,
        uri: Uri,
        caption: String?,
        isStillCurrent: () -> Boolean,
        emitResult: (status: String, text: String?, errorMessage: String?) -> Unit,
    ) -> Unit = { _, uri, caption, isStillCurrent, emitResult ->
        runSharedImageOcr(
            context = appContext,
            uri = uri,
            caption = caption,
            isStillCurrent = isStillCurrent,
            emitResult = emitResult,
        )
    },
) {
    private var shareCheckEventSink: EventChannel.EventSink? = null
    private var pendingShareEvent: Map<String, Any?>? = null
    private val shareSequenceId = AtomicInteger(0)
    private var initialIntentShareHandled = false
    private var lastHandledShareIntent: Intent? = null

    fun restoreState(savedInstanceState: Bundle?) {
        initialIntentShareHandled = savedInstanceState?.getBoolean(KEY_INITIAL_SHARE_HANDLED, false) == true
    }

    fun saveState(outState: Bundle) {
        outState.putBoolean(KEY_INITIAL_SHARE_HANDLED, initialIntentShareHandled)
    }

    fun register(binaryMessenger: BinaryMessenger) {
        EventChannel(binaryMessenger, SHARE_CHECK_EVENTS_CHANNEL)
            .setStreamHandler(
                object : EventChannel.StreamHandler {
                    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                        attachEventSink(events)
                    }

                    override fun onCancel(arguments: Any?) {
                        detachEventSink()
                    }
                },
            )
        MethodChannel(binaryMessenger, SHARE_CHECK_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "consumePendingShare" -> result.success(consumePendingShare())
                    else -> result.notImplemented()
                }
            }
    }

    internal fun attachEventSink(events: EventChannel.EventSink?) {
        shareCheckEventSink = events
        val pending = pendingShareEvent
        if (pending != null && events != null) {
            val pendingId = pending["id"] as? Int ?: 0
            pendingShareEvent = null
            mainHandler.post {
                if (isHostDestroyed() || pendingId != shareSequenceId.get()) return@post
                if (shareCheckEventSink === events) {
                    events.success(pending)
                } else if (pendingShareEvent == null) {
                    pendingShareEvent = pending
                }
            }
        }
    }

    internal fun detachEventSink() {
        shareCheckEventSink = null
    }

    internal fun consumePendingShare(): Map<String, Any?>? {
        val pending = pendingShareEvent
        pendingShareEvent = null
        return pending
    }

    fun handleInitialIntent(intent: Intent?) {
        if (!initialIntentShareHandled) {
            initialIntentShareHandled = true
            handleShareIntent(intent)
        }
    }

    fun handleNewIntent(intent: Intent?) {
        initialIntentShareHandled = true
        handleShareIntent(intent)
    }

    internal fun handleShareIntent(intent: Intent?) {
        if (intent == null || lastHandledShareIntent === intent) return
        if (!ShareIntentExtractor.isActionSendIntent(intent)) return
        lastHandledShareIntent = intent
        val seq = shareSequenceId.incrementAndGet()
        when (val payload = ShareIntentExtractor.extract(intent)) {
            is SharedCheckPayload.Text -> {
                deliverShareCheckEvent(
                    seq = seq,
                    event = buildShareCheckEvent(
                        id = seq,
                        status = "ready",
                        source = "text",
                        text = payload.text,
                    ),
                )
            }

            is SharedCheckPayload.Image -> {
                deliverShareCheckEvent(
                    seq = seq,
                    event = buildShareCheckEvent(
                        id = seq,
                        status = "loading",
                        source = "image",
                    ),
                )
                extractSharedImageTextAsync(
                    seq = seq,
                    uri = payload.uri,
                    caption = payload.caption,
                )
            }

            null -> {
                val source = if (ShareIntentExtractor.isImageMimeType(intent)) "image" else "text"
                deliverShareCheckEvent(
                    seq = seq,
                    event = buildShareCheckEvent(
                        id = seq,
                        status = "error",
                        source = source,
                        errorMessage = SHARE_EMPTY_ERROR,
                    ),
                )
            }
        }
    }

    fun dispose() {
        shareCheckEventSink = null
        pendingShareEvent = null
        ocrExecutor.shutdown()
    }

    private fun buildShareCheckEvent(
        id: Int,
        status: String,
        source: String,
        text: String? = null,
        errorMessage: String? = null,
    ): Map<String, Any?> = mapOf(
        "id" to id,
        "status" to status,
        "source" to source,
        "text" to text,
        "errorMessage" to errorMessage,
    )

    private fun deliverShareCheckEvent(seq: Int, event: Map<String, Any?>) {
        if (isHostDestroyed() || seq != shareSequenceId.get()) return
        val sink = shareCheckEventSink
        if (sink != null) {
            pendingShareEvent = null
            mainHandler.post {
                if (isHostDestroyed() || seq != shareSequenceId.get()) return@post
                if (shareCheckEventSink === sink) {
                    sink.success(event)
                } else if (pendingShareEvent == null) {
                    pendingShareEvent = event
                }
            }
        } else {
            pendingShareEvent = event
        }
    }

    private fun emitShareResultOnMain(
        seq: Int,
        status: String,
        source: String,
        text: String? = null,
        errorMessage: String? = null,
    ) {
        val event = buildShareCheckEvent(
            id = seq,
            status = status,
            source = source,
            text = text,
            errorMessage = errorMessage,
        )
        mainHandler.post {
            deliverShareCheckEvent(seq = seq, event = event)
        }
    }

    private fun extractSharedImageTextAsync(seq: Int, uri: Uri, caption: String?) {
        try {
            ocrExecutor.execute {
                if (seq != shareSequenceId.get()) return@execute
                imageOcrRunner(
                    seq,
                    uri,
                    caption,
                    { seq == shareSequenceId.get() && !isHostDestroyed() },
                    { status, text, errorMessage ->
                        emitShareResultOnMain(
                            seq = seq,
                            status = status,
                            source = "image",
                            text = text,
                            errorMessage = errorMessage,
                        )
                    },
                )
            }
        } catch (error: RejectedExecutionException) {
            Log.w(TAG, "SHARE_OCR_REJECTED: ${error.message}")
            emitShareResultOnMain(
                seq = seq,
                status = "error",
                source = "image",
                errorMessage = SHARE_IMAGE_READ_ERROR,
            )
        }
    }

    companion object {
        private const val TAG = "ScamShieldShare"
        const val SHARE_CHECK_CHANNEL = "scamshield/share_check"
        const val SHARE_CHECK_EVENTS_CHANNEL = "scamshield/share_check_events"
        const val KEY_INITIAL_SHARE_HANDLED = "scamshield_initial_share_handled"
        const val SHARE_EMPTY_ERROR = "Không tìm thấy nội dung để kiểm tra từ mục đã chia sẻ."
        const val SHARE_IMAGE_EMPTY_OCR_ERROR = "Không đọc được nội dung chữ từ ảnh đã chia sẻ."
        const val SHARE_IMAGE_READ_ERROR = "Không thể đọc ảnh đã chia sẻ. Vui lòng thử lại."
        internal const val MAX_OCR_LONGEST_SIDE = 2048

        internal fun runSharedImageOcr(
            context: Context,
            uri: Uri,
            caption: String?,
            isStillCurrent: () -> Boolean,
            emitResult: (status: String, text: String?, errorMessage: String?) -> Unit,
        ) {
            if (!ShareIntentExtractor.isSafeSharedImageUri(uri, context.packageName)) {
                emitResult("error", null, SHARE_IMAGE_READ_ERROR)
                return
            }
            val rotationDegrees = readExifRotationDegrees(context, uri)
            val bitmap = decodeDownsampledBitmapFromUri(context, uri, MAX_OCR_LONGEST_SIDE)
            if (bitmap == null) {
                emitResult("error", null, SHARE_IMAGE_READ_ERROR)
                return
            }
            if (!isStillCurrent()) {
                bitmap.recycle()
                return
            }
            val inputImage = try {
                InputImage.fromBitmap(bitmap, rotationDegrees)
            } catch (_: Throwable) {
                bitmap.recycle()
                emitResult("error", null, SHARE_IMAGE_READ_ERROR)
                return
            }
            val recognizer = TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
            try {
                recognizer.process(inputImage)
                    .addOnSuccessListener { recognized ->
                        val combined = ShareIntentExtractor.combineSharedImageText(
                            caption = caption,
                            ocrText = recognized.text,
                        )
                        if (combined != null) {
                            emitResult("ready", combined, null)
                        } else {
                            emitResult("error", null, SHARE_IMAGE_EMPTY_OCR_ERROR)
                        }
                    }
                    .addOnFailureListener { error ->
                        Log.w(TAG, "SHARE_OCR_FAILED: ${error.message}")
                        emitResult("error", null, SHARE_IMAGE_READ_ERROR)
                    }
                    .addOnCompleteListener {
                        recognizer.close()
                        bitmap.recycle()
                    }
            } catch (error: Throwable) {
                Log.w(TAG, "SHARE_OCR_THROW: ${error.message}")
                recognizer.close()
                bitmap.recycle()
                emitResult("error", null, SHARE_IMAGE_READ_ERROR)
            }
        }

        internal fun readExifRotationDegrees(context: Context, uri: Uri): Int {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return 0
            return runCatching {
                context.contentResolver.openInputStream(uri)?.use { stream ->
                    val exif = ExifInterface(stream)
                    when (exif.getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)) {
                        ExifInterface.ORIENTATION_ROTATE_90 -> 90
                        ExifInterface.ORIENTATION_ROTATE_180 -> 180
                        ExifInterface.ORIENTATION_ROTATE_270 -> 270
                        else -> 0
                    }
                } ?: 0
            }.getOrDefault(0)
        }

        internal fun decodeDownsampledBitmapFromUri(
            context: Context,
            uri: Uri,
            maxLongestSide: Int = MAX_OCR_LONGEST_SIDE,
        ): Bitmap? {
            if (!ShareIntentExtractor.isSafeSharedImageUri(uri, context.packageName)) {
                return null
            }
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            val decodedBounds = runCatching {
                context.contentResolver.openInputStream(uri)?.use { stream ->
                    BitmapFactory.decodeStream(stream, null, bounds)
                    true
                } ?: false
            }.getOrDefault(false)
            if (!decodedBounds || bounds.outWidth <= 0 || bounds.outHeight <= 0) {
                return null
            }

            var sampleSize = 1
            val longestSide = maxOf(bounds.outWidth, bounds.outHeight)
            while (longestSide.toLong() > maxLongestSide.toLong() * sampleSize) {
                sampleSize *= 2
            }

            for (attempt in 0..2) {
                val options = BitmapFactory.Options().apply { inSampleSize = sampleSize }
                try {
                    return context.contentResolver.openInputStream(uri)?.use { stream ->
                        BitmapFactory.decodeStream(stream, null, options)
                    }
                } catch (_: OutOfMemoryError) {
                    sampleSize *= 2
                } catch (_: Exception) {
                    return null
                }
            }
            return null
        }
    }
}
