package com.example.efrps_mobile

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.pm.ApplicationInfo
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var demoLocation: DemoPatientLocation? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        ensureEmergencyAlertChannel()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        if ((applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0) {
            demoLocation = DemoPatientLocation(this, flutterEngine.dartExecutor.binaryMessenger)
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int, permissions: Array<out String>, grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        demoLocation?.onPermissionResult(requestCode)
    }

    override fun onStop() {
        demoLocation?.stopCapture()
        super.onStop()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        demoLocation?.close()
        demoLocation = null
        super.cleanUpFlutterEngine(flutterEngine)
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
