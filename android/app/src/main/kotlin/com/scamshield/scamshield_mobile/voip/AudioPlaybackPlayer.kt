package com.scamshield.scamshield_mobile.voip

import android.content.Context
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.net.Uri
import android.util.Log
import java.io.File

object AudioPlaybackPlayer {
    private const val TAG = "ScamShieldPostCall"
    private var player: MediaPlayer? = null

    @Volatile
    private var currentUri: String? = null

    @Synchronized
    fun play(context: Context, uriString: String, filenameFallback: String? = null): Boolean {
        val resolved = resolvePlayableUri(context, uriString, filenameFallback) ?: return false
        stop()
        return try {
            val mp = MediaPlayer().apply {
                setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                        .build(),
                )
                if (resolved.scheme == "file") {
                    setDataSource(File(resolved.path ?: "").absolutePath)
                } else {
                    setDataSource(context.applicationContext, resolved)
                }
                setOnCompletionListener {
                    stop()
                }
                setOnErrorListener { _, what, extra ->
                    Log.e(TAG, "PLAYBACK_ERROR what=$what extra=$extra uri=$resolved")
                    stop()
                    true
                }
                prepare()
                start()
            }
            player = mp
            currentUri = uriString.ifBlank { resolved.toString() }
            Log.i(TAG, "PLAYBACK_START uri=$resolved")
            true
        } catch (error: Exception) {
            Log.e(TAG, "PLAYBACK_FAILED uri=$resolved: ${error.message}", error)
            stop()
            false
        }
    }

    @Synchronized
    fun stop() {
        try {
            player?.stop()
        } catch (_: Exception) {
        }
        try {
            player?.release()
        } catch (_: Exception) {
        }
        player = null
        currentUri = null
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
