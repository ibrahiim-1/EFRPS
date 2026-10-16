package com.example.efrps_mobile

import android.app.NotificationChannel
import android.app.NotificationManager
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        ensureEmergencyAlertChannel()
    }

    /**
     * Creates the high-importance emergency alert channel referenced by the
     * FCM default_notification_channel_id meta-data. Does not enable FCM
     * auto-init or request notification permission.
     */
    private fun ensureEmergencyAlertChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            return
        }
        val channelId = getString(R.string.efrps_emergency_alert_channel_id)
        val channel =
            NotificationChannel(
                channelId,
                getString(R.string.efrps_emergency_alert_channel_name),
                NotificationManager.IMPORTANCE_HIGH,
            ).apply {
                description = getString(R.string.efrps_emergency_alert_channel_description)
            }
        val manager = getSystemService(NotificationManager::class.java)
        manager?.createNotificationChannel(channel)
    }
}
