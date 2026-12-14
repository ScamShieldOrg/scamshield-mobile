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
    MISSING_CONTACTS_PERMISSION;

    companion object {
        fun evaluate(
            hasScreeningRole: Boolean,
            hasContactsPermission: Boolean,
        ): CallBlockReadiness = when {
            !hasScreeningRole -> MISSING_SCREENING_ROLE
            !hasContactsPermission -> MISSING_CONTACTS_PERMISSION
            else -> READY
        }

        fun check(context: Context): CallBlockReadiness {
            val hasScreeningRole = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val roleManager = context.getSystemService(RoleManager::class.java)
                roleManager != null &&
                    roleManager.isRoleAvailable(RoleManager.ROLE_CALL_SCREENING) &&
                    roleManager.isRoleHeld(RoleManager.ROLE_CALL_SCREENING)
            } else {
                true
            }
            val hasContacts = ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.READ_CONTACTS,
            ) == PackageManager.PERMISSION_GRANTED
            return evaluate(
                hasScreeningRole = hasScreeningRole,
                hasContactsPermission = hasContacts,
            )
        }
    }
}
