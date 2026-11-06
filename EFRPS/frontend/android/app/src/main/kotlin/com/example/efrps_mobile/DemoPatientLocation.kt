package com.example.efrps_mobile

import android.Manifest.permission.ACCESS_COARSE_LOCATION
import android.Manifest.permission.ACCESS_FINE_LOCATION
import android.annotation.SuppressLint
import android.app.Activity
import android.content.pm.PackageManager.PERMISSION_GRANTED
import android.location.Location
import android.location.LocationManager
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import androidx.core.location.LocationManagerCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executor

/** One foreground fix for the local hospital demo. */
internal class DemoPatientLocation(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "efrps/demo_patient_location")
    private val handler = Handler(Looper.getMainLooper())
    private val mainExecutor = Executor { handler.post(it) }
    private val timeout = Runnable { finish("unavailable") }
    private var pending: MethodChannel.Result? = null
    private val activeFixes = mutableListOf<CancellationSignal>()

    init {
        channel.setMethodCallHandler { call, result ->
            when {
                call.method != "currentLocation" -> result.notImplemented()
                pending != null -> result.error("busy", "Location request already active.", null)
                else -> {
                    pending = result
                    if (hasPermission(ACCESS_FINE_LOCATION) || hasPermission(ACCESS_COARSE_LOCATION)) {
                        capture()
                    } else {
                        activity.requestPermissions(
                            arrayOf(ACCESS_FINE_LOCATION, ACCESS_COARSE_LOCATION), PERMISSION_REQUEST,
                        )
                    }
                }
            }
        }
    }

    fun onPermissionResult(requestCode: Int) {
        if (requestCode == PERMISSION_REQUEST && pending != null) {
            capture()
        }
    }

    private fun hasPermission(permission: String) =
        activity.checkSelfPermission(permission) == PERMISSION_GRANTED

    @SuppressLint("MissingPermission") // Permissions are checked immediately before capture.
    private fun capture() {
        val precise = hasPermission(ACCESS_FINE_LOCATION)
        if (!precise && !hasPermission(ACCESS_COARSE_LOCATION)) {
            finish("permission_denied")
            return
        }
        val manager = activity.getSystemService(LocationManager::class.java)
        if (manager == null) {
            finish("unavailable")
            return
        }
        val providers = manager.getProviders(true).filter {
            it == "fused" || it == LocationManager.NETWORK_PROVIDER ||
                (precise && it == LocationManager.GPS_PROVIDER)
        }
        handler.postDelayed(timeout, 12_000)
        var remaining = providers.size
        for (provider in providers) {
            val signal = CancellationSignal()
            activeFixes.add(signal)
            try {
                LocationManagerCompat.getCurrentLocation(manager, provider, signal, mainExecutor) { fix ->
                    if (activeFixes.remove(signal)) {
                        remaining--
                        if (fix != null && fix.hasAccuracy()) {
                            finish("captured", fix)
                        } else if (remaining == 0) {
                            finish("unavailable")
                        }
                    }
                }
            } catch (_: IllegalArgumentException) {
                activeFixes.remove(signal)
                remaining--
            } catch (_: SecurityException) {
                activeFixes.remove(signal)
                remaining--
            }
        }
        if (remaining == 0) finish("unavailable")
    }

    private fun finish(status: String, fix: Location? = null) {
        val result = pending ?: return
        pending = null
        handler.removeCallbacks(timeout)
        activeFixes.forEach { it.cancel() }
        activeFixes.clear()
        result.success(buildMap<String, Any> {
            put("status", status)
            if (fix != null) {
                put("latitude", fix.latitude)
                put("longitude", fix.longitude)
                put("accuracyM", fix.accuracy.toDouble())
            }
        })
    }

    fun stopCapture() {
        if (activeFixes.isNotEmpty()) finish("unavailable")
    }

    fun close() {
        channel.setMethodCallHandler(null)
        finish("unavailable")
    }

    private companion object {
        const val PERMISSION_REQUEST = 7041
    }
}
