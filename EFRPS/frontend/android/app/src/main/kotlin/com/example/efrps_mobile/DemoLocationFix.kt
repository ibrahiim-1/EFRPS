package com.example.efrps_mobile

import android.Manifest.permission.ACCESS_COARSE_LOCATION
import android.Manifest.permission.ACCESS_FINE_LOCATION
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager.PERMISSION_GRANTED
import android.location.Location
import android.location.LocationManager
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import androidx.core.location.LocationManagerCompat
import java.util.concurrent.Executor

internal fun Context.hasDemoLocationPermission() =
    checkSelfPermission(ACCESS_FINE_LOCATION) == PERMISSION_GRANTED ||
        checkSelfPermission(ACCESS_COARSE_LOCATION) == PERMISSION_GRANTED

/** A single bounded Android location fix. Call and cancel on the main thread. */
internal class DemoLocationFix(private val context: Context) {
    private val handler = Handler(Looper.getMainLooper())
    private val mainExecutor = Executor { handler.post(it) }
    private val timeout = Runnable { finish("unavailable") }
    private var onResult: ((Map<String, Any>) -> Unit)? = null
    private val activeFixes = mutableListOf<CancellationSignal>()
    val inProgress get() = onResult != null

    @SuppressLint("MissingPermission") // Permissions are checked immediately before capture.
    fun request(minElapsedRealtimeNanos: Long = 0L, callback: (Map<String, Any>) -> Unit) {
        if (inProgress) return
        onResult = callback
        val precise = context.checkSelfPermission(ACCESS_FINE_LOCATION) == PERMISSION_GRANTED
        if (!context.hasDemoLocationPermission()) {
            finish("permission_denied")
            return
        }
        val manager = context.getSystemService(LocationManager::class.java)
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
                        val age = fix?.let { (SystemClock.elapsedRealtimeNanos() - it.elapsedRealtimeNanos) / 1_000_000 }
                        if (fix != null && fix.hasAccuracy() && fix.accuracy.isFinite() &&
                            fix.accuracy >= 0 && age != null && age in 0..30_000 &&
                            fix.elapsedRealtimeNanos >= minElapsedRealtimeNanos &&
                            fix.latitude.isFinite() && fix.longitude.isFinite()
                        ) {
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
        val callback = onResult ?: return
        cancel()
        callback(buildMap {
            put("status", status)
            if (fix != null) {
                put("latitude", fix.latitude)
                put("longitude", fix.longitude)
                put("accuracyM", fix.accuracy.toDouble())
            }
        })
    }

    fun cancel() {
        onResult = null
        handler.removeCallbacks(timeout)
        activeFixes.forEach { it.cancel() }
        activeFixes.clear()
    }
}
