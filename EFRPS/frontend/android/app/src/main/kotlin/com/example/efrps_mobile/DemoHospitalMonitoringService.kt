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
import android.net.Uri
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.location.LocationManagerCompat
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import com.google.android.gms.tasks.Tasks
import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.FirebaseApp

internal val DEMO_RUN_ID = Regex("[a-f0-9]{32}")

/** Debug-only, single-run monitoring session for the ADB-reversed demo. */
internal class DemoHospitalMonitoringService : Service() {
    private val handler = Handler(Looper.getMainLooper())
    private val network = Executors.newSingleThreadExecutor()
    private val fix by lazy { DemoLocationFix(this) }
    private val fallAlarm by lazy { DemoFallAlarm(this, handler) }
    private var runId: String? = null
    private var ownerUid: String? = null
    private var continuousBle = false
    private var stopRequested = false
    private val authorityLost = AtomicBoolean(false)
    private var announced = false
    private var pendingLocation: Map<String, Any>? = null
    private var confirmedSensorFall = false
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
            val requestedOwner = intent.getStringExtra("ownerUid")
            val requestedRun = intent.getStringExtra("runId")
            if (runId == null || (requestedOwner == ownerUid && (requestedRun == null || requestedRun == runId))) stopSelf()
            return START_NOT_STICKY
        }
        if (intent?.action == USER_STOP) {
            if (intent.getStringExtra("runId") == runId) requestUserStop()
            else if (runId == null) stopSelf()
            return START_NOT_STICKY
        }
        if (runId != null) return START_NOT_STICKY
        val requested = intent?.getStringExtra("runId")
        if (requested == null || !DEMO_RUN_ID.matches(requested)) {
            stopSelf()
            return START_NOT_STICKY
        }
        runId = requested
        ownerUid = intent?.getStringExtra("ownerUid")
        continuousBle = ownerUid != null && intent?.getBooleanExtra("continuousBle", false) == true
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
                .apply { if (continuousBle) acquire() else acquire(MAX_SESSION_MS) }
        } catch (_: SecurityException) {
            stopSelf()
            return START_NOT_STICKY
        }
        if (!continuousBle) handler.postDelayed({ stopSelf() }, if (ownerUid == null) SESSION_MS else MAX_SESSION_MS)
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
            this, 0, Intent(this, javaClass).setAction(USER_STOP)
                .setData(Uri.fromParts("efrps-monitoring", runId, null)).putExtra("runId", runId),
            PendingIntent.FLAG_IMMUTABLE,
        ))
        .build()

    private fun requestUserStop() {
        val id = runId ?: return
        if (!continuousBle || confirmedSensorFall) {
            stopSelf()
            return
        }
        if (stopRequested) return
        stopRequested = true
        handler.removeCallbacks(pollTask)
        network.execute {
            val result = post(JSONObject().put("action", "monitoring_stop"))
            handler.post {
                if (runId != id) return@post
                if (authorityLost.get() ||
                    (result != null && result.optString("runId") == id && result.optString("monitoringStatus") == "stopped")
                ) {
                    stopSelf()
                } else {
                    stopRequested = false
                    getSystemService(NotificationManager::class.java).notify(
                        NOTIFICATION_ID, notification("Stop could not be confirmed. Tap Stop to retry."),
                    )
                    schedulePoll()
                }
            }
        }
    }

    private fun showHealth(status: String, confirming: Boolean = false) {
        val text = if (confirming) {
            "Possible fall detected. Open Patient dashboard to respond."
        } else if (status == "captured") {
            "Location available. Monitoring for a fall"
        } else {
            "Location unavailable. Hospital alerts paused; caretaker and family alerts remain enabled"
        }
        if (notificationText == text) return
        notificationText = text
        getSystemService(NotificationManager::class.java).notify(NOTIFICATION_ID, notification(text))
    }

    private fun poll() {
        val id = runId ?: return
        if (stopRequested) return
        val now = SystemClock.elapsedRealtime()
        val manager = getSystemService(LocationManager::class.java)
        val enabled = hasDemoLocationPermission() && manager != null && LocationManagerCompat.isLocationEnabled(manager)
        if (!enabled && (pendingHealth?.get("status") == "captured" ||
                pendingHealth == null && (lastHealthStatus != "unavailable" || now >= nextProbeAt))) {
            pendingHealth = mapOf("status" to "unavailable")
            showHealth("unavailable")
        }
        val isLocked = locked()
        val result = pendingLocation.takeIf { isLocked || confirmedSensorFall }
        val health = pendingHealth
        val action = when {
            result != null -> if (isLocked) "monitoring_location" else "monitoring_location_foreground"
            health != null && !announced && health["status"] == "captured" -> "monitoring_ready"
            health != null -> "monitoring_health"
            else -> "view"
        }
        // If an earlier readiness response was lost, the run may already be triggered.
        val request = JSONObject().put("actor", "patient").put("action", action)
        if (action != "view") request.put("runId", id)
        if (action == "monitoring_ready" && continuousBle) request.put("continuousBle", true)
        if (result != null) request.put("location", JSONObject(result))
        else if (health != null) request.put("location", JSONObject(health))
        network.execute {
            val posted = post(request)
            val response = posted ?: if (!authorityLost.get()) post(JSONObject().put("actor", "patient").put("action", "view")) else null
            handler.post {
                if (runId != id || stopRequested) return@post
                if (authorityLost.get()) {
                    stopSelf()
                    return@post
                }
                if (response != null) {
                    if (response.optString("runId") != id || response.optString("locationStatus") == "captured" ||
                        response.optString("monitoringStatus") == "stopped" ||
                        response.optBoolean("monitoringSessionExpired")
                    ) {
                        stopSelf()
                        return@post
                    }
                    val prompt = response.optJSONObject("fallConfirmation")
                    val promptId = prompt?.optString("id")?.takeIf { ownerUid != null && DEMO_RUN_ID.matches(it) }
                    val remaining = prompt?.optLong("remainingMs", 0) ?: 0
                    fallAlarm.update(promptId, remaining - (SystemClock.elapsedRealtime() - now))
                    if (promptId != null && remaining > 0) {
                        showHealth(lastHealthStatus ?: "unavailable", confirming = true)
                    } else if (notificationText?.startsWith("Possible fall") == true) {
                        showHealth(if (lastHealthStatus == "available") "captured" else "unavailable")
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
                            confirmedSensorFall = ownerUid != null && response.optBoolean("confirmedSensorFall")
                            if (incidentObservedAt == 0L) incidentObservedAt = SystemClock.elapsedRealtimeNanos()
                            if (pendingLocation == null && !fix.inProgress && (locked() || confirmedSensorFall) &&
                                SystemClock.elapsedRealtime() >= nextIncidentFixAt
                            ) {
                                fix.request(minElapsedRealtimeNanos = incidentObservedAt) { location ->
                                    if (runId != id) return@request
                                    if (locked() || confirmedSensorFall) {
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
        val owner = ownerUid
        val auth = if (owner != null) runCatching {
            FirebaseAuth.getInstance(FirebaseApp.getInstance("efrps-patient-monitoring"))
        }.getOrNull() else null
        val user = auth?.currentUser
        if (owner != null && (user?.uid != owner || auth?.app?.options?.projectId != "efrps-development-35b58")) {
            authorityLost.set(true)
            return@runCatching null
        }
        val token = if (owner != null) Tasks.await(user!!.getIdToken(false), 3, TimeUnit.SECONDS).token else null
        if (owner != null && (token.isNullOrEmpty() || auth?.currentUser?.uid != owner)) {
            authorityLost.set(true)
            return@runCatching null
        }
        val outgoing = JSONObject(request.toString())
        if (owner != null) {
            outgoing.remove("actor")
            outgoing.put("runId", runId)
        }
        val connection = URL(if (owner != null) "http://127.0.0.1:18275/v1/patient-monitoring"
            else "http://127.0.0.1:18274/v1/hospital-demo")
            .openConnection(java.net.Proxy.NO_PROXY) as HttpURLConnection
        try {
            connection.instanceFollowRedirects = false
            connection.connectTimeout = 3_000
            connection.readTimeout = 3_000
            connection.requestMethod = "POST"
            connection.doOutput = true
            connection.setRequestProperty("Content-Type", "application/json")
            if (token != null) connection.setRequestProperty("Authorization", "Bearer $token")
            val body = outgoing.toString().toByteArray(Charsets.UTF_8)
            connection.setFixedLengthStreamingMode(body.size)
            connection.outputStream.use { it.write(body) }
            val status = connection.responseCode
            if (owner != null && (status in listOf(401, 403) ||
                    status == 409 && outgoing.optString("action") != "monitoring_stop")) authorityLost.set(true)
            if (status != 200) return@runCatching null
            val response = connection.inputStream.use { stream ->
                val bytes = ByteArray(65537)
                var count = 0
                while (count < bytes.size) {
                    val read = stream.read(bytes, count, bytes.size - count)
                    if (read < 0) break
                    count += read
                }
                if (count > 65536) return@runCatching null
                JSONObject(String(bytes, 0, count, Charsets.UTF_8))
            }
            if (owner == null) response else {
                if (auth?.currentUser?.uid != owner || response.optString("ownerUid") != owner ||
                    response.optString("projectId") != "efrps-development-35b58" || response.optString("role") != "patient" ||
                    response.optInt("schemaVersion") != 1 || !response.isNull("hospitalId")
                ) {
                    authorityLost.set(true)
                    null
                } else response.optJSONObject("result")
            }
        } finally {
            connection.disconnect()
        }
    }.getOrNull()

    override fun onDestroy() {
        runId = null
        handler.removeCallbacksAndMessages(null)
        fallAlarm.silence()
        fix.cancel()
        wakeLock?.let { if (it.isHeld) it.release() }
        network.shutdownNow()
        super.onDestroy()
    }

    private companion object {
        const val SESSION_MS = 180_000L
        const val MAX_SESSION_MS = SESSION_MS + 75_000L
        const val NOTIFICATION_ID = 7042
        const val CHANNEL = "efrps_demo_monitoring"
        const val STOP = "efrps.stop_demo_monitoring"
        const val USER_STOP = "efrps.user_stop_demo_monitoring"
    }
}
