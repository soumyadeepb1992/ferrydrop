package app.ferrydrop.transfer

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager

/**
 * Keeps transfers running while the screen is off or another app is open. The
 * transfers themselves happen in Dart.
 */
class SharingService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null
    private var lastStart = 0

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val notification = createNotification()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIFICATION,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE,
            )
        } else {
            startForeground(NOTIFICATION, notification)
        }
        lastStart = startId
        running = this
        if (!isNeeded) {
            finish()
        } else if (wakeLock == null) {
            acquireLocks()
        }
        return START_NOT_STICKY
    }

    /** Stops, unless Android still has to deliver another start. */
    private fun finish() = stopSelf(lastStart)

    // The user swiped the app away, which also stops the Dart code.
    override fun onTaskRemoved(rootIntent: Intent?) = stop()

    override fun onDestroy() {
        running = null
        wakeLock?.release()
        wifiLock?.release()
        super.onDestroy()
    }

    @Suppress("DEPRECATION", "WakelockTimeout")
    private fun acquireLocks() {
        val power = getSystemService(Context.POWER_SERVICE) as PowerManager
        wakeLock = power
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "ferrydrop:sharing")
            .apply { acquire() }
        val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
        // Deprecated in favour of a mode that only works with the screen on.
        wifiLock = wifi
            .createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "ferrydrop:sharing")
            .apply { acquire() }
    }

    private fun createNotification(): Notification {
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL, "Sharing", NotificationManager.IMPORTANCE_LOW),
            )
            Notification.Builder(this, CHANNEL)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val openApp = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE,
        )
        return builder
            .setSmallIcon(R.drawable.ic_launcher_monochrome)
            .setContentTitle("FerryDrop is sharing")
            .setContentText("Tap to see your transfers or to stop.")
            .setContentIntent(openApp)
            .setOngoing(true)
            .build()
    }

    companion object {
        private const val CHANNEL = "sharing"
        private const val NOTIFICATION = 1

        // Only used on the main thread.
        private var isNeeded = false
        private var running: SharingService? = null

        fun start(context: Context) {
            isNeeded = true
            val intent = Intent(context, SharingService::class.java)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        /**
         * A short transfer can end before the service has started. Android closes
         * the whole app if a service is stopped before it shows its notification,
         * so in that case the service stops itself right after that.
         */
        fun stop() {
            isNeeded = false
            running?.finish()
        }
    }
}
