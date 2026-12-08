package com.example.home_budget

import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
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
                else -> result.notImplemented()
            }
        }
    }

    /**
     * Запускает [PushKeepAliveService] — foreground-службу, которая держит
     * процесс приложения живым, чтобы системный слушатель уведомлений плагина
     * `flutter_notification_listener` продолжал ловить push банков в фоне.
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
