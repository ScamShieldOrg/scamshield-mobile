package com.scamshield.scamshield_mobile.permissions

import android.Manifest
import android.app.Activity
import android.app.role.RoleManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import com.scamshield.scamshield_mobile.watcher.ScamNotificationListener

enum class PermissionGrantState(val wireValue: String) {
    GRANTED("granted"),
    DENIED("denied"),
    PERMANENTLY_DENIED("permanently_denied"),
    UNAVAILABLE("unavailable"),
}

class AndroidPermissionCoordinator(private val activity: Activity) {
    private val prefs = activity.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    fun isTermsAccepted(): Boolean = prefs.getBoolean(KEY_TERMS_ACCEPTED, false)

    fun setTermsAccepted(accepted: Boolean) {
        prefs.edit().putBoolean(KEY_TERMS_ACCEPTED, accepted).apply()
    }

    fun getStatus(): Map<String, Any> {
        val sdkInt = Build.VERSION.SDK_INT
        return mapOf(
            "supported" to true,
            "termsAccepted" to isTermsAccepted(),
            "sdkInt" to sdkInt,
            "notifications" to notificationState(sdkInt).wireValue,
            "sms" to smsState().wireValue,
            "notificationListener" to notificationListenerState().wireValue,
            "phoneState" to runtimePermissionState(Manifest.permission.READ_PHONE_STATE).wireValue,
            "callLog" to runtimePermissionState(Manifest.permission.READ_CALL_LOG).wireValue,
            "audio" to audioState(sdkInt).wireValue,
            "callScreeningRole" to callScreeningRoleState(sdkInt).wireValue,
            "callRedirectionRole" to callRedirectionRoleState(sdkInt).wireValue,
            "overlay" to overlayPermissionState(sdkInt).wireValue,
        )
    }

    fun missingPermissionsForScope(scope: String): List<String> {
        return permissionsForScope(scope, Build.VERSION.SDK_INT).filter { permission ->
            runtimePermissionState(permission) != PermissionGrantState.GRANTED
        }
    }

    fun hasAnyPermanentlyDenied(permissions: List<String>): Boolean {
        return permissions.any { permission ->
            runtimePermissionState(permission) == PermissionGrantState.PERMANENTLY_DENIED
        }
    }

    fun recordRequestOutcome(requestedPermissions: List<String>) {
        if (requestedPermissions.isEmpty()) return
        val updated = readRequestedPermissions()
        var changed = false
        for (permission in requestedPermissions) {
            val granted = isPermissionGranted(permission)
            if (granted) {
                if (updated.remove(permission)) changed = true
            } else {
                if (updated.add(permission)) changed = true
            }
        }
        if (changed) {
            prefs.edit().putStringSet(KEY_REQUESTED_PERMISSIONS, updated).apply()
        }
    }

