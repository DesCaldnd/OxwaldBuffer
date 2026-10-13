package app.buffer.buffer_app

import android.content.Context
import android.net.wifi.WifiManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Local network delivery of clips (spec/lan.md), channel `app.buffer/lan`:
 * `setMulticastLock {on}` acquires / releases a [WifiManager.MulticastLock]
 * while buffer_core's LAN discovery runs. Without it many devices filter
 * broadcast datagrams (the discovery beacons) to save power.
 */
object LanMulticast {
    private var lock: WifiManager.MulticastLock? = null

    fun register(messenger: BinaryMessenger, context: Context) {
        val app = context.applicationContext
        MethodChannel(messenger, "app.buffer/lan").setMethodCallHandler { call, result ->
            when (call.method) {
                "setMulticastLock" -> {
                    try {
                        set(app, call.argument<Boolean>("on") == true)
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("lan", e.toString(), null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    @Synchronized
    private fun set(context: Context, on: Boolean) {
        if (on) {
            if (lock?.isHeld == true) return
            val wifi = context.getSystemService(Context.WIFI_SERVICE) as WifiManager? ?: return
            val l = wifi.createMulticastLock("buffer-lan")
            l.setReferenceCounted(false)
            l.acquire()
            lock = l
        } else {
            release()
        }
    }

    @Synchronized
    fun release() {
        try {
            lock?.let { if (it.isHeld) it.release() }
        } catch (_: Exception) {}
        lock = null
    }
}
