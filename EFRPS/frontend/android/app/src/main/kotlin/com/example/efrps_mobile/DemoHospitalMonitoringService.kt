package com.example.efrps_mobile

import android.app.KeyguardManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors

internal val DEMO_RUN_ID = Regex("[a-f0-9]{32}")

/** Debug-only, single-run monitoring session for the ADB-reversed demo. */
internal class DemoHospitalMonitoringService : Service() {
    private val handler = Handler(Looper.getMainLooper())
    private val network = Executors.newSingleThreadExecutor()
    private val fix by lazy { DemoLocationFix(this) }
    private var runId: String? = null
    private var announced = false
    private var pendingLocation: Map<String, Any>? = null
    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == STOP) {
            stopSelf()
            return START_NOT_STICKY
        }
        if (runId != null) return START_NOT_STICKY
        val requested = intent?.getStringExtra("runId")
        if (requested == null || !DEMO_RUN_ID.matches(requested)) {
            stopSelf()
            return START_NOT_STICKY
        }
        try {
            val manager = getSystemService(NotificationManager::class.java)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                manager.createNotificationChannel(
                    NotificationChannel(CHANNEL, "EFRPS demo monitoring", NotificationManager.IMPORTANCE_LOW),
                )
            }
            val stop = PendingIntent.getService(
                this, 0, Intent(this, javaClass).setAction(STOP), PendingIntent.FLAG_IMMUTABLE,
            )
            val notification = NotificationCompat.Builder(this, CHANNEL)
                .setSmallIcon(android.R.drawable.ic_menu_mylocation)
                .setContentTitle("EFRPS demo monitoring")
                .setContentText("Waiting for a locked-screen demo fall")
                .setOngoing(true)
                .addAction(0, "Stop", stop)
                .build()
            ServiceCompat.startForeground(this, NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION)
            wakeLock = getSystemService(PowerManager::class.java)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "efrps:demoMonitoring")
                .apply { acquire(SESSION_MS) }
        } catch (_: SecurityException) {
            stopSelf()
            return START_NOT_STICKY
        }
        runId = requested
        handler.postDelayed({ stopSelf() }, SESSION_MS)
        poll()
        return START_NOT_STICKY
    }

    private fun locked() = getSystemService(KeyguardManager::class.java).isKeyguardLocked

    private fun poll() {
        val id = runId ?: return
        val result = pendingLocation.takeIf { locked() }
        val action = when {
            result != null -> "monitoring_location"
            !announced -> "monitoring_ready"
            else -> "view"
        }
        // If an earlier readiness response was lost, the run may already be triggered.
        val request = JSONObject().put("actor", "patient").put("action", action)
        if (action != "view") request.put("runId", id)
        if (result != null) request.put("location", JSONObject(result))
        network.execute {
            val response = post(request) ?: post(JSONObject().put("actor", "patient").put("action", "view"))
            handler.post {
                if (runId != id) return@post
                if (response != null) {
                    if (response.optString("runId") != id || response.optString("locationStatus") != "pending") {
                        stopSelf()
                        return@post
                    }
                    when (response.optString("monitoringStatus")) {
                        "ready" -> if (action == "monitoring_ready") announced = true
                        "triggered" -> {
                            announced = true
                            if (pendingLocation == null && locked()) {
                                fix.request { location ->
                                    if (runId != id) return@request
                                    if (locked()) pendingLocation = location
                                    schedulePoll()
                                }
                                return@post
                            }
                        }
                    }
                }
                schedulePoll()
            }
        }
    }

    private fun schedulePoll() {
        handler.postDelayed({ poll() }, 2_000)
    }

    private fun post(request: JSONObject): JSONObject? = runCatching {
        val connection = URL("http://127.0.0.1:18274/v1/hospital-demo")
            .openConnection(java.net.Proxy.NO_PROXY) as HttpURLConnection
        try {
            connection.instanceFollowRedirects = false
            connection.connectTimeout = 3_000
            connection.readTimeout = 3_000
            connection.requestMethod = "POST"
            connection.doOutput = true
            connection.setRequestProperty("Content-Type", "application/json")
            val body = request.toString().toByteArray(Charsets.UTF_8)
            connection.setFixedLengthStreamingMode(body.size)
            connection.outputStream.use { it.write(body) }
            if (connection.responseCode == 200) {
                connection.inputStream.bufferedReader().use { JSONObject(it.readText()) }
            } else null
        } finally {
            connection.disconnect()
        }
    }.getOrNull()

    override fun onDestroy() {
        runId = null
        handler.removeCallbacksAndMessages(null)
        fix.cancel()
        wakeLock?.let { if (it.isHeld) it.release() }
        network.shutdownNow()
        super.onDestroy()
    }

    private companion object {
        const val SESSION_MS = 180_000L
        const val NOTIFICATION_ID = 7042
        const val CHANNEL = "efrps_demo_monitoring"
        const val STOP = "efrps.stop_demo_monitoring"
    }
}
