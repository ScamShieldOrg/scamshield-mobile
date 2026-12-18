package com.scamshield.scamshield_mobile.notifications

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import com.scamshield.scamshield_mobile.R

object ScamShieldNotificationIcons {
    fun largeIcon(context: Context): Bitmap? =
        BitmapFactory.decodeResource(context.resources, R.drawable.ic_notification_logo)
}
