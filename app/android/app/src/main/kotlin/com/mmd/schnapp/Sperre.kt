package com.mmd.schnapp

import android.app.KeyguardManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import io.flutter.plugin.common.EventChannel

private const val NACHSEHEN_MS = 1000L

/**
 * Reports whether the phone needs a code, finger or face to open: once at the start, then at every
 * change. A dark screen or a lock screen to swipe away is not a lock; the phone may lock later or
 * never, and Android does not announce it.
 */
class Sperre(private val kontext: Context) : EventChannel.StreamHandler {
    private val takt = Handler(Looper.getMainLooper())
    private var empfaenger: BroadcastReceiver? = null

    override fun onListen(argumente: Any?, senke: EventChannel.EventSink) {
        onCancel(null)
        val sperre = kontext.getSystemService(KeyguardManager::class.java)
        val strom = kontext.getSystemService(PowerManager::class.java)
        var zuletzt: Boolean? = null
        fun melden(gesperrt: Boolean) {
            if (gesperrt == zuletzt) return
            zuletzt = gesperrt
            senke.success(mapOf("gesperrt" to gesperrt, "zeit" to System.currentTimeMillis()))
        }
        fun nachsehen() {
            takt.removeCallbacksAndMessages(null)
            val gesperrt = sperre.isDeviceLocked
            melden(gesperrt)
            if (!gesperrt && !strom.isInteractive) takt.postDelayed(::nachsehen, NACHSEHEN_MS)
        }

        val neu = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) = nachsehen()
        }
        val filter = IntentFilter(Intent.ACTION_SCREEN_OFF).apply {
            addAction(Intent.ACTION_SCREEN_ON)
            addAction(Intent.ACTION_USER_PRESENT)
        }
        kontext.registerReceiver(neu, filter)
        empfaenger = neu
        nachsehen()
    }

    override fun onCancel(argumente: Any?) {
        takt.removeCallbacksAndMessages(null)
        empfaenger?.let(kontext::unregisterReceiver)
        empfaenger = null
    }
}
