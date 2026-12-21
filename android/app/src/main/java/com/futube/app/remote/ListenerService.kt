package com.futube.app.remote

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.util.Log
import com.futube.app.FTubeApplication
import com.futube.app.R

/**
 * Keeps fTube reachable while another app is on screen: the sync server's command channel (the
 * web page's "Play on this TV", and the TV showing as online there) and the :8090 link receiver.
 * A play request brings fTube to the front. It is a foreground service so Android neither freezes
 * nor reclaims the process on a TV with little RAM. Started with the app, at boot and after an
 * update.
 */
class ListenerService : Service() {
    private val container get() = (application as FTubeApplication).container

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // A service started with startForegroundService() must reach startForeground() even when
        // it is about to stop, or Android kills the whole app.
        val promoted = runCatching { promote() }.onFailure { Log.w(TAG, "not promoted: ${it.javaClass.simpleName}") }.isSuccess
        if (!promoted || !container.wantsListener) {
            container.setListening(false)
            stopSelf(startId)
            return START_NOT_STICKY
        }
        container.setListening(true)
        return START_STICKY
    }

    override fun onDestroy() {
        container.setListening(false)
        super.onDestroy()
    }

    private fun promote() {
        val manager = getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(NotificationChannel(CHANNEL, "Remote listener", NotificationManager.IMPORTANCE_MIN))
        val notification = Notification.Builder(this, CHANNEL)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("fTube is ready for links from your phone and the web page")
            .setOngoing(true)
            .build()
        if (Build.VERSION.SDK_INT >= 34) startForeground(ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        else startForeground(ID, notification)
    }

    companion object {
        private const val TAG = "fTubeListener"
        private const val CHANNEL = "listener"
        private const val ID = 8090

        fun start(context: Context) {
            runCatching { context.startForegroundService(Intent(context, ListenerService::class.java)) }
                .onFailure { Log.w(TAG, "not started: ${it.javaClass.simpleName}") }
        }
    }
}

/** Starts the listener when the TV boots and after fTube is updated. */
class ListenerStarter : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == Intent.ACTION_BOOT_COMPLETED || intent.action == Intent.ACTION_MY_PACKAGE_REPLACED) {
            ListenerService.start(context)
        }
    }
}
