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
 * Перехват делает собственный слушатель
 * [BankNotificationListenerService] (наследник `NotificationListenerService`),
 * который система привязывает к процессу приложения. Проблема в том, что без
 * foreground-состояния Android выгружает процесс, когда приложение уходит в
 * фон/закрывается — push перестают ловиться.
 *
 * Эта служба не делает ничего полезного сама по себе: она держит процесс
 * приложения в foreground-состоянии (постоянное уведомление), поэтому системный
 * слушатель уведомлений продолжает работать в фоне и после того, как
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
        // ВАЖНО: при перезапуске по START_STICKY система передаёт intent == null —
        // это штатный старт, а не остановка, поэтому null обрабатываем как запуск.
        if (intent?.action == ACTION_STOP) {
            Log.i(TAG, "stop push keep-alive service")
            stopForegroundCompat()
            stopSelf()
            return START_NOT_STICKY
        }

        // Уведомление строим в try: битый канал/иконка не должны ронять процесс.
        val started = try {
            startForegroundCompat(buildNotification())
        } catch (e: Exception) {
            // Например, нет разрешения POST_NOTIFICATIONS (Android 13+) или
            // ForegroundServiceStartNotAllowedException на Android 12+.
            Log.e(TAG, "can't start foreground service: ${e.message}", e)
            false
        }

        if (!started) {
            // startForeground не удался — обязательно уходим сами, иначе Android
            // добьёт процесс за «startForegroundService без startForeground».
            stopForegroundCompat()
            stopSelf()
            return START_NOT_STICKY
        }

        Log.i(TAG, "push keep-alive service is running in foreground")
        return START_STICKY
    }

    /**
     * Свайп приложения из «Недавних».
     *
     * `stopWithTask="false"` + `START_STICKY` обычно достаточно, но MIUI/OneUI
     * вместе с задачей выгружают и процесс. Просим систему поднять службу
     * снова: приложение уже в foreground-service состоянии, поэтому запрет
     * Android 12+ на старт FGS из фона здесь не действует. Ошибку только логируем.
     */
    override fun onTaskRemoved(rootIntent: Intent?) {
        Log.i(TAG, "task removed: keeping push keep-alive service alive")
        val restart = Intent(applicationContext, PushKeepAliveService::class.java)
            .setAction(ACTION_START)
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                applicationContext.startForegroundService(restart)
            } else {
                applicationContext.startService(restart)
            }
        } catch (e: Exception) {
            Log.w(TAG, "can't restart push keep-alive service: ${e.message}", e)
        }
        super.onTaskRemoved(rootIntent)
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
        try {
            val manager =
                getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            // Канал мог быть создан в прошлом запуске — повторно не создаём,
            // иначе на части прошивок теряются пользовательские настройки канала.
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
        } catch (e: Exception) {
            // Канал — не повод падать: startForeground ниже сам сообщит об ошибке.
            Log.e(TAG, "can't create notification channel: ${e.message}", e)
        }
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

    /**
     * Уводит службу в foreground и сообщает, удалось ли это.
     *
     * Тип `specialUse` появился только в API 34 (Android 14). На Android 10–13
     * система не знает этот бит в манифесте, и проверка «тип из кода — подмножество
     * типа из манифеста» падает с `IllegalArgumentException`
     * (`foregroundServiceType 0x40000000 is not a subset of ... 0x0`): служба
     * умирала сразу после старта, якорь не работал, процесс выгружался вместе с
     * системным слушателем уведомлений. Поэтому тип передаём ТОЛЬКО с API 34,
     * а ниже вызываем двухаргументный startForeground (он берёт тип из манифеста).
     *
     * true — служба в foreground.
     */
    private fun startForegroundCompat(notification: Notification): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            try {
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE
                )
                return true
            } catch (e: Exception) {
                // Прошивка запретила specialUse — пробуем без явного типа.
                Log.w(TAG, "specialUse startForeground failed: ${e.message}", e)
            }
        }
        return try {
            startForeground(NOTIFICATION_ID, notification)
            true
        } catch (e: Exception) {
            Log.e(TAG, "can't start foreground: ${e.message}", e)
            false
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
