package com.scamshield.scamshield_mobile

import com.scamshield.scamshield_mobile.sync.ProtectionBridge
import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.OpenableColumns
import android.util.Log
import androidx.core.app.ActivityCompat
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import com.scamshield.scamshield_mobile.call.CallScreeningRepository
import com.scamshield.scamshield_mobile.call.RecentCallLogReader
import com.scamshield.scamshield_mobile.notifications.ScamShieldNotificationPublisher
import com.scamshield.scamshield_mobile.permissions.AndroidPermissionCoordinator
import com.scamshield.scamshield_mobile.permissions.PermissionGrantState
import com.scamshield.scamshield_mobile.share.ShareIntentExtractor
import com.scamshield.scamshield_mobile.share.SharedCheckPayload
import com.scamshield.scamshield_mobile.voip.AnalyzedCallRecord
import com.scamshield.scamshield_mobile.voip.AnalyzedCallStore
import com.scamshield.scamshield_mobile.voip.AudioPlaybackPlayer
import com.scamshield.scamshield_mobile.voip.PostCallAnalysisClient
import com.scamshield.scamshield_mobile.voip.PostCallConfigStore
import com.scamshield.scamshield_mobile.voip.RecordingFolderScanner
import com.scamshield.scamshield_mobile.voip.SelectedRecordingInput
import com.scamshield.scamshield_mobile.watcher.IncomingMessage
import com.scamshield.scamshield_mobile.watcher.MessageChannelSource
import com.scamshield.scamshield_mobile.watcher.NativeSmsBlockIntents
import com.scamshield.scamshield_mobile.watcher.RecentSmsSenderReader
import com.scamshield.scamshield_mobile.watcher.ScamCheckBackgroundClient
import com.scamshield.scamshield_mobile.watcher.SmsAnalysisRepository
import com.scamshield.scamshield_mobile.watcher.SmsDigestScheduler
import com.scamshield.scamshield_mobile.watcher.WatchedSenderInput
import com.scamshield.scamshield_mobile.watcher.WatcherStore
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.atomic.AtomicInteger

