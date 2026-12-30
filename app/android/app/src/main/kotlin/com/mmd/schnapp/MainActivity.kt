package com.mmd.schnapp

import android.Manifest
import android.app.NotificationManager
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

private const val ANFRAGE = 4711
private const val ORTUNG_KANAL = "geolocator_channel_01"

class MainActivity : FlutterActivity() {
    private var wartet: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "schnapp/benachrichtigung")
            .setMethodCallHandler { aufruf, antwort ->
                if (aufruf.method == "erlauben") erlauben(antwort) else antwort.notImplemented()
            }
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "schnapp/sperre")
            .setStreamHandler(Sperre(applicationContext))
    }

    private fun erlauben(antwort: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
        ) {
            antwort.success(sichtbar())
            return
        }
        wartet?.success(false)
        wartet = antwort
        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), ANFRAGE)
    }

    /** Notifications can also be off for the whole app or only for the channel of geolocator. */
    private fun sichtbar(): Boolean {
        val dienst = getSystemService(NotificationManager::class.java)
        if (!dienst.areNotificationsEnabled()) return false
        return Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
            dienst.getNotificationChannel(ORTUNG_KANAL)?.importance != NotificationManager.IMPORTANCE_NONE
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != ANFRAGE) return
        wartet?.success(grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED && sichtbar())
        wartet = null
    }
}
