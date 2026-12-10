package com.example.home_budget

import android.content.ComponentName
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.util.Log
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import kotlin.system.exitProcess

class MainActivity : FlutterActivity() {
    companion object {
        private const val UPDATE_LIFECYCLE_CHANNEL = "app.update/lifecycle"

        /** Канал запуска/остановки foreground-службы-«якоря» перехвата push. */
        private const val PUSH_KEEPALIVE_CHANNEL = "home_budget/push_keepalive"

        /** Системный список включённых слушателей уведомлений (Settings.Secure). */
        private const val ENABLED_NOTIFICATION_LISTENERS = "enabled_notification_listeners"

        private const val TAG = "MainActivity"
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            UPDATE_LIFECYCLE_CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "closeAndRemoveTask" -> {
                    result.success(true)
                    closeAndRemoveTask()
                }

                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            PUSH_KEEPALIVE_CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> result.success(startPushKeepAlive())
                "stop" -> result.success(stopPushKeepAlive())
                "hasPermission" -> result.success(hasNotificationAccess())
                "openSettings" -> result.success(openNotificationAccessSettings())
                else -> result.notImplemented()
            }
        }
    }

    /**
     * Есть ли у приложения доступ к уведомлениям.
     *
     * Проверяем именно НАШ компонент в `Settings.Secure`
     * (`enabled_notification_listeners`): плагин
     * `flutter_notification_listener` больше не используется, но его строка
     * могла остаться в настройках Android после обновления. Проверка «наш
     * packageName есть в списке» (NotificationManagerCompat) в этом случае
     * врала бы — слушатель привязан к несуществующему классу, и push не
     * приходят, хотя UI показывает «доступ выдан».
     */
    private fun hasNotificationAccess(): Boolean {
        return try {
            val flat = Settings.Secure.getString(
                contentResolver,
                ENABLED_NOTIFICATION_LISTENERS
            ) ?: return false
            val expected = ComponentName(this, BankNotificationListenerService::class.java)
            flat.split(":")
                .mapNotNull { ComponentName.unflattenFromString(it) }
                .any { it == expected }
        } catch (e: Exception) {
            Log.e(TAG, "can't check notification access: ${e.message}", e)
            false
        }
    }

    /**
     * Открывает системный экран «Доступ к уведомлениям».
     *
     * true — экран открыт. На части прошивок нужного экрана нет — тогда
     * пробуем общие настройки уведомлений приложения.
     */
    private fun openNotificationAccessSettings(): Boolean {
        // ACTION_APP_NOTIFICATION_SETTINGS — экран уведомлений конкретного
        // приложения (Android 8+), требует EXTRA_APP_PACKAGE.
        // Константа ACTION_NOTIFICATION_SETTINGS в Android SDK отсутствует.
        val appNotificationSettings = Settings.ACTION_APP_NOTIFICATION_SETTINGS
        val screens = listOf(
            Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS,
            appNotificationSettings,
        )
        for (action in screens) {
            try {
                val intent = Intent(action).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                if (action == appNotificationSettings) {
                    intent.putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                }
                startActivity(intent)
                return true
            } catch (e: Exception) {
                Log.w(TAG, "can't open $action: ${e.message}", e)
            }
        }
        return false
    }

    /**
     * Запускает [PushKeepAliveService] — foreground-службу, которая держит
     * процесс приложения живым, чтобы нативный слушатель уведомлений
     * [BankNotificationListenerService] продолжал ловить push банков в фоне.
     *
     * true — команда отправлена, false — система запретила запуск
     * (например, Android 12+ не даёт стартовать FGS из фона).
     */
    private fun startPushKeepAlive(): Boolean {
        return try {
            val intent = Intent(this, PushKeepAliveService::class.java)
                .setAction(PushKeepAliveService.ACTION_START)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                startForegroundService(intent)
            } else {
                startService(intent)
            }
            true
        } catch (e: Exception) {
            Log.e(TAG, "can't start push keep-alive service: ${e.message}", e)
            false
        }
    }

    /** Останавливает [PushKeepAliveService] и убирает постоянное уведомление. */
    private fun stopPushKeepAlive(): Boolean {
        return try {
            stopService(Intent(this, PushKeepAliveService::class.java))
        } catch (e: Exception) {
            Log.e(TAG, "can't stop push keep-alive service: ${e.message}", e)
            false
        }
    }

    /**
     * Закрывает Activity и удаляет задачу из «Недавних» (Recents).
     *
     * Обычный SystemNavigator.pop() (finish) оставлял окно приложения
     * в списке недавних задач после запуска системного установщика APK,
     * и по кнопке «Открыть» в установщике поднимался старый экземпляр.
     */
    private fun closeAndRemoveTask() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
            finishAndRemoveTask()
        } else {
            finish()
        }

        // Даём Activity завершиться и только затем убиваем процесс,
        // чтобы система не восстановила старую задачу.
        Handler(Looper.getMainLooper()).postDelayed({ exitProcess(0) }, 300L)
    }
}