class MainActivity : FlutterActivity() {
    private val permissionCoordinator by lazy { AndroidPermissionCoordinator(this) }
    private val callScreeningRepository by lazy { CallScreeningRepository.getInstance(applicationContext) }
    private val smsAnalysisRepository by lazy { SmsAnalysisRepository.getInstance(applicationContext) }
    private val callScreeningIoExecutor = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "scamshield-call-screening-io").apply { isDaemon = true }
    }
    private val smsAnalysisIoExecutor = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "scamshield-sms-analysis-io").apply { isDaemon = true }
    }
    private val shareOcrExecutor = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "scamshield-share-ocr").apply { isDaemon = true }
    }
    private var callScreeningListenerRegistered = false
    private var smsAnalysisListenerRegistered = false
    private var pickerResult: MethodChannel.Result? = null
    private var callScreeningRoleResult: MethodChannel.Result? = null
    private var callRedirectionRoleResult: MethodChannel.Result? = null
    private var permissionRoleResult: MethodChannel.Result? = null
    private var permissionRedirectionRoleResult: MethodChannel.Result? = null
    private var pendingPermissionResult: MethodChannel.Result? = null
    private var pendingRequestedPermissions: List<String> = emptyList()
    private var pendingContactsPermissionResult: MethodChannel.Result? = null
    private var callAnalysisEventSink: EventChannel.EventSink? = null
    private var smsAnalysisEventSink: EventChannel.EventSink? = null
    private var shareCheckEventSink: EventChannel.EventSink? = null
    private data class PendingBlockedHistoryRequest(val number: String?)

    private var pendingOpenCallRecordId: String? = null
    private var pendingOpenSmsRecordId: String? = null
    private var pendingOpenSmsAnalysis: Boolean = false
    private var pendingOpenBlockedHistory: PendingBlockedHistoryRequest? = null
    private var pendingShareEvent: Map<String, Any?>? = null
    private val shareSequenceId = AtomicInteger(0)
    private var initialIntentShareHandled = false
    private var lastHandledShareIntent: Intent? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private var protectionChannel: MethodChannel? = null
    private val storeChangeListener: () -> Unit = {
        mainHandler.post {
            callAnalysisEventSink?.success("records_changed")
            protectionChannel?.invokeMethod("changed", null)
        }
    }
    private val smsStoreChangeListener: () -> Unit = {
        mainHandler.post {
            smsAnalysisEventSink?.success("records_changed")
            protectionChannel?.invokeMethod("changed", null)
        }
    }
    private var networkCallback: android.net.ConnectivityManager.NetworkCallback? = null
    private val pickerRequest = 4101
    private val callScreeningRoleRequest = 4103
    private val callRedirectionRoleRequest = 4104
    private val runtimePermissionRequest = 4110
    private val contactsPermissionRequest = 4111

    override fun onCreate(savedInstanceState: Bundle?) {
        initialIntentShareHandled = savedInstanceState?.getBoolean(KEY_INITIAL_SHARE_HANDLED, false) == true
        super.onCreate(savedInstanceState)
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        outState.putBoolean(KEY_INITIAL_SHARE_HANDLED, initialIntentShareHandled)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val protection by lazy { ProtectionBridge(applicationContext) }
        val syncChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "scamshield/protection")
        protectionChannel = syncChannel
        if (android.os.Build.VERSION.SDK_INT >= 24) {
            val callback = object : android.net.ConnectivityManager.NetworkCallback() {
                override fun onAvailable(network: android.net.Network) {
                    mainHandler.post {
                        if (networkCallback === this) syncChannel.invokeMethod("online", null)
                    }
                }
            }
            runCatching {
                getSystemService(android.net.ConnectivityManager::class.java)?.registerDefaultNetworkCallback(callback)
                networkCallback = callback
            }
        }
        syncChannel.setMethodCallHandler { call, result ->
                runSmsAnalysisIo(result) { protection.handle(call.method, call.arguments as Map<*,*>) }
            }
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
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "scamshield/android_permissions")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getStatus" -> result.success(permissionCoordinator.getStatus())

                    "setTermsAccepted" -> {
                        val args = call.arguments as? Map<*, *>
                        val accepted = args?.get("accepted") as? Boolean ?: false
                        permissionCoordinator.setTermsAccepted(accepted)
                        result.success(permissionCoordinator.getStatus())
                    }

                    "requestScope" -> {
                        if (pendingPermissionResult != null) {
                            result.success(
                                permissionCoordinator.getStatus() +
                                    ("openedSettings" to false) +
                                    ("busy" to true),
                            )
                        } else {
                            val args = call.arguments as? Map<*, *>
                            val scope = args?.get("scope") as? String ?: ""
                            val missing = permissionCoordinator.missingPermissionsForScope(scope)
                            when {
                                missing.isEmpty() -> {
                                    result.success(
                                        permissionCoordinator.getStatus() + ("openedSettings" to false),
                                    )
                                }

                                permissionCoordinator.hasAnyPermanentlyDenied(missing) -> {
                                    val opened = permissionCoordinator.openAppSettings()
                                    result.success(
                                        permissionCoordinator.getStatus() + ("openedSettings" to opened),
                                    )
                                }

                                else -> {
                                    pendingPermissionResult = result
                                    pendingRequestedPermissions = missing
                                    ActivityCompat.requestPermissions(
                                        this,
                                        missing.toTypedArray(),
                                        runtimePermissionRequest,
                                    )
                                }
                            }
                        }
                    }

                    "requestCallScreeningRole" -> {
                        val roleState = permissionCoordinator.callScreeningRoleState()
                        when {
                            roleState == PermissionGrantState.GRANTED ||
                                roleState == PermissionGrantState.UNAVAILABLE -> {
                                result.success(permissionCoordinator.getStatus())
                            }

                            isCallScreeningRoleInFlight() -> {
                                result.success(permissionCoordinator.getStatus() + ("busy" to true))
                            }

                            else -> {
                                val roleIntent = permissionCoordinator.createCallScreeningRoleIntent()
                                if (roleIntent == null) {
                                    result.success(permissionCoordinator.getStatus())
                                } else {
                                    permissionRoleResult = result
                                    try {
                                        startActivityForResult(roleIntent, callScreeningRoleRequest)
                                    } catch (_: Exception) {
                                        permissionRoleResult = null
                                        result.success(permissionCoordinator.getStatus())
                                    }
                                }
                            }
                        }
                    }

                    "requestCallRedirectionRole" -> {
                        val roleState = permissionCoordinator.callRedirectionRoleState()
                        when {
                            roleState == PermissionGrantState.GRANTED ||
                                roleState == PermissionGrantState.UNAVAILABLE -> {
                                result.success(permissionCoordinator.getStatus())
                            }

                            isCallRedirectionRoleInFlight() -> {
                                result.success(permissionCoordinator.getStatus() + ("busy" to true))
                            }

                            else -> {
                                val roleIntent = permissionCoordinator.createCallRedirectionRoleIntent()
                                if (roleIntent == null) {
                                    result.success(permissionCoordinator.getStatus())
                                } else {
                                    permissionRedirectionRoleResult = result
                                    try {
                                        startActivityForResult(roleIntent, callRedirectionRoleRequest)
                                    } catch (_: Exception) {
                                        permissionRedirectionRoleResult = null
                                        result.success(permissionCoordinator.getStatus())
                                    }
                                }
                            }
                        }
                    }

                    "openNotificationListenerSettings" -> {
                        result.success(permissionCoordinator.openNotificationListenerSettings())
                    }

                    "openAppSettings" -> {
                        result.success(permissionCoordinator.openAppSettings())
                    }

                    else -> result.notImplemented()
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
                                "smsPermissionGranted" to permissionCoordinator.hasSmsPermissions(),
                                "notificationPermissionGranted" to permissionCoordinator.hasNotificationPermission(),
                                "notificationListenerEnabled" to permissionCoordinator.isNotificationListenerEnabled(),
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
        callScreeningRepository.addListener(storeChangeListener)
        callScreeningListenerRegistered = true
        AudioPlaybackPlayer.onStateChanged = {
            mainHandler.post { callAnalysisEventSink?.success("playback_changed") }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "scamshield/voip_shield")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getStatus" -> {
                        val phoneStateGranted = permissionCoordinator.hasPhoneStatePermission()
                        val callLogGranted = permissionCoordinator.hasCallLogPermission()
                        val audioGranted = permissionCoordinator.hasAudioPermission()
                        val notifGranted = permissionCoordinator.hasNotificationPermission()
                        val roleAvailable = permissionCoordinator.isCallScreeningRoleAvailable()
                        val roleHeld = permissionCoordinator.hasCallScreeningRole()
                        val redirectionRoleAvailable = permissionCoordinator.isCallRedirectionRoleAvailable()
                        val redirectionRoleHeld = permissionCoordinator.hasCallRedirectionRole()
                        val contactsGranted = permissionCoordinator.hasContactsPermission()
                        val playbackState = AudioPlaybackPlayer.getState()
                        val appCtx = applicationContext
                        runCallScreeningIo(result) {
                            val config = PostCallConfigStore.load(appCtx)
                            val accountKey = callScreeningRepository.getActiveAccountKey()
                            val screeningConfig = callScreeningRepository.loadConfig(accountKey)
                            val historyTtlDays = callScreeningRepository.getAnalyzedHistoryTtlDays(accountKey)
                            val autoBlockOnScam = callScreeningRepository.isAutoBlockOnScamEnabled(accountKey)
                            val analyzedCalls = AnalyzedCallStore.readAll(appCtx, accountKey)
                            val blockedCallLogs = callScreeningRepository.readBlockedLogs(accountKey)
                            val contactNamesByCanonical = RecentCallLogReader.lookupContactNames(
                                context = appCtx,
                                rawNumbers = screeningConfig.blacklist + blockedCallLogs.mapNotNull {
                                    (it["rawNumber"] as? String)?.takeIf { raw -> raw.isNotBlank() }
                                        ?: (it["normalizedNumber"] as? String)
                                },
                                hasContactsPermission = contactsGranted,
                                hasCallLogPermission = callLogGranted,
                            )
                            mapOf(
                                "autoSyncEnabled" to config.autoSyncEnabled,
                                "apiBaseUrl" to config.apiBaseUrl,
                                "recordingTreeUri" to config.recordingTreeUri,
                                "lastScanStatus" to config.lastScanStatus,
                                "historyTtlDays" to historyTtlDays,
                                "autoBlockOnScam" to autoBlockOnScam,
                                "phoneStatePermissionGranted" to phoneStateGranted,
                                "callLogPermissionGranted" to callLogGranted,
                                "audioPermissionGranted" to audioGranted,
                                "notificationPermissionGranted" to notifGranted,
                                "callScreeningRoleAvailable" to roleAvailable,
                                "callScreeningRoleHeld" to roleHeld,
                                "callRedirectionRoleAvailable" to redirectionRoleAvailable,
                                "callRedirectionRoleHeld" to redirectionRoleHeld,
                                "callScreeningEnabled" to screeningConfig.enabled,
                                "contactsPermissionGranted" to contactsGranted,
                                "analyzedCalls" to analyzedCalls,
                                "playbackState" to playbackState,
                                "blacklistedNumbers" to screeningConfig.blacklist,
                                "blockedCallLogs" to blockedCallLogs,
                                "contactNamesByCanonical" to contactNamesByCanonical,
                            )
                        }
                    }

                    "requestCallScreeningRole" -> {
                        if (permissionCoordinator.hasCallScreeningRole()) {
                            result.success(true)
                        } else if (isCallScreeningRoleInFlight()) {
                            result.error("busy", "Đang yêu cầu quyền chặn cuộc gọi.", null)
                        } else {
                            val roleIntent = permissionCoordinator.createCallScreeningRoleIntent()
                            if (roleIntent == null) {
                                result.success(false)
                            } else {
                                callScreeningRoleResult = result
                                try {
                                    startActivityForResult(roleIntent, callScreeningRoleRequest)
                                } catch (_: Exception) {
                                    callScreeningRoleResult = null
                                    result.success(false)
                                }
                            }
                        }
                    }

                    "requestCallRedirectionRole" -> {
                        if (permissionCoordinator.hasCallRedirectionRole()) {
                            result.success(true)
                        } else if (isCallRedirectionRoleInFlight()) {
                            result.error("busy", "Đang yêu cầu quyền chặn cuộc gọi chiều đi.", null)
                        } else {
                            val roleIntent = permissionCoordinator.createCallRedirectionRoleIntent()
                            if (roleIntent == null) {
                                result.success(false)
                            } else {
                                callRedirectionRoleResult = result
                                try {
                                    startActivityForResult(roleIntent, callRedirectionRoleRequest)
                                } catch (_: Exception) {
                                    callRedirectionRoleResult = null
                                    result.success(false)
                                }
                            }
                        }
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
                        val historyTtlDays = (args?.get("historyTtlDays") as? Number)?.toInt()
                        val autoBlockOnScam = args?.get("autoBlockOnScam") as? Boolean
                        val appCtx = applicationContext
                        runCallScreeningIo(result, fallbackOnError = { false }) {
                            PostCallConfigStore.save(appCtx, enabled, apiBaseUrl)
                            var ok = true
                            if (historyTtlDays != null) {
                                val saved = callScreeningRepository.setAnalyzedHistoryTtlDays(historyTtlDays)
                                if (saved) {
                                    callScreeningRepository.getActiveAccountKey()?.let { protection.prune(it) }
                                }
                                ok = ok && saved
                            }
                            if (autoBlockOnScam != null) {
                                ok = ok && callScreeningRepository.setAutoBlockOnScam(autoBlockOnScam)
                            }
                            ok
                        }
                    }

                    "setActiveAccount" -> {
                        val args = call.arguments as? Map<*, *>
                        val accountKey = args?.get("accountKey") as? String
                        val appCtx = applicationContext
                        runCallScreeningIo(result, fallbackOnError = { false }) {
                            val previous = callScreeningRepository.getActiveAccountKey()
                            val previousSms = smsAnalysisRepository.getActiveAccountKey()
                            val next = CallScreeningRepository.normalizeAccountKey(accountKey)
                            if (previous != next) {
                                mainHandler.post {
                                    pendingOpenCallRecordId = null
                                    pendingOpenBlockedHistory = null
                                    pendingOpenSmsRecordId = null
                                    pendingOpenSmsAnalysis = false
                                    AudioPlaybackPlayer.stop()
                                }
                            }
                            WatcherStore.clearAuthTokenIfAccountMismatch(appCtx, next)
                            val callUpdated = callScreeningRepository.setActiveAccount(accountKey)
                            val smsUpdated = smsAnalysisRepository.setActiveAccount(accountKey)
                            if (smsUpdated) {
                                SmsDigestScheduler.syncScheduleForActiveAccount(appCtx)
                            }
                            if (smsUpdated && next != null) {
                                val activeIds = if (previousSms == next) {
                                    ScamCheckBackgroundClient.activeRecordIdsSnapshot()
                                } else {
                                    emptySet()
                                }
                                smsAnalysisRepository.recoverInterruptedAnalyses(
                                    accountKey = next,
                                    activeIds = activeIds,
                                )
                            }
                            callUpdated && smsUpdated
                        }
                    }

                    "setAuthToken" -> {
                        val args = call.arguments as? Map<*, *>
                        val token = args?.get("token") as? String
                        val apiBaseUrl = args?.get("apiBaseUrl") as? String
                        val requestedAccountKey = args?.get("accountKey") as? String
                        val appCtx = applicationContext
                        runCallScreeningIo(result, fallbackOnError = { false }) {
                            val accountKey = requestedAccountKey ?: smsAnalysisRepository.getActiveAccountKey()
                            PostCallConfigStore.saveAuthToken(appCtx, token)
                            WatcherStore.saveAuthToken(appCtx, token, accountKey = accountKey)
                            if (!apiBaseUrl.isNullOrBlank()) {
                                PostCallConfigStore.saveDefaultApiBaseUrl(appCtx, apiBaseUrl)
                                WatcherStore.saveDefaultApiBaseUrl(appCtx, apiBaseUrl)
                            }
                            true
                        }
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

                    "listCallRecordings" -> {
                        val args = call.arguments as? Map<*, *>
                        val maxItems = ((args?.get("maxItems") as? Number)?.toInt() ?: 20).coerceIn(1, 50)
                        val maxAgeDays = ((args?.get("maxAgeDays") as? Number)?.toInt() ?: 30).coerceIn(1, 90)
                        val callLogGranted = permissionCoordinator.hasCallLogPermission()
                        val appCtx = applicationContext
                        runCallScreeningIo(result) {
                            val config = PostCallConfigStore.load(appCtx)
                            val accountKey = callScreeningRepository.getActiveAccountKey()
                            val existingById = AnalyzedCallStore.readAllRecords(appCtx, accountKey)
                                .associateBy { it.id }
                            RecordingFolderScanner.scanRecordingsForPicker(
                                context = appCtx,
                                safTreeUriOrPath = config.recordingTreeUri,
                                existingById = existingById,
                                callLogPermissionGranted = callLogGranted,
                                maxItems = maxItems,
                                maxAgeDays = maxAgeDays,
                            ).toMap()
                        }
                    }

                    "analyzeSelectedRecording" -> {
                        val args = call.arguments as? Map<*, *>
                        val input = SelectedRecordingInput(
                            audioUri = args?.get("audioUri") as? String ?: "",
                            displayName = args?.get("displayName") as? String ?: "",
                            sizeBytes = (args?.get("sizeBytes") as? Number)?.toLong() ?: 0L,
                            lastModifiedMs = (args?.get("lastModifiedMs") as? Number)?.toLong() ?: 0L,
                            relativePath = args?.get("relativePath") as? String ?: "",
                            sourceMode = args?.get("sourceMode") as? String ?: "MEDIA_STORE",
                            callNumber = args?.get("callNumber") as? String ?: "",
                            direction = args?.get("direction") as? String
                                ?: AnalyzedCallRecord.DIRECTION_INCOMING,
                            answeredAtMs = (args?.get("answeredAtMs") as? Number)?.toLong()
                                ?: (args?.get("callTimestampMs") as? Number)?.toLong()
                                ?: 0L,
                            endedAtMs = (args?.get("endedAtMs") as? Number)?.toLong() ?: 0L,
                            durationSec = (args?.get("durationSec") as? Number)?.toLong() ?: 0L,
                        )
                        val appCtx = applicationContext
                        runCallScreeningIo(result) {
                            PostCallAnalysisClient.admitAndAnalyzeSelectedRecording(appCtx, input).toMap()
                        }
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
                        val appCtx = applicationContext
                        runCallScreeningIo(result, fallbackOnError = { false }) {
                            AnalyzedCallStore.deleteById(appCtx, id)
                        }
                    }

                    "clearAnalyzedCalls" -> {
                        val appCtx = applicationContext
                        runCallScreeningIo(result, fallbackOnError = { false }) {
                            AnalyzedCallStore.clear(appCtx)
                        }
                    }

                    "consumePendingOpenCallId" -> {
                        val pending = pendingOpenCallRecordId
                        pendingOpenCallRecordId = null
                        result.success(pending)
                    }

                    "consumePendingOpenBlockedHistory" -> {
                        val pending = pendingOpenBlockedHistory
                        pendingOpenBlockedHistory = null
                        result.success(pending?.let { mapOf("number" to it.number) })
                    }

                    "deleteBlockedCallHistory" -> {
                        val args = call.arguments as? Map<*, *>
                        val number = (args?.get("number") as? String)?.trim().orEmpty()
                        val recordIds = (args?.get("recordIds") as? List<*>)
                            ?.mapNotNull { (it as? Number)?.toLong() }
                            ?.takeIf { it.isNotEmpty() }
                        val maxTimestampMs = (args?.get("maxTimestampMs") as? Number)?.toLong()
                        runCallScreeningIo(result, fallbackOnError = { false }) {
                            callScreeningRepository.deleteBlockedLogsForNumber(
                                rawNumber = number,
                                recordIds = recordIds,
                                maxTimestampMs = maxTimestampMs,
                            )
                        }
                    }

                    "clearBlockedCallHistory" -> {
                        runCallScreeningIo(result, fallbackOnError = { false }) {
                            callScreeningRepository.clearBlockedLogs()
                        }
                    }

                    "setNumberBlocked" -> {
                        val args = call.arguments as? Map<*, *>
                        val raw = (args?.get("number") as? String)?.trim().orEmpty()
                        val blocked = args?.get("blocked") as? Boolean ?: false
                        val enableScreening = args?.get("enableScreening") as? Boolean ?: blocked
                        runCallScreeningIo(result, fallbackOnError = { null }) {
                            callScreeningRepository.setNumberBlocked(
                                rawNumber = raw,
                                blocked = blocked,
                                enableScreening = enableScreening,
                            )
                        }
                    }

                    "setNumbersBlocked" -> {
                        val args = call.arguments as? Map<*, *>
                        val numbers = (args?.get("numbers") as? List<*>)
                            ?.mapNotNull { it?.toString()?.trim() }
                            ?.filter { it.isNotEmpty() }
                            ?: emptyList()
                        val blocked = args?.get("blocked") as? Boolean ?: true
                        val enableScreening = args?.get("enableScreening") as? Boolean ?: blocked
                        runCallScreeningIo(result, fallbackOnError = { emptyList<String>() }) {
                            callScreeningRepository.setNumbersBlocked(
                                rawNumbers = numbers,
                                blocked = blocked,
                                enableScreening = enableScreening,
                            )
                        }
                    }

                    "listRecentCallNumbers" -> {
                        val args = call.arguments as? Map<*, *>
                        val maxItems = ((args?.get("maxItems") as? Number)?.toInt() ?: RecentCallLogReader.DEFAULT_MAX_ITEMS)
                            .coerceIn(1, 50)
                        val maxAgeDays = ((args?.get("maxAgeDays") as? Number)?.toInt() ?: RecentCallLogReader.DEFAULT_MAX_AGE_DAYS)
                            .coerceIn(1, 90)
                        val callLogGranted = permissionCoordinator.hasCallLogPermission()
                        val contactsGranted = permissionCoordinator.hasContactsPermission()
                        val appCtx = applicationContext
                        runCallScreeningIo(result) {
                            RecentCallLogReader.queryRecentUniqueCalls(
                                context = appCtx,
                                maxItems = maxItems,
                                maxAgeDays = maxAgeDays,
                                hasCallLogPermission = callLogGranted,
                                hasContactsPermission = contactsGranted,
                            ).toMap()
                        }
                    }

                    "lookupContactName" -> {
                        val args = call.arguments as? Map<*, *>
                        val number = (args?.get("number") as? String)?.trim().orEmpty()
                        val contactsGranted = permissionCoordinator.hasContactsPermission()
                        val appCtx = applicationContext
                        runCallScreeningIo(result, fallbackOnError = { null }) {
                            RecentCallLogReader.lookupContactName(
                                context = appCtx,
                                rawNumber = number,
                                hasContactsPermission = contactsGranted,
                            )
                        }
                    }

                    "openCallScreeningSettings" -> {
                        result.success(permissionCoordinator.openCallScreeningSettings())
                    }

                    "requestContactsPermissionIfNeeded" -> {
                        val force = (call.arguments as? Map<*, *>)?.get("force") as? Boolean ?: false
                        when {
                            permissionCoordinator.hasContactsPermission() -> result.success(true)
                            pendingPermissionResult != null ||
                                pendingContactsPermissionResult != null ||
                                (!force && !permissionCoordinator.shouldOfferContactsPermission()) -> result.success(false)
                            force && permissionCoordinator.isContactsPermanentlyDenied() -> {
                                permissionCoordinator.openAppSettings()
                                result.success(false)
                            }
                            else -> {
                                pendingContactsPermissionResult = result
                                ActivityCompat.requestPermissions(
                                    this,
                                    arrayOf(Manifest.permission.READ_CONTACTS),
                                    contactsPermissionRequest,
                                )
                            }
                        }
                    }

                    else -> result.notImplemented()
                }
            }
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "scamshield/sms_analysis_events")
            .setStreamHandler(
                object : EventChannel.StreamHandler {
                    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                        smsAnalysisEventSink = events
                    }

                    override fun onCancel(arguments: Any?) {
                        smsAnalysisEventSink = null
                    }
                },
            )
        smsAnalysisRepository.addListener(smsStoreChangeListener)
        smsAnalysisListenerRegistered = true
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "scamshield/sms_analysis")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getStatus" -> {
                        val smsGranted = permissionCoordinator.hasSmsPermissions()
                        val notifGranted = permissionCoordinator.hasNotificationPermission()
                        val listenerEnabled = permissionCoordinator.isNotificationListenerEnabled()
                        val contactsGranted = permissionCoordinator.hasContactsPermission()
                        val appCtx = applicationContext
                        runSmsAnalysisIo(result) {
                            val accountKey = smsAnalysisRepository.getActiveAccountKey()
                            if (accountKey != null) {
                                smsAnalysisRepository.recoverInterruptedAnalyses(
                                    accountKey = accountKey,
                                    activeIds = ScamCheckBackgroundClient.activeRecordIdsSnapshot(),
                                )
                            }
                            val settings = smsAnalysisRepository.loadSettings(accountKey)
                            if (accountKey != null) protection.prune(accountKey)
                            val rawSummaries = smsAnalysisRepository.getWatchedSenderSummaries(accountKey)
                            val watchedSenders = if (contactsGranted) {
                                rawSummaries.map { summary ->
                                    val existingName = (summary["contactName"] as? String).orEmpty().trim()
                                    val canonical = (summary["canonicalSender"] as? String).orEmpty()
                                    val display = (summary["displaySender"] as? String).orEmpty()
                                    if (existingName.isEmpty() && canonical.isNotEmpty() && !canonical.any { it.isLetter() }) {
                                        val lookedUp = RecentCallLogReader.lookupContactName(
                                            context = appCtx,
                                            rawNumber = display.ifBlank { canonical },
                                            hasContactsPermission = true,
                                        )?.trim().orEmpty()
                                        if (lookedUp.isNotEmpty()) {
                                            summary + ("contactName" to lookedUp)
                                        } else {
                                            summary
                                        }
                                    } else {
                                        summary
                                    }
                                }
                            } else {
                                rawSummaries
                            }
                            mapOf(
                                "accountKey" to accountKey,
                                "smsEnabled" to settings.smsEnabled,
                                "zaloEnabled" to settings.zaloEnabled,
                                "zaloWhitelist" to settings.zaloWhitelist,
                                "autoUnwatchOnScam" to settings.autoUnwatchOnScam,
                                "notificationIntervalMinutes" to settings.notificationIntervalMinutes,
                                "apiBaseUrl" to WatcherStore.resolveApiBaseUrl(appCtx),
                                "smsPermissionGranted" to smsGranted,
                                "notificationPermissionGranted" to notifGranted,
                                "notificationListenerEnabled" to listenerEnabled,
                                "contactsPermissionGranted" to contactsGranted,
                                "watchedSenders" to watchedSenders,
                            )
                        }
                    }

                    "getMessagesForSender" -> {
                        val args = call.arguments as? Map<*, *>
                        val canonicalSender = (args?.get("canonicalSender") as? String)?.trim()
                            ?: (args?.get("sender") as? String)?.trim()
                            ?: ""
                        val contactsGranted = permissionCoordinator.hasContactsPermission()
                        val appCtx = applicationContext
                        runSmsAnalysisIo(result, fallbackOnError = { emptyList<Map<String, Any?>>() }) {
                            val watched = smsAnalysisRepository.isWatchedSmsSender(canonicalSender)
                            val contactName = watched?.contactName?.trim().orEmpty().ifEmpty {
                                if (contactsGranted && canonicalSender.isNotEmpty() && !canonicalSender.any { it.isLetter() }) {
                                    RecentCallLogReader.lookupContactName(
                                        context = appCtx,
                                        rawNumber = watched?.displaySender?.ifBlank { canonicalSender } ?: canonicalSender,
                                        hasContactsPermission = true,
                                    )?.trim().orEmpty()
                                } else {
                                    ""
                                }
                            }
                            smsAnalysisRepository.getMessagesForSender(canonicalSender).map { entity ->
                                val base = smsAnalysisRepository.toRecordMap(entity)
                                if (contactName.isNotEmpty()) base + ("contactName" to contactName) else base
                            }
                        }
                    }

                    "getMessageById" -> {
                        val args = call.arguments as? Map<*, *>
                        val id = (args?.get("id") as? String)?.trim()
                            ?: (args?.get("recordId") as? String)?.trim()
                            ?: ""
                        val contactsGranted = permissionCoordinator.hasContactsPermission()
                        val appCtx = applicationContext
                        runSmsAnalysisIo(result, fallbackOnError = { null }) {
                            val entity = smsAnalysisRepository.getMessageById(id) ?: return@runSmsAnalysisIo null
                            val watched = smsAnalysisRepository.isWatchedSmsSender(entity.canonicalSender)
                            val contactName = watched?.contactName?.trim().orEmpty().ifEmpty {
                                if (contactsGranted && !entity.canonicalSender.any { it.isLetter() }) {
                                    RecentCallLogReader.lookupContactName(
                                        context = appCtx,
                                        rawNumber = entity.rawSender.ifBlank { entity.canonicalSender },
                                        hasContactsPermission = true,
                                    )?.trim().orEmpty()
                                } else {
                                    ""
                                }
                            }
                            val base = smsAnalysisRepository.toRecordMap(entity)
                            if (contactName.isNotEmpty()) base + ("contactName" to contactName) else base
                        }
                    }

                    "listRecentSmsSenders" -> {
                        val args = call.arguments as? Map<*, *>
                        val maxItems = ((args?.get("maxItems") as? Number)?.toInt()
                            ?: RecentSmsSenderReader.DEFAULT_MAX_ITEMS)
                            .coerceIn(1, 100)
                        val smsGranted = permissionCoordinator.hasSmsPermissions()
                        val contactsGranted = permissionCoordinator.hasContactsPermission()
                        val appCtx = applicationContext
                        runSmsAnalysisIo(result) {
                            RecentSmsSenderReader.queryRecentSenders(
                                context = appCtx,
                                smsPermissionGranted = smsGranted,
                                contactsPermissionGranted = contactsGranted,
                                maxItems = maxItems,
                            )
                        }
                    }

                    "addWatchedSenders" -> {
                        val args = call.arguments as? Map<*, *>
                        val inputs = parseWatchedSenderInputs(args)
                        runSmsAnalysisIo(result, fallbackOnError = { 0 }) {
                            smsAnalysisRepository.addWatchedSenders(inputs).size
                        }
                    }

                    "removeWatchedSender" -> {
                        val args = call.arguments as? Map<*, *>
                        val canonicalSender = (args?.get("canonicalSender") as? String)?.trim()
                            ?: (args?.get("sender") as? String)?.trim()
                            ?: ""
                        runSmsAnalysisIo(result, fallbackOnError = { false }) {
                            smsAnalysisRepository.removeWatchedSender(canonicalSender)
                        }
                    }

                    "deleteMessagesForSender" -> {
                        val args = call.arguments as? Map<*, *>
                        val canonicalSender = (args?.get("canonicalSender") as? String)?.trim()
                            ?: (args?.get("sender") as? String)?.trim()
                            ?: ""
                        runSmsAnalysisIo(result, fallbackOnError = { false }) {
                            smsAnalysisRepository.deleteMessagesForSender(canonicalSender)
                        }
                    }

                    "saveSettings" -> {
                        val args = call.arguments as? Map<*, *>
                        val appCtx = applicationContext
                        runSmsAnalysisIo(result, fallbackOnError = { false }) {
                            val current = smsAnalysisRepository.loadSettings()
                            val smsEnabled = args?.get("smsEnabled") as? Boolean ?: current.smsEnabled
                            val zaloEnabled = args?.get("zaloEnabled") as? Boolean ?: current.zaloEnabled
                            val zaloWhitelist = (args?.get("zaloWhitelist") as? List<*>)
                                ?.mapNotNull { it?.toString()?.trim() }
                                ?.filter { it.isNotEmpty() }
                                ?: current.zaloWhitelist
                            val autoUnwatchOnScam = args?.get("autoUnwatchOnScam") as? Boolean
                            val notificationIntervalMinutes = (args?.get("notificationIntervalMinutes") as? Number)?.toInt()
                            val saved = smsAnalysisRepository.saveSettings(
                                smsEnabled = smsEnabled,
                                zaloEnabled = zaloEnabled,
                                zaloWhitelist = zaloWhitelist,
                                autoUnwatchOnScam = autoUnwatchOnScam,
                                notificationIntervalMinutes = notificationIntervalMinutes,
                            )
                            if (saved) {
                                val updated = smsAnalysisRepository.loadSettings()
                                SmsDigestScheduler.syncSchedule(appCtx, updated.notificationIntervalMinutes)
                            }
                            saved
                        }
                    }

                    "openNativeSmsBlock" -> {
                        val args = call.arguments as? Map<*, *>
                        val sender = (args?.get("sender") as? String)?.trim().orEmpty()
                        result.success(NativeSmsBlockIntents.openSmsThread(this, sender))
                    }

                    "retrySmsAnalysis" -> {
                        val args = call.arguments as? Map<*, *>
                        val id = (args?.get("id") as? String)?.trim()
                            ?: (args?.get("recordId") as? String)?.trim()
                            ?: ""
                        if (id.isNotEmpty()) {
                            ScamCheckBackgroundClient.retryAnalysisAsync(applicationContext, id)
                        }
                        result.success(true)
                    }

                    "deleteAnalyzedSms" -> {
                        val args = call.arguments as? Map<*, *>
                        val id = (args?.get("id") as? String)?.trim()
                            ?: (args?.get("recordId") as? String)?.trim()
                            ?: ""
                        runSmsAnalysisIo(result, fallbackOnError = { false }) {
                            smsAnalysisRepository.deleteAnalyzedSms(id)
                        }
                    }

                    "setActiveAccount" -> {
                        val args = call.arguments as? Map<*, *>
                        val accountKey = args?.get("accountKey") as? String
                        val appCtx = applicationContext
                        runSmsAnalysisIo(result, fallbackOnError = { false }) {
                            val previous = smsAnalysisRepository.getActiveAccountKey()
                            val next = SmsAnalysisRepository.normalizeAccountKey(accountKey)
                            if (previous != next) {
                                mainHandler.post {
                                    pendingOpenSmsRecordId = null
                                    pendingOpenSmsAnalysis = false
                                }
                            }
                            WatcherStore.clearAuthTokenIfAccountMismatch(appCtx, next)
                            val updated = smsAnalysisRepository.setActiveAccount(accountKey)
                            if (updated) {
                                SmsDigestScheduler.syncScheduleForActiveAccount(appCtx)
                            }
                            if (updated && next != null) {
                                val activeIds = if (previous == next) {
                                    ScamCheckBackgroundClient.activeRecordIdsSnapshot()
                                } else {
                                    emptySet()
                                }
                                smsAnalysisRepository.recoverInterruptedAnalyses(
                                    accountKey = next,
                                    activeIds = activeIds,
                                )
                            }
                            updated
                        }
                    }

                    "setAuthToken" -> {
                        val args = call.arguments as? Map<*, *>
                        val token = args?.get("token") as? String
                        val apiBaseUrl = args?.get("apiBaseUrl") as? String
                        val requestedAccountKey = args?.get("accountKey") as? String
                        val appCtx = applicationContext
                        runSmsAnalysisIo(result, fallbackOnError = { false }) {
                            val accountKey = requestedAccountKey ?: smsAnalysisRepository.getActiveAccountKey()
                            WatcherStore.saveAuthToken(appCtx, token, accountKey = accountKey)
                            if (!apiBaseUrl.isNullOrBlank()) {
                                WatcherStore.saveDefaultApiBaseUrl(appCtx, apiBaseUrl)
                            }
                            true
                        }
                    }

                    "consumePendingOpenSmsId" -> {
                        val pending = pendingOpenSmsRecordId
                        pendingOpenSmsRecordId = null
                        result.success(pending)
                    }

                    "consumePendingOpenSmsAnalysis" -> {
                        val pending = pendingOpenSmsAnalysis
                        pendingOpenSmsAnalysis = false
                        result.success(pending)
                    }

                    "simulateZaloIncoming" -> {
                        val args = call.arguments as? Map<*, *>
                        val sender = (args?.get("sender") as? String)?.trim().orEmpty().ifEmpty { "Nguoi la" }
                        val body = (args?.get("body") as? String).orEmpty()
                        val isGroupSummary = args?.get("isGroupSummary") as? Boolean ?: false
                        ScamCheckBackgroundClient.processIncoming(
                            context = applicationContext,
                            message = IncomingMessage(
                                source = MessageChannelSource.ZALO,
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
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, SHARE_CHECK_EVENTS_CHANNEL)
            .setStreamHandler(
                object : EventChannel.StreamHandler {
                    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                        shareCheckEventSink = events
                        val pending = pendingShareEvent
                        if (pending != null && events != null) {
                            val pendingId = pending["id"] as? Int ?: 0
                            pendingShareEvent = null
                            mainHandler.post {
                                if (isDestroyed || pendingId != shareSequenceId.get()) return@post
                                if (shareCheckEventSink === events) {
                                    events.success(pending)
                                } else if (pendingShareEvent == null) {
                                    pendingShareEvent = pending
                                }
                            }
                        }
                    }

                    override fun onCancel(arguments: Any?) {
                        shareCheckEventSink = null
                    }
                },
            )
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SHARE_CHECK_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "consumePendingShare" -> {
                        val pending = pendingShareEvent
                        pendingShareEvent = null
                        result.success(pending)
                    }

                    else -> result.notImplemented()
                }
            }
        handleNotificationIntent(intent)
        if (!initialIntentShareHandled) {
            initialIntentShareHandled = true
            handleShareIntent(intent)
        }
    }

    override fun onDestroy() {
        shareCheckEventSink = null
        pendingShareEvent = null
        protectionChannel = null
        networkCallback?.let { callback ->
            networkCallback = null
            runCatching { getSystemService(android.net.ConnectivityManager::class.java)?.unregisterNetworkCallback(callback) }
        }
        AnalyzedCallStore.removeListener(storeChangeListener)
        if (callScreeningListenerRegistered) {
            callScreeningRepository.removeListener(storeChangeListener)
            callScreeningListenerRegistered = false
        }
        if (smsAnalysisListenerRegistered) {
            smsAnalysisRepository.removeListener(smsStoreChangeListener)
            smsAnalysisListenerRegistered = false
        }
        callScreeningIoExecutor.shutdown()
        smsAnalysisIoExecutor.shutdown()
        shareOcrExecutor.shutdown()
        AudioPlaybackPlayer.onStateChanged = null
        AudioPlaybackPlayer.stop()
        pendingPermissionResult = null
        pendingRequestedPermissions = emptyList()
        pendingContactsPermissionResult = null
        permissionRoleResult = null
        permissionRedirectionRoleResult = null
        callScreeningRoleResult = null
        callRedirectionRoleResult = null
        super.onDestroy()
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == contactsPermissionRequest) {
            val pending = pendingContactsPermissionResult
            pendingContactsPermissionResult = null
            if (permissions.isNotEmpty()) {
                permissionCoordinator.recordRequestOutcome(listOf(Manifest.permission.READ_CONTACTS))
            }
            pending?.success(permissionCoordinator.hasContactsPermission())
            mainHandler.post {
                callAnalysisEventSink?.success("records_changed")
                smsAnalysisEventSink?.success("records_changed")
            }
            return
        }
        if (requestCode != runtimePermissionRequest) return
        val requested = pendingRequestedPermissions
        val pending = pendingPermissionResult
        pendingRequestedPermissions = emptyList()
        pendingPermissionResult = null
        permissionCoordinator.recordRequestOutcome(requested)
        pending?.success(permissionCoordinator.getStatus() + ("openedSettings" to false))
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        initialIntentShareHandled = true
        handleNotificationIntent(intent)
        handleShareIntent(intent)
    }

    private fun <T> runCallScreeningIo(
        result: MethodChannel.Result,
        fallbackOnError: (() -> T)? = null,
        work: () -> T,
    ) {
        try {
            callScreeningIoExecutor.execute {
                try {
                    val value = work()
                    mainHandler.post { result.success(value) }
                } catch (error: Exception) {
                    Log.w("ScamShieldCallScreen", "CALL_SCREENING_IO_ERROR: ${error.message}")
                    if (fallbackOnError != null) {
                        val fallback = fallbackOnError()
                        mainHandler.post { result.success(fallback) }
                    } else {
                        mainHandler.post {
                            result.error("call_screening_db", "Không thể truy cập dữ liệu sàng lọc cuộc gọi.", null)
                        }
                    }
                }
            }
        } catch (error: RejectedExecutionException) {
            Log.w("ScamShieldCallScreen", "CALL_SCREENING_IO_REJECTED: ${error.message}")
            if (fallbackOnError != null) {
                result.success(fallbackOnError())
            } else {
                result.error("call_screening_db", "Không thể truy cập dữ liệu sàng lọc cuộc gọi.", null)
            }
        }
    }

    private fun <T> runSmsAnalysisIo(
        result: MethodChannel.Result,
        fallbackOnError: (() -> T)? = null,
        work: () -> T,
    ) {
        try {
            smsAnalysisIoExecutor.execute {
                try {
                    val value = work()
                    mainHandler.post { result.success(value) }
                } catch (error: Exception) {
                    Log.w("ScamShieldSms", "SMS_ANALYSIS_IO_ERROR: ${error.message}")
                    if (fallbackOnError != null) {
                        val fallback = fallbackOnError()
                        mainHandler.post { result.success(fallback) }
                    } else {
                        mainHandler.post {
                            result.error("sms_analysis_db", "Không thể truy cập dữ liệu phân tích SMS.", null)
                        }
                    }
                }
            }
        } catch (error: RejectedExecutionException) {
            Log.w("ScamShieldSms", "SMS_ANALYSIS_IO_REJECTED: ${error.message}")
            if (fallbackOnError != null) {
                result.success(fallbackOnError())
            } else {
                result.error("sms_analysis_db", "Không thể truy cập dữ liệu phân tích SMS.", null)
            }
        }
    }

    private fun parseWatchedSenderInputs(args: Map<*, *>?): List<WatchedSenderInput> {
        if (args == null) return emptyList()
        val rawList = (args["senders"] as? List<*>) ?: (args["items"] as? List<*>)
        if (rawList != null) {
            val out = ArrayList<WatchedSenderInput>(rawList.size)
            for (item in rawList) {
                when (item) {
                    is String -> {
                        val trimmed = item.trim()
                        if (trimmed.isNotEmpty()) {
                            out.add(WatchedSenderInput(sender = trimmed))
                        }
                    }

                    is Map<*, *> -> {
                        val sender = (item["sender"] as? String)?.trim().orEmpty()
                            .ifEmpty { (item["rawSender"] as? String)?.trim().orEmpty() }
                            .ifEmpty { (item["canonicalSender"] as? String)?.trim().orEmpty() }
                            .ifEmpty { (item["displaySender"] as? String)?.trim().orEmpty() }
                        val display = (item["displaySender"] as? String)?.trim().orEmpty()
                            .ifEmpty { (item["rawSender"] as? String)?.trim().orEmpty() }
                        val contactName = (item["contactName"] as? String)?.trim().orEmpty()
                        if (sender.isNotEmpty()) {
                            out.add(
                                WatchedSenderInput(
                                    sender = sender,
                                    displaySender = display,
                                    contactName = contactName,
                                ),
                            )
                        }
                    }
                }
            }
            return out
        }
        val singleSender = (args["sender"] as? String)?.trim().orEmpty()
        if (singleSender.isNotEmpty()) {
            return listOf(
                WatchedSenderInput(
                    sender = singleSender,
                    displaySender = (args["displaySender"] as? String)?.trim().orEmpty(),
                    contactName = (args["contactName"] as? String)?.trim().orEmpty(),
                ),
            )
        }
        return emptyList()
    }

    private fun isCallScreeningRoleInFlight(): Boolean =
        callScreeningRoleResult != null || permissionRoleResult != null

    private fun isCallRedirectionRoleInFlight(): Boolean =
        callRedirectionRoleResult != null || permissionRedirectionRoleResult != null

    private fun handleNotificationIntent(intent: Intent?) {
        val recordId = intent?.getStringExtra(PostCallAnalysisClient.EXTRA_OPEN_CALL_RECORD_ID)
            ?.trim()
            .orEmpty()
        if (recordId.isNotEmpty()) {
            if (callAnalysisEventSink != null) {
                pendingOpenCallRecordId = null
                mainHandler.post { callAnalysisEventSink?.success("open_call_detail:$recordId") }
            } else {
                pendingOpenCallRecordId = recordId
            }
            return
        }
        val smsRecordId = intent?.getStringExtra(ScamShieldNotificationPublisher.EXTRA_OPEN_SMS_RECORD_ID)
            ?.trim()
            .orEmpty()
        if (smsRecordId.isNotEmpty()) {
            if (smsAnalysisEventSink != null) {
                pendingOpenSmsRecordId = null
                mainHandler.post { smsAnalysisEventSink?.success("open_sms_detail:$smsRecordId") }
            } else {
                pendingOpenSmsRecordId = smsRecordId
            }
            return
        }
        if (intent?.getBooleanExtra(ScamShieldNotificationPublisher.EXTRA_OPEN_SMS_ANALYSIS, false) == true) {
            if (smsAnalysisEventSink != null) {
                pendingOpenSmsAnalysis = false
                mainHandler.post { smsAnalysisEventSink?.success("open_sms_analysis") }
            } else {
                pendingOpenSmsAnalysis = true
            }
            return
        }
        if (intent?.getBooleanExtra(ScamShieldNotificationPublisher.EXTRA_OPEN_BLOCKED_HISTORY, false) == true) {
            val number = intent.getStringExtra(ScamShieldNotificationPublisher.EXTRA_OPEN_BLOCKED_NUMBER)
                ?.trim()
                ?.takeIf { it.isNotEmpty() }
            if (callAnalysisEventSink != null) {
                pendingOpenBlockedHistory = null
                mainHandler.post {
                    callAnalysisEventSink?.success("open_blocked_history:${number.orEmpty()}")
                }
            } else {
                pendingOpenBlockedHistory = PendingBlockedHistoryRequest(number)
            }
        }
    }

    private fun handleShareIntent(intent: Intent?) {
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
        if (isDestroyed || seq != shareSequenceId.get()) return
        val sink = shareCheckEventSink
        if (sink != null) {
            pendingShareEvent = null
            mainHandler.post {
                if (isDestroyed || seq != shareSequenceId.get()) return@post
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
        val appCtx = applicationContext
        try {
            shareOcrExecutor.execute {
                if (seq != shareSequenceId.get()) return@execute
                var fallbackBitmap: Bitmap? = null
                val inputImage = try {
                    InputImage.fromFilePath(appCtx, uri)
                } catch (_: Exception) {
                    decodeDownsampledBitmapFromUri(appCtx, uri)?.let { bitmap ->
                        fallbackBitmap = bitmap
                        InputImage.fromBitmap(bitmap, 0)
                    }
                } catch (_: OutOfMemoryError) {
                    decodeDownsampledBitmapFromUri(appCtx, uri)?.let { bitmap ->
                        fallbackBitmap = bitmap
                        InputImage.fromBitmap(bitmap, 0)
                    }
                }

                if (inputImage == null) {
                    fallbackBitmap?.recycle()
                    emitShareResultOnMain(
                        seq = seq,
                        status = "error",
                        source = "image",
                        errorMessage = SHARE_IMAGE_READ_ERROR,
                    )
                    return@execute
                }

                if (seq != shareSequenceId.get()) {
                    fallbackBitmap?.recycle()
                    return@execute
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
                                emitShareResultOnMain(
                                    seq = seq,
                                    status = "ready",
                                    source = "image",
                                    text = combined,
                                )
                            } else {
                                emitShareResultOnMain(
                                    seq = seq,
                                    status = "error",
                                    source = "image",
                                    errorMessage = SHARE_IMAGE_EMPTY_OCR_ERROR,
                                )
                            }
                        }
                        .addOnFailureListener { error ->
                            Log.w("ScamShieldShare", "SHARE_OCR_FAILED: ${error.message}")
                            emitShareResultOnMain(
                                seq = seq,
                                status = "error",
                                source = "image",
                                errorMessage = SHARE_IMAGE_READ_ERROR,
                            )
                        }
                        .addOnCompleteListener {
                            recognizer.close()
                            fallbackBitmap?.recycle()
                        }
                } catch (error: Exception) {
                    Log.w("ScamShieldShare", "SHARE_OCR_THROW: ${error.message}")
                    recognizer.close()
                    fallbackBitmap?.recycle()
                    emitShareResultOnMain(
                        seq = seq,
                        status = "error",
                        source = "image",
                        errorMessage = SHARE_IMAGE_READ_ERROR,
                    )
                }
            }
        } catch (error: RejectedExecutionException) {
            Log.w("ScamShieldShare", "SHARE_OCR_REJECTED: ${error.message}")
            emitShareResultOnMain(
                seq = seq,
                status = "error",
                source = "image",
                errorMessage = SHARE_IMAGE_READ_ERROR,
            )
        }
    }

    private fun decodeDownsampledBitmapFromUri(context: Context, uri: Uri): Bitmap? {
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
        while (longestSide.toLong() > 4096L * sampleSize) {
            sampleSize *= 2
        }

        for (attempt in 0..1) {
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
        if (requestCode == callScreeningRoleRequest) {
            val held = permissionCoordinator.hasCallScreeningRole()
            val voipPending = callScreeningRoleResult
            callScreeningRoleResult = null
            voipPending?.success(held)

            val permPending = permissionRoleResult
            permissionRoleResult = null
            permPending?.success(permissionCoordinator.getStatus())

            mainHandler.post { callAnalysisEventSink?.success("records_changed") }
            return
        }
        if (requestCode == callRedirectionRoleRequest) {
            val held = permissionCoordinator.hasCallRedirectionRole()
            val voipPending = callRedirectionRoleResult
            callRedirectionRoleResult = null
            voipPending?.success(held)

            val permPending = permissionRedirectionRoleResult
            permissionRedirectionRoleResult = null
            permPending?.success(permissionCoordinator.getStatus())

            mainHandler.post { callAnalysisEventSink?.success("records_changed") }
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

    companion object {
        private const val SHARE_CHECK_CHANNEL = "scamshield/share_check"
        private const val SHARE_CHECK_EVENTS_CHANNEL = "scamshield/share_check_events"
        private const val KEY_INITIAL_SHARE_HANDLED = "scamshield_initial_share_handled"
        private const val SHARE_EMPTY_ERROR = "Không tìm thấy nội dung để kiểm tra từ mục đã chia sẻ."
        private const val SHARE_IMAGE_EMPTY_OCR_ERROR = "Không đọc được nội dung chữ từ ảnh đã chia sẻ."
        private const val SHARE_IMAGE_READ_ERROR = "Không thể đọc ảnh đã chia sẻ. Vui lòng thử lại."
    }
}
