package com.scamshield.scamshield_mobile.voip

import android.content.Context
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.media.PlaybackParams
import android.net.Uri
import android.os.Build
import android.util.Log
import java.io.File

object AudioPlaybackPlayer {
    private const val TAG = "ScamShieldPostCall"
    private var player: MediaPlayer? = null
    private var preparingPlayer: MediaPlayer? = null
    private var currentRecordId: String? = null
    private var currentUri: String? = null
    private var isPausedState: Boolean = false
    private var currentSpeed: Float = 1.0f
    private var failedRecordId: String? = null

    @Volatile
    var onStateChanged: (() -> Unit)? = null

    @Synchronized
    fun play(
        context: Context,
        recordId: String,
        uriString: String,
        filenameFallback: String? = null,
        speed: Float = currentSpeed,
    ): Map<String, Any?> {
        val resolved = resolvePlayableUri(context, uriString, filenameFallback)
        if (resolved == null) {
            return getState() + ("error" to "Không tìm thấy file ghi âm gốc.")
        }
        stopInternal(notify = false)
        var localPlayer: MediaPlayer? = null
        return try {
            val clampedSpeed = speed.coerceIn(0.5f, 2.5f)
            val mp = MediaPlayer()
            localPlayer = mp
            mp.setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build(),
            )
            if (resolved.scheme == "file") {
                mp.setDataSource(File(resolved.path ?: "").absolutePath)
            } else {
                mp.setDataSource(context.applicationContext, resolved)
            }
            mp.setOnPreparedListener { startPrepared(recordId, it) }
            mp.setOnCompletionListener { completed ->
                synchronized(this) {
                    if (player === completed) stop()
                }
            }
            mp.setOnErrorListener { _, what, extra ->
                Log.e(TAG, "PLAYBACK_ERROR what=$what extra=$extra")
                failPlayback(recordId, mp)
                true
            }
            preparingPlayer = mp
            localPlayer = null
            currentRecordId = recordId
            currentUri = uriString.ifBlank { resolved.toString() }
            isPausedState = false
            currentSpeed = clampedSpeed
            mp.prepareAsync()
            onStateChanged?.invoke()
            getState() + ("ok" to true)
        } catch (error: Exception) {
            releasePlayerQuietly(localPlayer)
            Log.e(TAG, "PLAYBACK_FAILED: ${error.javaClass.simpleName}")
            stop()
            getState() + ("ok" to false) + ("error" to (error.message ?: "Không phát được file ghi âm."))
        }
    }

    @Synchronized
    private fun startPrepared(recordId: String, source: MediaPlayer) {
        if (preparingPlayer !== source) return
        preparingPlayer = null
        player = source
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && currentSpeed != 1.0f) {
            try {
                source.playbackParams = PlaybackParams().setSpeed(currentSpeed)
            } catch (_: Exception) {
            }
        }
        try {
            source.start()
        } catch (error: Exception) {
            Log.e(TAG, "PLAYBACK_FAILED: ${error.javaClass.simpleName}")
            failPlayback(recordId, source)
            return
        }
        Log.i(TAG, "PLAYBACK_START record=$recordId speed=$currentSpeed")
        onStateChanged?.invoke()
    }

    @Synchronized
    fun pause(): Map<String, Any?> {
        val mp = player ?: return getState()
        return try {
            if (mp.isPlaying) {
                mp.pause()
                isPausedState = true
                onStateChanged?.invoke()
            }
            getState()
        } catch (_: Exception) {
            getState()
        }
    }

    @Synchronized
    fun resume(): Map<String, Any?> {
        val mp = player ?: return getState()
        return try {
            if (!mp.isPlaying) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && currentSpeed != 1.0f) {
                    try {
                        mp.playbackParams = PlaybackParams().setSpeed(currentSpeed)
                    } catch (_: Exception) {
                    }
                }
                mp.start()
                isPausedState = false
                onStateChanged?.invoke()
            }
            getState()
        } catch (_: Exception) {
            getState()
        }
    }

    @Synchronized
    fun seekTo(positionMs: Int): Map<String, Any?> {
        val mp = player ?: return getState()
        return try {
            val target = positionMs.coerceIn(0, maxOf(0, mp.duration))
            mp.seekTo(target)
            onStateChanged?.invoke()
            getState()
        } catch (_: Exception) {
            getState()
        }
    }

    @Synchronized
    fun setSpeed(speed: Float): Map<String, Any?> {
        val clamped = speed.coerceIn(0.5f, 2.5f)
        currentSpeed = clamped
        val mp = player
        if (mp != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            try {
                val wasPlaying = mp.isPlaying
                mp.playbackParams = PlaybackParams().setSpeed(clamped)
                if (!wasPlaying && mp.isPlaying) {
                    mp.pause()
                    isPausedState = true
                }
            } catch (_: Exception) {
            }
        }
        onStateChanged?.invoke()
        return getState()
    }

    @Synchronized
    fun stop() {
        stopInternal(notify = true)
    }

    @Synchronized
    private fun failPlayback(recordId: String, source: MediaPlayer) {
        if (player !== source && preparingPlayer !== source) return
        stopInternal(notify = false)
        failedRecordId = recordId
        onStateChanged?.invoke()
    }

    private fun stopInternal(notify: Boolean) {
        val mp = player ?: preparingPlayer
        preparingPlayer = null
        player = null
        currentRecordId = null
        failedRecordId = null
        currentUri = null
        isPausedState = false
        if (mp != null) {
            releasePlayerQuietly(mp)
        }
        if (notify) {
            onStateChanged?.invoke()
        }
    }

    private fun releasePlayerQuietly(mp: MediaPlayer?) {
        if (mp == null) return
        try {
            mp.setOnPreparedListener(null)
            mp.setOnCompletionListener(null)
            mp.setOnErrorListener(null)
        } catch (_: Exception) {
        }
        try {
            mp.release()
        } catch (_: Exception) {
        }
    }

    @Synchronized
    fun getState(): Map<String, Any?> {
        val mp = player
        val playing = try {
            mp?.isPlaying == true
        } catch (_: Exception) {
            false
        }
        val position = try {
            mp?.currentPosition ?: 0
        } catch (_: Exception) {
            0
        }
        val duration = try {
            mp?.duration ?: 0
        } catch (_: Exception) {
            0
        }
        return mapOf(
            "recordId" to (currentRecordId ?: failedRecordId ?: ""),
            "failed" to (failedRecordId != null),
            "audioUri" to (currentUri ?: ""),
            "isPlaying" to playing,
            "isPaused" to (mp != null && !playing && isPausedState),
            "positionMs" to maxOf(0, position),
            "durationMs" to maxOf(0, duration),
            "speed" to currentSpeed.toDouble(),
        )
    }

    fun playingUri(): String? = currentUri

    private fun resolvePlayableUri(
        context: Context,
        uriString: String,
        filenameFallback: String?,
    ): Uri? {
        if (uriString.isNotBlank()) {
            return Uri.parse(uriString)
        }
        val name = filenameFallback?.trim().orEmpty()
        if (name.isEmpty()) return null
        val match = RecordingFolderScanner.scanMediaStore(context)
            .firstOrNull { it.displayName.equals(name, ignoreCase = true) }
        return match?.let { Uri.parse(it.uriString) }
    }
}
