package com.scamshield.scamshield_mobile.call

import android.Manifest
import android.app.role.RoleManager
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.content.ContextCompat

enum class CallBlockReadiness {
    READY,
    MISSING_SCREENING_ROLE,
    MISSING_CONTACTS_PERMISSION,
    UNAVAILABLE;

    companion object {
        fun evaluate(
            hasScreeningRole: Boolean,
            hasContactsPermission: Boolean,
            roleAvailable: Boolean = true,
        ): CallBlockReadiness = when {
            !roleAvailable -> UNAVAILABLE
            !hasScreeningRole -> MISSING_SCREENING_ROLE
            !hasContactsPermission -> MISSING_CONTACTS_PERMISSION
            else -> READY
        }

        fun check(context: Context): CallBlockReadiness {
            val hasContacts = ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.READ_CONTACTS,
            ) == PackageManager.PERMISSION_GRANTED
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
                return evaluate(
                    hasScreeningRole = false,
                    hasContactsPermission = hasContacts,
                    roleAvailable = false,
                )
            }
            val roleManager = context.getSystemService(RoleManager::class.java)
            val roleAvailable = roleManager != null &&
                roleManager.isRoleAvailable(RoleManager.ROLE_CALL_SCREENING)
            val hasScreeningRole = roleAvailable &&
                roleManager.isRoleHeld(RoleManager.ROLE_CALL_SCREENING)
            return evaluate(
                hasScreeningRole = hasScreeningRole,
                hasContactsPermission = hasContacts,
                roleAvailable = roleAvailable,
            )
        }
    }
}