    fun openAppSettings(): Boolean {
        return try {
            val intent = Intent(
                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.fromParts("package", activity.packageName, null),
            )
            activity.startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }

    fun openNotificationListenerSettings(): Boolean {
        return try {
            activity.startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
            true
        } catch (_: Exception) {
            false
        }
    }

    fun openCallScreeningSettings(): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            try {
                activity.startActivity(Intent(Settings.ACTION_MANAGE_DEFAULT_APPS_SETTINGS))
                return true
            } catch (_: Exception) {
            }
        }
        return openAppSettings()
    }

    fun overlayPermissionState(sdkInt: Int = Build.VERSION.SDK_INT): PermissionGrantState {
        if (sdkInt < Build.VERSION_CODES.M) return PermissionGrantState.GRANTED
        return if (Settings.canDrawOverlays(activity)) {
            PermissionGrantState.GRANTED
        } else {
            PermissionGrantState.DENIED
        }
    }

    fun hasOverlayPermission(): Boolean = overlayPermissionState() == PermissionGrantState.GRANTED

    fun openOverlaySettings(): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            try {
                val intent = Intent(
                    Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                    Uri.fromParts("package", activity.packageName, null),
                )
                activity.startActivity(intent)
                return true
            } catch (_: Exception) {
            }
        }
        return openAppSettings()
    }

    fun createCallScreeningRoleIntent(): Intent? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return null
        val roleManager = activity.getSystemService(RoleManager::class.java) ?: return null
        if (!roleManager.isRoleAvailable(RoleManager.ROLE_CALL_SCREENING)) return null
        return roleManager.createRequestRoleIntent(RoleManager.ROLE_CALL_SCREENING)
    }

    fun callScreeningRoleState(sdkInt: Int = Build.VERSION.SDK_INT): PermissionGrantState {
        if (sdkInt < Build.VERSION_CODES.Q) return PermissionGrantState.UNAVAILABLE
        val roleManager = activity.getSystemService(RoleManager::class.java)
            ?: return PermissionGrantState.UNAVAILABLE
        if (!roleManager.isRoleAvailable(RoleManager.ROLE_CALL_SCREENING)) {
            return PermissionGrantState.UNAVAILABLE
        }
        return if (roleManager.isRoleHeld(RoleManager.ROLE_CALL_SCREENING)) {
            PermissionGrantState.GRANTED
        } else {
            PermissionGrantState.DENIED
        }
    }

    fun hasCallScreeningRole(): Boolean = callScreeningRoleState() == PermissionGrantState.GRANTED

    fun isCallScreeningRoleAvailable(sdkInt: Int = Build.VERSION.SDK_INT): Boolean =
        callScreeningRoleState(sdkInt) != PermissionGrantState.UNAVAILABLE

    fun createCallRedirectionRoleIntent(): Intent? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return null
        val roleManager = activity.getSystemService(RoleManager::class.java) ?: return null
        if (!roleManager.isRoleAvailable(RoleManager.ROLE_CALL_REDIRECTION)) return null
        return roleManager.createRequestRoleIntent(RoleManager.ROLE_CALL_REDIRECTION)
    }

    fun callRedirectionRoleState(sdkInt: Int = Build.VERSION.SDK_INT): PermissionGrantState {
        if (sdkInt < Build.VERSION_CODES.Q) return PermissionGrantState.UNAVAILABLE
        val roleManager = activity.getSystemService(RoleManager::class.java)
            ?: return PermissionGrantState.UNAVAILABLE
        if (!roleManager.isRoleAvailable(RoleManager.ROLE_CALL_REDIRECTION)) {
            return PermissionGrantState.UNAVAILABLE
        }
        return if (roleManager.isRoleHeld(RoleManager.ROLE_CALL_REDIRECTION)) {
            PermissionGrantState.GRANTED
        } else {
            PermissionGrantState.DENIED
        }
    }

    fun hasCallRedirectionRole(): Boolean =
        callRedirectionRoleState() == PermissionGrantState.GRANTED

    fun isCallRedirectionRoleAvailable(sdkInt: Int = Build.VERSION.SDK_INT): Boolean =
        callRedirectionRoleState(sdkInt) != PermissionGrantState.UNAVAILABLE

    fun hasContactsPermission(): Boolean = isPermissionGranted(Manifest.permission.READ_CONTACTS)

    fun shouldOfferContactsPermission(): Boolean =
        !hasContactsPermission() && !readRequestedPermissions().contains(Manifest.permission.READ_CONTACTS)

    fun isContactsPermanentlyDenied(): Boolean =
        runtimePermissionState(Manifest.permission.READ_CONTACTS) == PermissionGrantState.PERMANENTLY_DENIED

    fun hasSmsPermissions(): Boolean = smsState() == PermissionGrantState.GRANTED

    fun hasNotificationPermission(): Boolean =
        notificationState(Build.VERSION.SDK_INT) == PermissionGrantState.GRANTED

    fun hasAudioPermission(): Boolean =
        audioState(Build.VERSION.SDK_INT) == PermissionGrantState.GRANTED

    fun hasPhoneStatePermission(): Boolean = isPermissionGranted(Manifest.permission.READ_PHONE_STATE)

    fun hasCallLogPermission(): Boolean = isPermissionGranted(Manifest.permission.READ_CALL_LOG)

    fun isNotificationListenerEnabled(): Boolean {
        val enabledListeners = Settings.Secure.getString(
            activity.contentResolver,
            "enabled_notification_listeners",
        ) ?: return false
        val expected = ComponentName(activity, ScamNotificationListener::class.java).flattenToString()
        return enabledListeners.split(":").any { it.equals(expected, ignoreCase = true) }
    }

    private fun notificationState(sdkInt: Int): PermissionGrantState {
        if (sdkInt < Build.VERSION_CODES.TIRAMISU) return PermissionGrantState.GRANTED
        return runtimePermissionState(Manifest.permission.POST_NOTIFICATIONS)
    }

    private fun smsState(): PermissionGrantState {
        return combineStates(
            listOf(
                runtimePermissionState(Manifest.permission.RECEIVE_SMS),
                runtimePermissionState(Manifest.permission.READ_SMS),
            ),
        )
    }

    private fun audioState(sdkInt: Int): PermissionGrantState {
        val permission = if (sdkInt >= Build.VERSION_CODES.TIRAMISU) {
            Manifest.permission.READ_MEDIA_AUDIO
        } else {
            Manifest.permission.READ_EXTERNAL_STORAGE
        }
        return runtimePermissionState(permission)
    }

    private fun notificationListenerState(): PermissionGrantState {
        return if (isNotificationListenerEnabled()) {
            PermissionGrantState.GRANTED
        } else {
            PermissionGrantState.DENIED
        }
    }

    private fun runtimePermissionState(permission: String): PermissionGrantState {
        val granted = isPermissionGranted(permission)
        if (granted) {
            clearRequestedPermission(permission)
            return PermissionGrantState.GRANTED
        }
        val previouslyRequested = readRequestedPermissions().contains(permission)
        val shouldShowRationale = ActivityCompat.shouldShowRequestPermissionRationale(activity, permission)
        return resolveRuntimeState(
            granted = false,
            previouslyRequested = previouslyRequested,
            shouldShowRationale = shouldShowRationale,
        )
    }

    private fun isPermissionGranted(permission: String): Boolean {
        return ContextCompat.checkSelfPermission(activity, permission) == PackageManager.PERMISSION_GRANTED
    }

    private fun readRequestedPermissions(): MutableSet<String> {
        val stored = prefs.getStringSet(KEY_REQUESTED_PERMISSIONS, null)
        return if (stored == null) mutableSetOf() else stored.toMutableSet()
    }

    private fun clearRequestedPermission(permission: String) {
        val current = readRequestedPermissions()
        if (current.remove(permission)) {
            prefs.edit().putStringSet(KEY_REQUESTED_PERMISSIONS, current).apply()
        }
    }

    companion object {
        const val PREFS_NAME = "scamshield_android_permissions"
        const val KEY_TERMS_ACCEPTED = "terms_accepted_v1"
        const val KEY_REQUESTED_PERMISSIONS = "requested_permissions_v1"

        const val SCOPE_MANDATORY = "mandatory"
        const val SCOPE_CALL_RUNTIME = "call_runtime"
        const val SCOPE_NOTIFICATION = "notification"

        fun resolveRuntimeState(
            granted: Boolean,
            previouslyRequested: Boolean,
            shouldShowRationale: Boolean,
        ): PermissionGrantState {
            if (granted) return PermissionGrantState.GRANTED
            if (previouslyRequested && !shouldShowRationale) {
                return PermissionGrantState.PERMANENTLY_DENIED
            }
            return PermissionGrantState.DENIED
        }

        fun combineStates(states: List<PermissionGrantState>): PermissionGrantState {
            if (states.isEmpty()) return PermissionGrantState.GRANTED
            if (states.all { it == PermissionGrantState.GRANTED }) return PermissionGrantState.GRANTED
            if (states.any { it == PermissionGrantState.PERMANENTLY_DENIED }) {
                return PermissionGrantState.PERMANENTLY_DENIED
            }
            if (states.any { it == PermissionGrantState.DENIED }) return PermissionGrantState.DENIED
            return PermissionGrantState.UNAVAILABLE
        }

        fun permissionsForScope(scope: String, sdkInt: Int): List<String> {
            return when (scope) {
                SCOPE_MANDATORY -> buildList {
                    add(Manifest.permission.RECEIVE_SMS)
                    add(Manifest.permission.READ_SMS)
                    if (sdkInt >= Build.VERSION_CODES.TIRAMISU) {
                        add(Manifest.permission.POST_NOTIFICATIONS)
                    }
                }

                SCOPE_CALL_RUNTIME -> buildList {
                    add(Manifest.permission.READ_PHONE_STATE)
                    add(Manifest.permission.READ_CALL_LOG)
                    if (sdkInt >= Build.VERSION_CODES.TIRAMISU) {
                        add(Manifest.permission.READ_MEDIA_AUDIO)
                        add(Manifest.permission.POST_NOTIFICATIONS)
                    } else {
                        add(Manifest.permission.READ_EXTERNAL_STORAGE)
                    }
                }

                SCOPE_NOTIFICATION -> if (sdkInt >= Build.VERSION_CODES.TIRAMISU) {
                    listOf(Manifest.permission.POST_NOTIFICATIONS)
                } else {
                    emptyList()
                }

                else -> emptyList()
            }
        }
    }
}
