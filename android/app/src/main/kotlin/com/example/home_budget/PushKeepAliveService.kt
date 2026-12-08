package com.example.home_budget

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.util.Log

/**
 * Foreground-служба-«якорь» перехвата push-уведомлений банков.
 *
 * Перехват делает сервис плагина `flutter_notification_listener`
 * (`NotificationsHandlerService`) — его мы не трогаем. Проблема плагина в том,
 * что он запускает `NotificationListenerService` в фоне, и Android убивает
 * процесс приложения, когда оно уходит в фон/закрывается — push перестают
 * ловиться.
 *
 * Эта служба не делает ничего полезного сама по себе: она держит процесс
 * приложения в foreground-состоянии (постоянное уведомление), поэтому системный
 * слушатель уведомлений плагина продолжает работать в фоне и после того, как
 * приложение закрыто. `START_STICKY` — чтобы Android перезапустил службу, если
 * процесс всё-таки выгрузил.
 *
 * Включается/выключается из Flutter через MethodChannel
 * `home_budget/push_keepalive` (методы `start` / `stop`) — см. MainActivity.
 */
class PushKeepAliveService : Service() {

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        createNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            Log.i(TAG, "stop push keep-alive service")
            stopForegroundCompat()
            stopSelf()
            return START_NOT_STICKY
        }

        return try {
            startForegroundCompat(buildNotification())
            Log.i(TAG, "push keep-alive service is running in foreground")
            START_STICKY
        } catch (e: Exception) {
            // Например, ForegroundServiceStartNotAllowedException на Android 12+,
            // если систему попросили из фона. Не роняем приложение.
            Log.e(TAG, "can't start foreground service: ${e.message}", e)
            stopSelf()
            START_NOT_STICKY
        }
    }

    override fun onDestroy() {
        Log.i(TAG, "push keep-alive service destroyed")
        stopForegroundCompat()
        super.onDestroy()
    }

    // ================= NOTIFICATION =================

    /** Канал уведомления (Android 8+): тихий, без звука и вибрации. */
    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (manager.getNotificationChannel(CHANNEL_ID) != null) return
        val channel = NotificationChannel(
            CHANNEL_ID,
            "Перехват push банков",
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            description =
                "Постоянное уведомление, пока включён перехват push-уведомлений банков"
            setShowBadge(false)
            enableVibration(false)
            setSound(null, null)
        }
        manager.createNotificationChannel(channel)
    }

    /** Постоянное уведомление-«якорь» с переходом в приложение по тапу. */
    @Suppress("DEPRECATION")
    private fun buildNotification(): Notification {
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            Notification.Builder(this)
        }

        builder
            .setContentTitle("Бухгалтерия")
            .setContentText("Перехват push банков включён")
            .setSmallIcon(notificationIcon())
            .setOngoing(true)
            .setShowWhen(false)
            .setCategory(Notification.CATEGORY_SERVICE)
            .setContentIntent(openAppIntent())

        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            builder.setPriority(Notification.PRIORITY_LOW)
        }

        return builder.build()
    }

    /** Иконка: ic_stat_notify, иначе иконка приложения. */
    private fun notificationIcon(): Int {
        val statusIcon = resources.getIdentifier("ic_stat_notify", "drawable", packageName)
        if (statusIcon != 0) return statusIcon
        val launcherIcon = resources.getIdentifier("ic_launcher", "mipmap", packageName)
        if (launcherIcon != 0) return launcherIcon
        if (applicationInfo.icon != 0) return applicationInfo.icon
        // Совсем без иконки Android не даст показать уведомление.
        return android.R.drawable.stat_notify_sync
    }

    /** Тап по уведомлению открывает приложение (без второй задачи). */
    private fun openAppIntent(): PendingIntent? {
        val intent = packageManager.getLaunchIntentForPackage(packageName)?.apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        } ?: return null
        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        return PendingIntent.getActivity(this, 0, intent, flags)
    }

    /** startForeground; на Android 10+ явно указываем тип specialUse. */
    private fun startForegroundCompat(notification: Notification) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    /** Убирает постоянное уведомление (для Android 7+ — с явным режимом). */
    @Suppress("DEPRECATION")
    private fun stopForegroundCompat() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            stopForeground(true)
        }
    }

    companion object {
        private const val TAG = "PushKeepAliveService"

        /** action для запуска службы в foreground. */
        const val ACTION_START = "com.example.home_budget.PUSH_KEEPALIVE_START"

        /** action для остановки службы (stopForeground + stopSelf). */
        const val ACTION_STOP = "com.example.home_budget.PUSH_KEEPALIVE_STOP"

        /** id канала уведомления. */
        private const val CHANNEL_ID = "push_listener"

        /** id постоянного уведомления. */
        private const val NOTIFICATION_ID = 101
    }
}
