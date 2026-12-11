package com.scamshield.scamshield_mobile.voip

import android.content.Context
import android.os.SystemClock
import android.util.Log
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import org.json.JSONObject
import java.util.Collections
import java.util.concurrent.TimeUnit

object VoiceStreamClient {
    private const val TAG = "ScamShieldVoip"
    private const val DEFAULT_WS_URL = "ws://10.0.2.2:8090/ws/voice-stream"

    private val client = OkHttpClient.Builder()
        .readTimeout(0, TimeUnit.MILLISECONDS)
        .connectTimeout(10, TimeUnit.SECONDS)
        .build()

    @Volatile
    private var activeSocket: WebSocket? = null

    @Volatile
    private var connected: Boolean = false

    @Volatile
    private var lastUrl: String = DEFAULT_WS_URL

    @Volatile
    private var lastRenderLatencyMs: Long = -1L

    private val events: MutableList<Map<String, Any?>> = Collections.synchronizedList(ArrayList())

    fun startSession(
        context: Context,
        wsUrl: String = DEFAULT_WS_URL,
        callId: String = "android-voip-${System.currentTimeMillis()}",
    ) {
        stopSession(context)
        val appContext = context.applicationContext
        lastUrl = wsUrl.trim().ifEmpty { DEFAULT_WS_URL }
        val request = Request.Builder().url(lastUrl).build()

        activeSocket = client.newWebSocket(
            request,
            object : WebSocketListener() {
                override fun onOpen(webSocket: WebSocket, response: Response) {
                    connected = true
                    Log.i(TAG, "WS_CONNECTED url=$lastUrl call_id=$callId")
                    val startPayload = JSONObject().apply {
                        put("type", "start")
                        put("call_id", callId)
                        put("poll_interval_s", 2.0)
                    }
                    webSocket.send(startPayload.toString())
                }

                override fun onMessage(webSocket: WebSocket, text: String) {
                    val receivedElapsedMs = SystemClock.elapsedRealtime()
                    val event = VoiceEventParser.parse(text) ?: return
                    events.add(0, event.toMap())
                    if (events.size > 30) {
                        events.removeAt(events.lastIndex)
                    }
                    Log.i(
                        TAG,
                        "WS_EVENT type=${event.type} verdict=${event.verdict} tier1_ms=${event.tier1LatencyMs}",
                    )
                    if (event.type == "verdict" && event.isScamRisk()) {
                        CallHistoryStore.append(
                            appContext,
                            CallHistoryEntry(
                                timestampMs = System.currentTimeMillis(),
                                number = event.callId.ifEmpty { "VoIP" },
                                state = "ALERT",
                                durationSec = 0L,
                                transcriptPreview = event.evidence.joinToString(", "),
                                verdict = event.verdict,
                            ),
                        )
                        ScamAlertOverlay.show(appContext, event, receivedElapsedMs) { renderMs ->
                            lastRenderLatencyMs = renderMs
                        }
                    }
                }

                override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                    connected = false
                    Log.e(TAG, "WS_FAILURE: ${t.message}", t)
                }

                override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
                    connected = false
                    Log.i(TAG, "WS_CLOSED code=$code reason=$reason")
                }
            },
        )
    }

    fun sendAudioAndTranscript(transcript: String, tsSeconds: Double = 2.0) {
        val ws = activeSocket ?: return
        // Send 5 x 20ms PCM16 silence/tone frames (640 bytes each) to prove binary streaming
        val frame = ByteArray(640) { idx -> if (idx % 2 == 0) 0x20 else 0x04 }
        repeat(5) {
            ws.send(ByteString.of(*frame))
        }
        val payload = JSONObject().apply {
            put("type", "transcript")
            put("ts_s", tsSeconds)
            put("text", transcript)
            put("force_eval", true)
        }
        ws.send(payload.toString())
    }

    fun stopSession(context: Context) {
        val ws = activeSocket
        activeSocket = null
        connected = false
        if (ws != null) {
            try {
                ws.send(JSONObject().apply { put("type", "stop") }.toString())
                ws.close(1000, "Session stopped")
            } catch (_: Exception) {
            }
        }
        ScamAlertOverlay.dismiss(context)
        LiveMicSpeechStreamer.stop()
    }

    fun status(): Map<String, Any?> = mapOf(
        "connected" to connected,
        "wsUrl" to lastUrl,
        "overlayShowing" to ScamAlertOverlay.isShowing(),
        "lastRenderLatencyMs" to lastRenderLatencyMs,
        "events" to ArrayList(events),
    )

    fun clearEvents() {
        events.clear()
        lastRenderLatencyMs = -1L
    }
}
