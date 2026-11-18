package com.example.efrps_mobile

import android.content.Context
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.media.RingtoneManager
import android.os.Build
import android.os.Handler
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager

/** A bounded phone-local alert, independent of the Flutter dashboard. */
internal class DemoFallAlarm(private val context: Context, private val handler: Handler) {
    private var observedId: String? = null
    private var player: MediaPlayer? = null
    private var vibrator: Vibrator? = null
    private val stopTask = Runnable { silence() }

    fun update(id: String?, remainingMs: Long) {
        if (id == null || remainingMs <= 0) {
            silence()
            return
        }
        if (id == observedId) return
        silence()
        observedId = id
        val attributes = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_ALARM)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()
        runCatching {
            val tone = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)
            player = MediaPlayer.create(context, tone, null, attributes, 0)
            player?.apply { isLooping = true; start() }
        }
        runCatching { vibrate(attributes) }
        handler.postDelayed(stopTask, remainingMs.coerceAtMost(20_000))
    }

    @Suppress("DEPRECATION")
    private fun vibrate(attributes: AudioAttributes) {
        vibrator = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            context.getSystemService(VibratorManager::class.java)?.defaultVibrator
        } else {
            context.getSystemService(Vibrator::class.java)
        }
        val pattern = longArrayOf(0, 450, 450)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            vibrator?.vibrate(VibrationEffect.createWaveform(pattern, 0), attributes)
        } else {
            vibrator?.vibrate(pattern, 0, attributes)
        }
    }

    fun silence() {
        handler.removeCallbacks(stopTask)
        runCatching { player?.release() }
        player = null
        runCatching { vibrator?.cancel() }
        vibrator = null
    }
}
