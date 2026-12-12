package com.scamshield.scamshield_mobile.permissions

import android.Manifest
import org.junit.Assert.assertEquals
import org.junit.Test

class AndroidPermissionCoordinatorTest {
    @Test
    fun resolveRuntimeStateHandlesGrantedDeniedAndPermanentlyDenied() {
        assertEquals(
            PermissionGrantState.GRANTED,
            AndroidPermissionCoordinator.resolveRuntimeState(
                granted = true,
                previouslyRequested = false,
                shouldShowRationale = false,
            ),
        )
        assertEquals(
            PermissionGrantState.GRANTED,
            AndroidPermissionCoordinator.resolveRuntimeState(
                granted = true,
                previouslyRequested = true,
                shouldShowRationale = false,
            ),
        )
        assertEquals(
            PermissionGrantState.DENIED,
            AndroidPermissionCoordinator.resolveRuntimeState(
                granted = false,
                previouslyRequested = false,
                shouldShowRationale = false,
            ),
        )
        assertEquals(
            PermissionGrantState.DENIED,
            AndroidPermissionCoordinator.resolveRuntimeState(
                granted = false,
                previouslyRequested = true,
                shouldShowRationale = true,
            ),
        )
        assertEquals(
            PermissionGrantState.PERMANENTLY_DENIED,
            AndroidPermissionCoordinator.resolveRuntimeState(
                granted = false,
                previouslyRequested = true,
                shouldShowRationale = false,
            ),
        )
    }

    @Test
    fun combineStatesFollowsStrictPriority() {
        assertEquals(
            PermissionGrantState.GRANTED,
            AndroidPermissionCoordinator.combineStates(emptyList()),
        )
        assertEquals(
            PermissionGrantState.GRANTED,
            AndroidPermissionCoordinator.combineStates(
                listOf(PermissionGrantState.GRANTED, PermissionGrantState.GRANTED),
            ),
        )
        assertEquals(
            PermissionGrantState.DENIED,
            AndroidPermissionCoordinator.combineStates(
                listOf(PermissionGrantState.GRANTED, PermissionGrantState.DENIED),
            ),
        )
        assertEquals(
            PermissionGrantState.PERMANENTLY_DENIED,
            AndroidPermissionCoordinator.combineStates(
                listOf(
                    PermissionGrantState.GRANTED,
                    PermissionGrantState.DENIED,
                    PermissionGrantState.PERMANENTLY_DENIED,
                ),
            ),
        )
        assertEquals(
            PermissionGrantState.DENIED,
            AndroidPermissionCoordinator.combineStates(
                listOf(PermissionGrantState.DENIED, PermissionGrantState.UNAVAILABLE),
            ),
        )
        assertEquals(
            PermissionGrantState.UNAVAILABLE,
            AndroidPermissionCoordinator.combineStates(
                listOf(PermissionGrantState.GRANTED, PermissionGrantState.UNAVAILABLE),
            ),
        )
    }

    @Test
    fun permissionsForScopeAdaptsBetweenApi32AndApi33Plus() {
        assertEquals(
            listOf(
                Manifest.permission.RECEIVE_SMS,
                Manifest.permission.READ_SMS,
            ),
            AndroidPermissionCoordinator.permissionsForScope(
                AndroidPermissionCoordinator.SCOPE_MANDATORY,
                sdkInt = 32,
            ),
        )
        assertEquals(
            listOf(
                Manifest.permission.RECEIVE_SMS,
                Manifest.permission.READ_SMS,
                Manifest.permission.POST_NOTIFICATIONS,
            ),
            AndroidPermissionCoordinator.permissionsForScope(
                AndroidPermissionCoordinator.SCOPE_MANDATORY,
                sdkInt = 33,
            ),
        )

        assertEquals(
            listOf(
                Manifest.permission.READ_PHONE_STATE,
                Manifest.permission.READ_CALL_LOG,
                Manifest.permission.READ_EXTERNAL_STORAGE,
            ),
            AndroidPermissionCoordinator.permissionsForScope(
                AndroidPermissionCoordinator.SCOPE_CALL_RUNTIME,
                sdkInt = 32,
            ),
        )
        assertEquals(
            listOf(
                Manifest.permission.READ_PHONE_STATE,
                Manifest.permission.READ_CALL_LOG,
                Manifest.permission.READ_MEDIA_AUDIO,
                Manifest.permission.POST_NOTIFICATIONS,
            ),
            AndroidPermissionCoordinator.permissionsForScope(
                AndroidPermissionCoordinator.SCOPE_CALL_RUNTIME,
                sdkInt = 33,
            ),
        )

        assertEquals(
            emptyList<String>(),
            AndroidPermissionCoordinator.permissionsForScope(
                AndroidPermissionCoordinator.SCOPE_NOTIFICATION,
                sdkInt = 32,
            ),
        )
        assertEquals(
            listOf(Manifest.permission.POST_NOTIFICATIONS),
            AndroidPermissionCoordinator.permissionsForScope(
                AndroidPermissionCoordinator.SCOPE_NOTIFICATION,
                sdkInt = 33,
            ),
        )
        assertEquals(
            emptyList<String>(),
            AndroidPermissionCoordinator.permissionsForScope("unknown", sdkInt = 33),
        )
    }
}
