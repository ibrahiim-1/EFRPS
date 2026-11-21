package com.example.efrps_mobile

import android.Manifest.permission.ACCESS_COARSE_LOCATION
import android.Manifest.permission.ACCESS_FINE_LOCATION
import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.location.LocationManager
import androidx.core.content.ContextCompat
import androidx.core.location.LocationManagerCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Android bridge for the local hospital demo. */
internal class DemoPatientLocation(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "efrps/demo_patient_location")
    private val fix = DemoLocationFix(activity)
    private var pending: MethodChannel.Result? = null

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "currentLocation" -> requestPermissionOrCapture(result)
                "startMonitoring" -> startMonitoring(
                    call.argument<String>("runId"), call.argument<String>("ownerUid"),
                    call.argument<Boolean>("continuousBle") == true, result,
                )
                "stopMonitoring" -> {
                    val owner = call.argument<String>("ownerUid")
                    try {
                        val intent = Intent(activity, DemoHospitalMonitoringService::class.java)
                        if (owner == null) activity.stopService(intent)
                        else activity.startService(intent.setAction("efrps.stop_demo_monitoring")
                            .putExtra("ownerUid", owner).putExtra("runId", call.argument<String>("runId")))
                        result.success(null)
                    } catch (_: IllegalStateException) {
                        result.error("stop_unavailable", "Monitoring will stop when its account check completes.", null)
                    }
                }
                "openIncidentLocation" -> {
                    val latitude = call.argument<Number>("latitude")?.toDouble()
                    val longitude = call.argument<Number>("longitude")?.toDouble()
                    if (latitude == null || longitude == null || !latitude.isFinite() || !longitude.isFinite() ||
                        latitude !in -90.0..90.0 || longitude !in -180.0..180.0
                    ) {
                        result.error("invalid_location", "Patient location is unavailable.", null)
                    } else {
                        val uri = Uri.parse("https://www.google.com/maps/search/").buildUpon()
                            .appendQueryParameter("api", "1")
                            .appendQueryParameter("query", "$latitude,$longitude").build()
                        try {
                            activity.startActivity(Intent(Intent.ACTION_VIEW, uri))
                            result.success(null)
                        } catch (_: android.content.ActivityNotFoundException) {
                            result.error("maps_unavailable", "No app can open the patient location.", null)
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun startMonitoring(runId: String?, ownerUid: String?, continuousBle: Boolean, result: MethodChannel.Result) {
        val manager = activity.getSystemService(LocationManager::class.java)
        if (runId == null || !DEMO_RUN_ID.matches(runId)) {
            result.error("invalid_run", "Start a fresh demo monitoring run.", null)
        } else if (!activity.hasDemoLocationPermission() ||
            manager == null || !LocationManagerCompat.isLocationEnabled(manager)
        ) {
            result.error("location_required", "Enable Location and allow it while using the app.", null)
        } else {
            try {
                // Do not reuse a previous account/run's service after switching login.
                activity.stopService(Intent(activity, DemoHospitalMonitoringService::class.java))
                ContextCompat.startForegroundService(
                    activity,
                    Intent(activity, DemoHospitalMonitoringService::class.java).putExtra("runId", runId)
                        .putExtra("ownerUid", ownerUid).putExtra("continuousBle", continuousBle),
                )
                result.success(null)
            } catch (_: IllegalStateException) {
                result.error("start_failed", "Open Patient and try starting monitoring again.", null)
            } catch (_: SecurityException) {
                result.error("start_failed", "Android could not start location monitoring.", null)
            }
        }
    }

    private fun requestPermissionOrCapture(result: MethodChannel.Result) {
        if (pending != null) {
            result.error("busy", "Location request already active.", null)
            return
        }
        pending = result
        if (activity.hasDemoLocationPermission()) {
            capture()
        } else {
            activity.requestPermissions(
                arrayOf(ACCESS_FINE_LOCATION, ACCESS_COARSE_LOCATION), PERMISSION_REQUEST,
            )
        }
    }

    fun onPermissionResult(requestCode: Int) {
        if (requestCode == PERMISSION_REQUEST && pending != null) capture()
    }

    private fun capture() = fix.request { result ->
        pending?.success(result)
        pending = null
    }

    fun stopCapture() {
        if (fix.inProgress) finishUnavailable()
    }

    private fun finishUnavailable() {
        fix.cancel()
        pending?.success(mapOf("status" to "unavailable"))
        pending = null
    }

    fun close() {
        channel.setMethodCallHandler(null)
        finishUnavailable()
    }

    private companion object {
        const val PERMISSION_REQUEST = 7041
    }
}
