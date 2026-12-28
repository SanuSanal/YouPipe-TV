package com.youpipe.tv

import android.app.Activity
import android.content.Context
import android.media.AudioManager
import android.net.ConnectivityManager
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.Build
import android.provider.Settings
import android.util.Log
import android.view.KeyEvent
import android.view.View
import io.flutter.embedding.android.FlutterActivity
import java.net.Inet4Address

/**
 * What the phone link (lib/player/link.dart, docs/link.md) needs from Android: announcing the app on the Wi-Fi so a
 * phone finds it, pressing the remote's buttons in this app, and the TV's volume.
 */
class PhoneLink(
    private val activity: Activity,
) {
    private val nsd = activity.applicationContext.getSystemService(NsdManager::class.java)
    private val audio = activity.getSystemService(AudioManager::class.java)
    private var registration: NsdManager.RegistrationListener? = null

    fun announce(port: Int) {
        unannounce()
        val info =
            NsdServiceInfo().apply {
                serviceName = name()
                serviceType = SERVICE_TYPE
                setPort(port)
                // Android's resolver may answer with an IPv6 address only.
                address()?.let { setAttribute("ip", it) }
            }
        val listener =
            object : NsdManager.RegistrationListener {
                override fun onServiceRegistered(info: NsdServiceInfo) {
                    Log.d("YouPipe", "link: announced as ${info.serviceName} on port $port")
                }

                override fun onRegistrationFailed(
                    info: NsdServiceInfo,
                    error: Int,
                ) {
                    Log.w("YouPipe", "link: announcing failed ($error)")
                }

                override fun onServiceUnregistered(info: NsdServiceInfo) = Unit

                override fun onUnregistrationFailed(
                    info: NsdServiceInfo,
                    error: Int,
                ) = Unit
            }
        registration = listener
        nsd.registerService(info, NsdManager.PROTOCOL_DNS_SD, listener)
    }

    fun unannounce() {
        registration?.let { runCatching { nsd.unregisterService(it) } }
        registration = null
    }

    /** One press of a remote button, the way the TV's own remote delivers it. */
    fun press(key: String) {
        val code =
            when (key) {
                "up" -> KeyEvent.KEYCODE_DPAD_UP
                "down" -> KeyEvent.KEYCODE_DPAD_DOWN
                "left" -> KeyEvent.KEYCODE_DPAD_LEFT
                "right" -> KeyEvent.KEYCODE_DPAD_RIGHT
                "ok" -> KeyEvent.KEYCODE_DPAD_CENTER
                else -> return
            }
        // To Flutter's view itself: through the activity a key only reaches a view with focus, and there's none until the
        // TV's own remote was used.
        val view = activity.findViewById<View>(FlutterActivity.FLUTTER_VIEW_ID) ?: return
        view.dispatchKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, code))
        view.dispatchKeyEvent(KeyEvent(KeyEvent.ACTION_UP, code))
    }

    /** 0 to 1; null where the TV leaves the volume to a receiver or soundbar. */
    fun volume(): Double? {
        if (audio.isVolumeFixed) return null
        return audio.getStreamVolume(AudioManager.STREAM_MUSIC).toDouble() / audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
    }

    fun setVolume(volume: Double) {
        val max = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        runCatching { audio.setStreamVolume(AudioManager.STREAM_MUSIC, Math.round(volume * max).toInt(), 0) }
            .onFailure { Log.w("YouPipe", "link: volume: $it") }
    }

    private fun name(): String =
        Settings.Global.getString(activity.contentResolver, Settings.Global.DEVICE_NAME)?.takeIf { it.isNotBlank() }
            ?: Build.MODEL

    private fun address(): String? {
        val connectivity = activity.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        return connectivity
            .getLinkProperties(connectivity.activeNetwork)
            ?.linkAddresses
            ?.map { it.address }
            ?.firstOrNull { it is Inet4Address && !it.isLoopbackAddress }
            ?.hostAddress
    }

    companion object {
        private const val SERVICE_TYPE = "_youpipe-tv._tcp"
    }
}
