package com.scamshield.scamshield_mobile.call

import android.Manifest
import android.app.Application
import android.app.role.RoleManager
import androidx.test.core.app.ApplicationProvider
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33])
class CallBlockReadinessTest {
    @Test
    fun evaluateCoversAllRoleAndContactsCombinations() {
        assertEquals(
            CallBlockReadiness.READY,
            CallBlockReadiness.evaluate(
                hasScreeningRole = true,
                hasContactsPermission = true,
            ),
        )
        assertEquals(
            CallBlockReadiness.MISSING_CONTACTS_PERMISSION,
            CallBlockReadiness.evaluate(
                hasScreeningRole = true,
                hasContactsPermission = false,
            ),
        )
        assertEquals(
            CallBlockReadiness.MISSING_SCREENING_ROLE,
            CallBlockReadiness.evaluate(
                hasScreeningRole = false,
                hasContactsPermission = true,
            ),
        )
        assertEquals(
            CallBlockReadiness.MISSING_SCREENING_ROLE,
            CallBlockReadiness.evaluate(
                hasScreeningRole = false,
                hasContactsPermission = false,
            ),
        )
        assertEquals(
            CallBlockReadiness.UNAVAILABLE,
            CallBlockReadiness.evaluate(
                hasScreeningRole = false,
                hasContactsPermission = true,
                roleAvailable = false,
            ),
        )
    }

    @Test
    fun checkReadsRoleManagerAndContactsPermissionOnApi29Plus() {
        val context = ApplicationProvider.getApplicationContext<Application>()
        val roleManager = context.getSystemService(RoleManager::class.java)!!
        val shadowRoleManager = shadowOf(roleManager)
        val shadowApp = shadowOf(context)

        assertEquals(CallBlockReadiness.UNAVAILABLE, CallBlockReadiness.check(context))

        shadowRoleManager.addAvailableRole(RoleManager.ROLE_CALL_SCREENING)
        assertEquals(CallBlockReadiness.MISSING_SCREENING_ROLE, CallBlockReadiness.check(context))

        shadowApp.grantPermissions(Manifest.permission.READ_CONTACTS)
        assertEquals(CallBlockReadiness.MISSING_SCREENING_ROLE, CallBlockReadiness.check(context))

        shadowRoleManager.addHeldRole(RoleManager.ROLE_CALL_SCREENING)
        assertEquals(CallBlockReadiness.READY, CallBlockReadiness.check(context))

        shadowApp.denyPermissions(Manifest.permission.READ_CONTACTS)
        assertEquals(CallBlockReadiness.MISSING_CONTACTS_PERMISSION, CallBlockReadiness.check(context))
    }

    @Test
    @Config(sdk = [28])
    fun checkReportsUnavailableBelowApi29EvenWithContactsGranted() {
        val context = ApplicationProvider.getApplicationContext<Application>()
        val shadowApp = shadowOf(context)

        assertEquals(CallBlockReadiness.UNAVAILABLE, CallBlockReadiness.check(context))

        shadowApp.grantPermissions(Manifest.permission.READ_CONTACTS)
        assertEquals(CallBlockReadiness.UNAVAILABLE, CallBlockReadiness.check(context))
    }

    @Test
    fun formatBlockedToastReturnsDistinctVietnameseCopyForEveryReadinessState() {
        assertEquals(
            "Đã chặn số 0901 234 567 trong ScamShield.",
            CallBlockReadiness.READY.formatBlockedToast("0901 234 567"),
        )
        assertEquals(
            "Đã thêm 0901 234 567 vào danh sách chặn. Hãy bật quyền Chặn cuộc gọi trong ScamShield.",
            CallBlockReadiness.MISSING_SCREENING_ROLE.formatBlockedToast("0901 234 567"),
        )
        assertEquals(
            "Đã chặn số 0901 234 567. Cấp quyền Danh bạ trong ScamShield để chặn cả số đã lưu.",
            CallBlockReadiness.MISSING_CONTACTS_PERMISSION.formatBlockedToast("0901 234 567"),
        )
        assertEquals(
            "Đã lưu 0901 234 567 vào danh sách chặn. Thiết bị này chưa hỗ trợ tự động chặn cuộc gọi.",
            CallBlockReadiness.UNAVAILABLE.formatBlockedToast("0901 234 567"),
        )
    }
}
