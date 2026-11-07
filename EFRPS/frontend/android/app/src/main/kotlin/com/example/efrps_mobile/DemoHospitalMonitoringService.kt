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
import android.os.SystemClock
import android.location.LocationManager
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.location.LocationManagerCompat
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
    private var pendingHealth: Map<String, Any>? = null
    private var lastHealthStatus: String? = null
    private var nextProbeAt = 0L
    private var nextIncidentFixAt = 0L
    private var incidentObservedAt = 0L
    private var notificationText: String? = null
    private val pollTask = Runnable { poll() }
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
            val notification = notification("Checking location before monitoring can start")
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

    private fun notification(text: String) = NotificationCompat.Builder(this, CHANNEL)
        .setSmallIcon(android.R.drawable.ic_menu_mylocation)
        .setContentTitle("EFRPS demo monitoring")
        .setContentText(text)
        .setStyle(NotificationCompat.BigTextStyle().bigText(text))
        .setOngoing(true)
        .addAction(0, "Stop", PendingIntent.getService(
            this, 0, Intent(this, javaClass).setAction(STOP), PendingIntent.FLAG_IMMUTABLE,
        ))
        .build()

    private fun showHealth(status: String) {
        val text = if (status == "captured") {
            "Location available. Waiting for a locked-screen demo fall"
        } else {
            "Location unavailable. Hospital alerts paused; caretaker and family alerts remain enabled"
        }
        if (notificationText == text) return
        notificationText = text
        getSystemService(NotificationManager::class.java).notify(NOTIFICATION_ID, notification(text))
    }

    private fun poll() {
        val id = runId ?: return
        val now = SystemClock.elapsedRealtime()
        val manager = getSystemService(LocationManager::class.java)
        val enabled = hasDemoLocationPermission() && manager != null && LocationManagerCompat.isLocationEnabled(manager)
        if (!enabled && (pendingHealth?.get("status") == "captured" ||
                pendingHealth == null && (lastHealthStatus != "unavailable" || now >= nextProbeAt))) {
            pendingHealth = mapOf("status" to "unavailable")
            showHealth("unavailable")
        }
        val result = pendingLocation.takeIf { locked() }
        val health = pendingHealth
        val action = when {
            result != null -> "monitoring_location"
            health != null && !announced && health["status"] == "captured" -> "monitoring_ready"
            health != null -> "monitoring_health"
            else -> "view"
        }
        // If an earlier readiness response was lost, the run may already be triggered.
        val request = JSONObject().put("actor", "patient").put("action", action)
        if (action != "view") request.put("runId", id)
        if (result != null) request.put("location", JSONObject(result))
        else if (health != null) request.put("location", JSONObject(health))
        network.execute {
            val posted = post(request)
            val response = posted ?: post(JSONObject().put("actor", "patient").put("action", "view"))
            handler.post {
                if (runId != id) return@post
                if (response != null) {
                    if (response.optString("runId") != id || response.optString("locationStatus") == "captured" ||
                        response.optBoolean("monitoringSessionExpired")
                    ) {
                        stopSelf()
                        return@post
                    }
                    if (posted != null && health != null && result == null) {
                        if (pendingHealth === health) pendingHealth = null
                        lastHealthStatus = if (health["status"] == "captured") "available" else "unavailable"
                        nextProbeAt = SystemClock.elapsedRealtime() + 10_000
                    }
                    if (posted != null && result != null) {
                        if (pendingLocation === result) pendingLocation = null
                        nextIncidentFixAt = SystemClock.elapsedRealtime() + 5_000
                    }
                    when (response.optString("monitoringStatus")) {
                        "ready" -> announced = true
                        "triggered" -> {
                            announced = true
                            if (incidentObservedAt == 0L) incidentObservedAt = SystemClock.elapsedRealtimeNanos()
                            if (pendingLocation == null && !fix.inProgress && locked() &&
                                SystemClock.elapsedRealtime() >= nextIncidentFixAt
                            ) {
                                fix.request(minElapsedRealtimeNanos = incidentObservedAt) { location ->
                                    if (runId != id) return@request
                                    if (locked()) {
                                        pendingLocation = location
                                        pendingHealth = location
                                        showHealth(location["status"] as String)
                                    }
                                    schedulePoll()
                                }
                                return@post
                            }
                        }
                    }
                    // A fresh fix is required before readiness; probe again while waiting
                    // so a lost location never silently looks healthy on the dashboard.
                    if (response.optString("monitoringStatus") != "triggered" && enabled &&
                        pendingHealth == null && !fix.inProgress && SystemClock.elapsedRealtime() >= nextProbeAt
                    ) {
                        fix.request { location ->
                            if (runId != id) return@request
                            pendingHealth = location
                            showHealth(location["status"] as String)
                            schedulePoll()
                        }
                        return@post
                    }
                }
                schedulePoll()
            }
        }
    }

    private fun schedulePoll() {
        handler.removeCallbacks(pollTask)
        handler.postDelayed(pollTask, 2_000)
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
