package com.example.home_budget

import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import kotlin.system.exitProcess

class MainActivity : FlutterActivity() {
    companion object {
        private const val UPDATE_LIFECYCLE_CHANNEL = "app.update/lifecycle"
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
