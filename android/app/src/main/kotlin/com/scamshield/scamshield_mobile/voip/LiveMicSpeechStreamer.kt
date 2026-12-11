package com.scamshield.scamshield_mobile.voip

import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.util.Log

object LiveMicSpeechStreamer {
    private const val TAG = "ScamShieldVoip"
    private val mainHandler = Handler(Looper.getMainLooper())

    @Volatile
    private var listening: Boolean = false

    @Volatile
    private var lastTranscript: String = ""

    @Volatile
    private var lastStatus: String = "Chưa bật nghe micro"

    private var recognizer: SpeechRecognizer? = null
    private var sessionStartMs: Long = 0L

    fun start(context: Context) {
        val appContext = context.applicationContext
        mainHandler.post {
            if (!SpeechRecognizer.isRecognitionAvailable(appContext)) {
                lastStatus = "Thiết bị không có dịch vụ Google Speech Recognition."
                Log.w(TAG, "STT_UNAVAILABLE")
                return@post
            }
            stopInternal()
            listening = true
            sessionStartMs = System.currentTimeMillis()
            lastStatus = "Đang nghe micro tiếng Việt (vi-VN)..."
            startCycle(appContext)
        }
    }

    fun stop() {
        mainHandler.post {
            stopInternal()
            lastStatus = "Đã dừng nghe micro"
        }
    }

    fun status(): Map<String, Any?> = mapOf(
        "micSttListening" to listening,
        "lastTranscript" to lastTranscript,
        "micSttStatus" to lastStatus,
    )

    private fun startCycle(appContext: Context) {
        if (!listening) return
        val sr = SpeechRecognizer.createSpeechRecognizer(appContext)
        recognizer = sr
        sr.setRecognitionListener(
            object : RecognitionListener {
                override fun onReadyForSpeech(params: Bundle?) {
                    lastStatus = "Đang nghe tiếng Việt (vi-VN)..."
                }

                override fun onBeginningOfSpeech() {}
                override fun onRmsChanged(rmsdB: Float) {}
                override fun onBufferReceived(buffer: ByteArray?) {}
                override fun onEndOfSpeech() {}

                override fun onPartialResults(partialResults: Bundle?) {
                    val text = partialResults
                        ?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                        ?.firstOrNull()
                        ?.trim()
                        .orEmpty()
                    if (text.isNotEmpty()) {
                        lastTranscript = text
                    }
                }

                override fun onResults(results: Bundle?) {
                    val text = results
                        ?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                        ?.firstOrNull()
                        ?.trim()
                        .orEmpty()
                    if (text.isNotEmpty()) {
                        lastTranscript = text
                        val elapsedSec = maxOf(0.5, (System.currentTimeMillis() - sessionStartMs) / 1000.0)
                        Log.i(TAG, "STT_RESULT ts_s=$elapsedSec text=$text")
                        VoiceStreamClient.sendAudioAndTranscript(text, elapsedSec)
                        CallHistoryStore.append(
                            appContext,
                            CallHistoryEntry(
                                timestampMs = System.currentTimeMillis(),
                                number = "Mic STT (vi-VN)",
                                state = "TRANSCRIPT",
                                durationSec = elapsedSec.toLong(),
                                transcriptPreview = text,
                                verdict = "SENT_TO_P3",
                            ),
                        )
                    }
                    restartCycle(appContext, delayMs = 300L)
                }

                override fun onError(error: Int) {
                    val msg = when (error) {
                        SpeechRecognizer.ERROR_AUDIO -> "Lỗi micro (Android có thể đang khóa mic trong cuộc gọi SIM)."
                        SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> "Thiếu quyền RECORD_AUDIO."
                        SpeechRecognizer.ERROR_NO_MATCH -> "Không nhận diện được lời nói, đang nghe tiếp..."
                        SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> "Im lặng, đang nghe tiếp..."
                        else -> "Lỗi STT mã $error, đang thử lại..."
                    }
                    lastStatus = msg
                    Log.w(TAG, "STT_ERROR code=$error msg=$msg")
                    if (error == SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS) {
                        stopInternal()
                    } else {
                        restartCycle(appContext, delayMs = 800L)
                    }
                }

                override fun onEvent(eventType: Int, params: Bundle?) {}
            },
        )

        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            putExtra(RecognizerIntent.EXTRA_LANGUAGE, "vi-VN")
            putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
            putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
        }
        sr.startListening(intent)
    }

    private fun restartCycle(appContext: Context, delayMs: Long) {
        if (!listening) return
        recognizer?.destroy()
        recognizer = null
        mainHandler.postDelayed({ startCycle(appContext) }, delayMs)
    }

    private fun stopInternal() {
        listening = false
        try {
            recognizer?.stopListening()
            recognizer?.destroy()
        } catch (_: Exception) {
        }
        recognizer = null
    }
}
