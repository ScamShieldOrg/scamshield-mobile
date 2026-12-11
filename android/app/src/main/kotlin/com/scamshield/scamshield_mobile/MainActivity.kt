package com.scamshield.scamshield_mobile

import android.Manifest
import android.app.Activity
import android.app.role.RoleManager
import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import com.scamshield.scamshield_mobile.call.CallScreeningStore
import com.scamshield.scamshield_mobile.voip.AnalyzedCallStore
import com.scamshield.scamshield_mobile.voip.AudioPlaybackPlayer
import com.scamshield.scamshield_mobile.voip.PostCallAnalysisClient
import com.scamshield.scamshield_mobile.voip.PostCallConfigStore
import com.scamshield.scamshield_mobile.voip.RecordingFolderScanner
import com.scamshield.scamshield_mobile.watcher.IncomingMessage
import com.scamshield.scamshield_mobile.watcher.MessageChannelSource
import com.scamshield.scamshield_mobile.watcher.ScamCheckBackgroundClient
import com.scamshield.scamshield_mobile.watcher.ScamNotificationListener
import com.scamshield.scamshield_mobile.watcher.WatcherStore
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream

class MainActivity : FlutterActivity() {
    private var pickerResult: MethodChannel.Result? = null
    private var folderPickerResult: MethodChannel.Result? = null
    private var callAnalysisEventSink: EventChannel.EventSink? = null
    private var pendingOpenCallRecordId: String? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private val storeChangeListener: () -> Unit = {
        mainHandler.post { callAnalysisEventSink?.success("records_changed") }
    }
    private val pickerRequest = 4101
    private val folderPickerRequest = 4106

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "scamshield/evidence_ocr")
            .setMethodCallHandler { call, result ->
                if (call.method != "scan") {
                    result.notImplemented()
                } else {
                    val bytes = call.arguments as? ByteArray
                    if (bytes == null) result.error("ocr", "Missing image", null)
                    else scanEvidence(bytes, result)
                }
            }
        val guestSession = getSharedPreferences("guest_session", MODE_PRIVATE)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "scamshield/guest_session")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "read" -> result.success(guestSession.getString("token", null))
                    "write" -> {
                        guestSession.edit().putString("token", call.arguments as String).apply()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "scamshield/evidence_file")
            .setMethodCallHandler { call, result ->
                val url = (call.arguments as? String)?.let(Uri::parse)
                when {
                    call.method != "open" -> result.notImplemented()
                    url == null || url.scheme !in listOf("http", "https") -> result.success(false)
                    else -> try {
                        startActivity(Intent(Intent.ACTION_VIEW, url))
                        result.success(true)
                    } catch (_: android.content.ActivityNotFoundException) {
                        result.success(false)
                    }
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "scamshield/privacy_reference")
            .setMethodCallHandler { call, result ->
                if (call.method != "open") {
                    result.notImplemented()
                } else {
                    try {
                        startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://csrc.nist.gov/pubs/sp/800/122/final")))
                        result.success(true)
                    } catch (_: android.content.ActivityNotFoundException) {
                        result.success(false)
                    }
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "scamshield/report_evidence")
            .setMethodCallHandler { call, result ->
                when {
                    call.method != "pick" -> result.notImplemented()
                    pickerResult != null -> result.error("busy", "Đang chọn tệp.", null)
                    else -> {
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                            putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("image/png", "image/jpeg", "application/pdf"))
                        }
                        try {
                            pickerResult = result
                            startActivityForResult(intent, pickerRequest)
                        } catch (error: Exception) {
                            pickerResult = null
                            result.error("picker", "Không mở được trình chọn tệp.", null)
                        }
                    }
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "scamshield/message_watcher")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getStatus" -> {
                        val config = WatcherStore.loadConfig(this)
                        result.success(
                            mapOf(
                                "enabled" to config.enabled,
                                "apiBaseUrl" to config.apiBaseUrl,
                                "smsPrefixes" to config.smsPrefixes,
                                "zaloWhitelist" to config.zaloWhitelist,
                                "smsPermissionGranted" to hasSmsPermissions(),
                                "notificationPermissionGranted" to hasNotificationPermission(),
                                "notificationListenerEnabled" to isNotificationListenerEnabled(),
                            ),
                        )
                    }

                    "saveConfig" -> {
                        val args = call.arguments as? Map<*, *>
                        if (args == null) {
                            result.error("args", "Missing config payload", null)
                        } else {
                            val enabled = args["enabled"] as? Boolean ?: true
                            val apiBaseUrl = args["apiBaseUrl"] as? String ?: "http://10.0.2.2:8080/api"
                            val smsPrefixes = (args["smsPrefixes"] as? List<*>)?.mapNotNull { it?.toString() } ?: emptyList()
                            val zaloWhitelist = (args["zaloWhitelist"] as? List<*>)?.mapNotNull { it?.toString() } ?: emptyList()
                            WatcherStore.saveConfig(this, enabled, apiBaseUrl, smsPrefixes, zaloWhitelist)
                            result.success(true)
                        }
                    }

                    "requestRuntimePermissions" -> {
                        val requested = mutableListOf(
                            Manifest.permission.RECEIVE_SMS,
                            Manifest.permission.READ_SMS,
                        )
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            requested.add(Manifest.permission.POST_NOTIFICATIONS)
                        }
                        ActivityCompat.requestPermissions(this, requested.toTypedArray(), 4102)
                        result.success(true)
                    }

                    "openNotificationListenerSettings" -> {
                        try {
                            startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }

                    "getLogs" -> result.success(WatcherStore.readLogs(this))

                    "clearLogs" -> {
                        WatcherStore.clearLogs(this)
                        result.success(true)
                    }

                    "simulateIncoming" -> {
                        val args = call.arguments as? Map<*, *>
                        val sourceName = (args?.get("source") as? String ?: "ZALO").uppercase()
                        val source = if (sourceName == "SMS") MessageChannelSource.SMS else MessageChannelSource.ZALO
                        val sender = args?.get("sender") as? String ?: "Nguoi la"
                        val body = args?.get("body") as? String ?: ""
                        val isGroupSummary = args?.get("isGroupSummary") as? Boolean ?: false
                        ScamCheckBackgroundClient.processIncoming(
                            context = applicationContext,
                            message = IncomingMessage(
                                source = source,
                                sender = sender,
                                body = body,
                                receivedAtMs = System.currentTimeMillis(),
                            ),
                            isGroupSummary = isGroupSummary,
                            receivedElapsedMs = SystemClock.elapsedRealtime(),
                        )
                        result.success(true)
                    }

                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "scamshield/call_screening")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getStatus" -> {
                        val config = CallScreeningStore.loadConfig(this)
                        result.success(
                            mapOf(
                                "enabled" to config.enabled,
                                "blacklist" to config.blacklist,
                                "callScreeningRoleHeld" to hasCallScreeningRole(),
                                "notificationPermissionGranted" to hasNotificationPermission(),
                            ),
                        )
                    }

                    "saveConfig" -> {
                        val args = call.arguments as? Map<*, *>
                        if (args == null) {
                            result.error("args", "Missing config payload", null)
                        } else {
                            val enabled = args["enabled"] as? Boolean ?: true
                            val blacklist = (args["blacklist"] as? List<*>)?.mapNotNull { it?.toString() } ?: emptyList()
                            CallScreeningStore.saveConfig(this, enabled, blacklist)
                            result.success(true)
                        }
                    }

                    "requestCallScreeningRole" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                            val roleManager = getSystemService(RoleManager::class.java)
                            if (roleManager != null && roleManager.isRoleAvailable(RoleManager.ROLE_CALL_SCREENING)) {
                                startActivityForResult(roleManager.createRequestRoleIntent(RoleManager.ROLE_CALL_SCREENING), 4103)
                                result.success(true)
                            } else {
                                result.success(false)
                            }
                        } else {
                            result.success(false)
                        }
                    }

                    "requestNotificationPermission" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.POST_NOTIFICATIONS), 4104)
                        }
                        result.success(true)
                    }

                    "getLogs" -> result.success(CallScreeningStore.readLogs(this))

                    "clearLogs" -> {
                        CallScreeningStore.clearLogs(this)
                        result.success(true)
                    }

                    else -> result.notImplemented()
                }
            }
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "scamshield/call_analysis_events")
            .setStreamHandler(
                object : EventChannel.StreamHandler {
                    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                        callAnalysisEventSink = events
                    }

                    override fun onCancel(arguments: Any?) {
                        callAnalysisEventSink = null
                    }
                },
            )
        AnalyzedCallStore.addListener(storeChangeListener)
        AudioPlaybackPlayer.onStateChanged = {
            mainHandler.post { callAnalysisEventSink?.success("playback_changed") }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "scamshield/voip_shield")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getStatus" -> {
                        val config = PostCallConfigStore.load(this)
                        val screeningConfig = CallScreeningStore.loadConfig(this)
                        result.success(
                            mapOf(
                                "autoSyncEnabled" to config.autoSyncEnabled,
                                "apiBaseUrl" to config.apiBaseUrl,
                                "recordingTreeUri" to config.recordingTreeUri,
                                "lastScanStatus" to config.lastScanStatus,
                                "phoneStatePermissionGranted" to (ContextCompat.checkSelfPermission(this, Manifest.permission.READ_PHONE_STATE) == PackageManager.PERMISSION_GRANTED),
                                "callLogPermissionGranted" to (ContextCompat.checkSelfPermission(this, Manifest.permission.READ_CALL_LOG) == PackageManager.PERMISSION_GRANTED),
                                "audioPermissionGranted" to hasAudioPermission(),
                                "notificationPermissionGranted" to hasNotificationPermission(),
                                "analyzedCalls" to AnalyzedCallStore.readAll(this),
                                "playbackState" to AudioPlaybackPlayer.getState(),
                                "blacklistedNumbers" to screeningConfig.blacklist,
                            ),
                        )
                    }

                    "playAudio" -> {
                        val args = call.arguments as? Map<*, *>
                        val recordId = args?.get("recordId") as? String ?: ""
                        val uri = args?.get("audioUri") as? String ?: ""
                        val filename = args?.get("filename") as? String
                        val speed = (args?.get("speed") as? Number)?.toFloat() ?: 1.0f
                        result.success(AudioPlaybackPlayer.play(this, recordId, uri, filename, speed))
                    }

                    "pauseAudio" -> result.success(AudioPlaybackPlayer.pause())

                    "resumeAudio" -> result.success(AudioPlaybackPlayer.resume())

                    "seekAudio" -> {
                        val args = call.arguments as? Map<*, *>
                        val pos = (args?.get("positionMs") as? Number)?.toInt() ?: 0
                        result.success(AudioPlaybackPlayer.seekTo(pos))
                    }

                    "setAudioSpeed" -> {
                        val args = call.arguments as? Map<*, *>
                        val speed = (args?.get("speed") as? Number)?.toFloat() ?: 1.0f
                        result.success(AudioPlaybackPlayer.setSpeed(speed))
                    }

                    "getPlaybackState" -> result.success(AudioPlaybackPlayer.getState())

                    "stopAudio" -> {
                        AudioPlaybackPlayer.stop()
                        result.success(AudioPlaybackPlayer.getState())
                    }

                    "saveConfig" -> {
                        val args = call.arguments as? Map<*, *>
                        val enabled = args?.get("autoSyncEnabled") as? Boolean ?: true
                        val apiBaseUrl = args?.get("apiBaseUrl") as? String ?: ""
                        PostCallConfigStore.save(this, enabled, apiBaseUrl)
                        result.success(true)
                    }

                    "setAuthToken" -> {
                        val args = call.arguments as? Map<*, *>
                        val token = args?.get("token") as? String
                        val apiBaseUrl = args?.get("apiBaseUrl") as? String
                        PostCallConfigStore.saveAuthToken(applicationContext, token)
                        if (!apiBaseUrl.isNullOrBlank()) {
                            PostCallConfigStore.saveDefaultApiBaseUrl(applicationContext, apiBaseUrl)
                            WatcherStore.saveDefaultApiBaseUrl(applicationContext, apiBaseUrl)
                        }
                        result.success(true)
                    }

                    "uploadWithTranscript" -> {
                        val args = call.arguments as? Map<*, *>
                        val id = args?.get("id") as? String ?: ""
                        val transcript = args?.get("transcript") as? String ?: ""
                        if (id.isNotBlank() && transcript.isNotBlank()) {
                            PostCallAnalysisClient.uploadWithTranscriptAsync(applicationContext, id, transcript)
                        }
                        result.success(true)
                    }

                    "requestPostCallPermissions" -> {
                        val requested = mutableListOf(
                            Manifest.permission.READ_PHONE_STATE,
                            Manifest.permission.READ_CALL_LOG,
                        )
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            requested.add(Manifest.permission.READ_MEDIA_AUDIO)
                            requested.add(Manifest.permission.POST_NOTIFICATIONS)
                        } else {
                            requested.add(Manifest.permission.READ_EXTERNAL_STORAGE)
                        }
                        ActivityCompat.requestPermissions(this, requested.toTypedArray(), 4105)
                        result.success(true)
                    }

                    "pickRecordingFolder" -> {
                        if (folderPickerResult != null) {
                            result.error("busy", "Đang chọn thư mục.", null)
                        } else {
                            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                                addFlags(
                                    Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                        Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or
                                        Intent.FLAG_GRANT_PREFIX_URI_PERMISSION,
                                )
                                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                    putExtra(
                                        DocumentsContract.EXTRA_INITIAL_URI,
                                        RecordingFolderScanner.oemInitialDocumentUri(Build.MANUFACTURER),
                                    )
                                }
                            }
                            folderPickerResult = result
                            startActivityForResult(intent, folderPickerRequest)
                        }
                    }

                    "clearRecordingFolder" -> {
                        PostCallConfigStore.saveRecordingTreeUri(applicationContext, "")
                        PostCallConfigStore.updateLastStatus(applicationContext, "Đã chuyển về chế độ tự động tìm qua MediaStore.")
                        result.success(true)
                    }

                    "scanLatestNow" -> {
                        PostCallAnalysisClient.scanAndAnalyzeAsync(
                            context = applicationContext,
                            trigger = null,
                            delayBeforeScanMs = 0L,
                        )
                        result.success(true)
                    }

                    "retryAnalysis" -> {
                        val args = call.arguments as? Map<*, *>
                        val id = args?.get("id") as? String ?: ""
                        if (id.isNotBlank()) {
                            PostCallAnalysisClient.retryAnalysisAsync(applicationContext, id)
                        }
                        result.success(true)
                    }

                    "deleteAnalyzedCall" -> {
                        val args = call.arguments as? Map<*, *>
                        val id = args?.get("id") as? String ?: ""
                        result.success(AnalyzedCallStore.deleteById(this, id))
                    }

                    "clearAnalyzedCalls" -> {
                        AnalyzedCallStore.clear(this)
                        result.success(true)
                    }

                    "consumePendingOpenCallId" -> {
                        val pending = pendingOpenCallRecordId
                        pendingOpenCallRecordId = null
                        result.success(pending)
                    }

                    "toggleBlacklistNumber" -> {
                        val args = call.arguments as? Map<*, *>
                        val raw = (args?.get("number") as? String)?.trim().orEmpty()
                        val digits = raw.filter { it.isDigit() }
                        if (digits.isEmpty()) {
                            result.success(false)
                        } else {
                            val current = CallScreeningStore.loadConfig(this)
                            val exists = current.blacklist.any { it.filter { c -> c.isDigit() } == digits }
                            val updated = if (exists) {
                                current.blacklist.filterNot { it.filter { c -> c.isDigit() } == digits }
                            } else {
                                current.blacklist + raw
                            }
                            CallScreeningStore.saveConfig(this, current.enabled, updated)
                            result.success(!exists)
                        }
                    }

                    else -> result.notImplemented()
                }
            }
        handleNotificationIntent(intent)
        handleProtoVoipIntent(intent)
    }

    override fun onDestroy() {
        AnalyzedCallStore.removeListener(storeChangeListener)
        AudioPlaybackPlayer.onStateChanged = null
        AudioPlaybackPlayer.stop()
        super.onDestroy()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleNotificationIntent(intent)
        handleProtoVoipIntent(intent)
    }

    private fun handleNotificationIntent(intent: Intent?) {
        val recordId = intent?.getStringExtra(PostCallAnalysisClient.EXTRA_OPEN_CALL_RECORD_ID)
            ?.trim()
            .orEmpty()
        if (recordId.isEmpty()) return
        if (callAnalysisEventSink != null) {
            pendingOpenCallRecordId = null
            mainHandler.post { callAnalysisEventSink?.success("open_call_detail:$recordId") }
        } else {
            pendingOpenCallRecordId = recordId
        }
    }

    private fun handleProtoVoipIntent(intent: Intent?) {
        val action = intent?.getStringExtra("proto_r2_action") ?: return
        when (action) {
            "set_test_folder" -> {
                val path = intent.getStringExtra("folder_path")
                    ?: getExternalFilesDir("call_recordings")?.absolutePath
                    ?: return
                java.io.File(path).mkdirs()
                PostCallConfigStore.saveRecordingTreeUri(applicationContext, path)
                intent.getStringExtra("api_base_url")?.let { url ->
                    PostCallConfigStore.save(applicationContext, true, url)
                }
            }
            "scan_now" -> {
                PostCallAnalysisClient.scanAndAnalyzeAsync(
                    context = applicationContext,
                    trigger = null,
                    delayBeforeScanMs = 0L,
                )
            }
            "auto_scan_test" -> {
                PostCallConfigStore.saveRecordingTreeUri(applicationContext, "")
                intent.getStringExtra("api_base_url")?.let { url ->
                    PostCallConfigStore.save(applicationContext, true, url)
                }
                PostCallAnalysisClient.scanAndAnalyzeAsync(
                    context = applicationContext,
                    trigger = null,
                    delayBeforeScanMs = 0L,
                )
            }
            "set_api_url" -> {
                intent.getStringExtra("api_base_url")?.let { url ->
                    val current = PostCallConfigStore.load(applicationContext)
                    PostCallConfigStore.save(applicationContext, current.autoSyncEnabled, url)
                    PostCallConfigStore.updateLastStatus(applicationContext, "Đã cập nhật URL máy chủ: $url")
                }
            }
            "retry_latest_failed" -> {
                val latestFailed = AnalyzedCallStore.readAll(applicationContext)
                    .firstOrNull { it["status"] == "FAILED" }
                    ?.get("id") as? String
                if (!latestFailed.isNullOrBlank()) {
                    PostCallAnalysisClient.retryAnalysisAsync(applicationContext, latestFailed)
                }
            }
        }
    }

    private fun hasAudioPermission(): Boolean {
        val perm = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            Manifest.permission.READ_MEDIA_AUDIO
        } else {
            Manifest.permission.READ_EXTERNAL_STORAGE
        }
        return ContextCompat.checkSelfPermission(this, perm) == PackageManager.PERMISSION_GRANTED
    }

    private fun hasCallScreeningRole(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return false
        val roleManager = getSystemService(RoleManager::class.java) ?: return false
        return roleManager.isRoleHeld(RoleManager.ROLE_CALL_SCREENING)
    }

    private fun hasSmsPermissions(): Boolean {
        val receive = ContextCompat.checkSelfPermission(this, Manifest.permission.RECEIVE_SMS) == PackageManager.PERMISSION_GRANTED
        val read = ContextCompat.checkSelfPermission(this, Manifest.permission.READ_SMS) == PackageManager.PERMISSION_GRANTED
        return receive && read
    }

    private fun hasNotificationPermission(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return true
        return ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
    }

    private fun isNotificationListenerEnabled(): Boolean {
        val enabledListeners = Settings.Secure.getString(contentResolver, "enabled_notification_listeners") ?: return false
        val expected = ComponentName(this, ScamNotificationListener::class.java).flattenToString()
        return enabledListeners.split(":").any { it.equals(expected, ignoreCase = true) }
    }

    private fun scanEvidence(bytes: ByteArray, result: MethodChannel.Result) {
        Thread {
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
            if (bounds.outWidth <= 0 || bounds.outHeight <= 0) {
                runOnUiThread { result.error("ocr", "Invalid image", null) }
                return@Thread
            }
            var sampleSize = 1
            val longestSide = maxOf(bounds.outWidth, bounds.outHeight)
            while (longestSide.toLong() > 4096L * sampleSize) sampleSize *= 2
            val options = BitmapFactory.Options().apply { inSampleSize = sampleSize }
            val bitmap = try {
                BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)
            } catch (_: OutOfMemoryError) {
                runOnUiThread { result.error("ocr", "Not enough memory to decode image", null) }
                return@Thread
            }
            if (bitmap == null) {
                runOnUiThread { result.error("ocr", "Invalid image", null) }
                return@Thread
            }
            val recognizer = TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
            recognizer.process(InputImage.fromBitmap(bitmap, 0))
                .addOnSuccessListener { recognized ->
                    result.success(recognized.textBlocks.flatMap { block ->
                        block.lines.map { line ->
                            line.elements.mapNotNull { word ->
                                word.boundingBox?.let { box ->
                                    listOf(word.text, box.left.toDouble() / bitmap.width,
                                        box.top.toDouble() / bitmap.height, box.right.toDouble() / bitmap.width,
                                        box.bottom.toDouble() / bitmap.height)
                                }
                            }
                        }
                    })
                }
                .addOnFailureListener { result.error("ocr", "Text recognition failed", null) }
                .addOnCompleteListener {
                    recognizer.close()
                    bitmap.recycle()
                }
        }.start()
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == folderPickerRequest) {
            val result = folderPickerResult ?: return
            folderPickerResult = null
            val uri = data?.data
            if (resultCode != Activity.RESULT_OK || uri == null) {
                result.success(null)
                return
            }
            try {
                contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
            } catch (_: SecurityException) {
            }
            PostCallConfigStore.saveRecordingTreeUri(applicationContext, uri.toString())
            PostCallConfigStore.updateLastStatus(applicationContext, "Đã gắn thư mục ghi âm cuộc gọi.")
            result.success(uri.toString())
            return
        }
        if (requestCode != pickerRequest) return
        val result = pickerResult ?: return
        pickerResult = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null)
            return
        }
        Thread {
            try {
                val name = contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                    ?.use { if (it.moveToFirst()) it.getString(0) else null }
                    ?: throw IllegalArgumentException()
                val bytes = contentResolver.openInputStream(uri)?.use { input ->
                    val output = ByteArrayOutputStream()
                    val chunk = ByteArray(8192)
                    while (true) {
                        val size = input.read(chunk)
                        if (size < 0) break
                        if (output.size() + size > 5 * 1024 * 1024) {
                            throw IllegalArgumentException()
                        }
                        output.write(chunk, 0, size)
                    }
                    output.toByteArray()
                } ?: throw IllegalArgumentException()
                runOnUiThread { result.success(mapOf("name" to name, "bytes" to bytes)) }
            } catch (error: Exception) {
                runOnUiThread { result.error("file", "Không đọc được tệp hoặc tệp vượt quá 5 MB.", null) }
            }
        }.start()
    }
}
