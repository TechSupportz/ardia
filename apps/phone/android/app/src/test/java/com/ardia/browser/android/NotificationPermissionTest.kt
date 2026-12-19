package com.ardia.browser.android

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import androidx.test.core.app.ApplicationProvider
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class NotificationPermissionTest {
    @Test
    fun theMergedAppManifestAsksForPostNotificationsSoSettingsCanTurnNotificationsOn() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val requested = context.packageManager.getPackageInfo(context.packageName, PackageManager.GET_PERMISSIONS).requestedPermissions.orEmpty()
        assertTrue("requested: ${requested.joinToString()}", Manifest.permission.POST_NOTIFICATIONS in requested)
    }
}
