package com.example.home_budget

import android.content.ComponentName
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Path
import android.graphics.drawable.AdaptiveIconDrawable
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.service.notification.NotificationListenerService
import android.util.Log
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import kotlin.system.exitProcess

// FlutterFragmentActivity обязателен для local_auth: плагин биометрии
// работает через androidx BiometricPrompt, которому нужен FragmentActivity.
class MainActivity : FlutterFragmentActivity() {
    companion object {
        private const val UPDATE_LIFECYCLE_CHANNEL = "app.update/lifecycle"

        /** Канал запуска/остановки foreground-службы-«якоря» перехвата push. */
        private const val PUSH_KEEPALIVE_CHANNEL = "home_budget/push_keepalive"

        /** Канал загрузки родных иконок приложений банков (PNG 96x96). */
        private const val APP_ICONS_CHANNEL = "home_budget/app_icons"

        /** Сторона отрисованной иконки приложения, px. */
        private const val APP_ICON_SIZE = 96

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
                "start" -> {
                    // Просим систему перепривязать слушатель: на Xiaomi/HyperOS
                    // после обновления APK служба остаётся замороженной, и без
                    // rebind уведомления не приходят, хотя доступ «выдан».
                    rebindListener()
                    result.success(startPushKeepAlive())
                }

                "stop" -> result.success(stopPushKeepAlive())
                "hasPermission" -> result.success(hasNotificationAccess())
                "isListenerConnected" -> result.success(isListenerConnected())
                "rebind" -> {
                    rebindListener()
                    result.success(true)
                }

                "openSettings" -> result.success(openNotificationAccessSettings())
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            APP_ICONS_CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getAppIcon" -> loadAppIcon(call.argument<String>("packageName"), result)
                else -> result.notImplemented()
            }
        }
    }

    /**
     * Отдаёт во Flutter родную иконку приложения [packageName] в PNG (96x96).
     *
     * Нужна банкам, для которых в assets нет своей картинки: UI подставляет
     * иконку установленного приложения автоматически. Пакет не найден или
     * ошибка — `null`, Flutter рисует стандартную иконку банка.
     */
    private fun loadAppIcon(packageName: String?, result: MethodChannel.Result) {
        if (packageName.isNullOrBlank()) {
            result.success(null)
            return
        }
        // PackageManager + отрисовка Drawable в Bitmap — не мгновенно,
        // поэтому не блокируем UI-поток: отвечаем из фонового.
        Thread {
            val png = renderAppIconPng(packageName)
            Handler(Looper.getMainLooper()).post { result.success(png) }
        }.start()
    }

    /** Drawable приложения -> PNG 96x96 (null, если пакет не найден). */
    private fun renderAppIconPng(packageName: String): ByteArray? {
        return try {
            val drawable = packageManager.getApplicationIcon(packageName)
            // 96x96 достаточно для иконок 32-40 dp в списках и не тратит
            // память на полноразмерный Bitmap исходной иконки.
            val bitmap = Bitmap.createBitmap(
                APP_ICON_SIZE,
                APP_ICON_SIZE,
                Bitmap.Config.ARGB_8888
            )
            val canvas = Canvas(bitmap)
            drawable.setBounds(0, 0, APP_ICON_SIZE, APP_ICON_SIZE)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                drawable is AdaptiveIconDrawable
            ) {
                drawAdaptiveIcon(canvas, drawable)
            } else {
                drawable.draw(canvas)
            }
            val out = ByteArrayOutputStream()
            bitmap.compress(Bitmap.CompressFormat.PNG, 100, out)
            bitmap.recycle()
            out.toByteArray()
        } catch (e: Exception) {
            Log.w(TAG, "can't load icon for $packageName: ${e.message}")
            null
        }
    }

    /**
     * Рисует adaptive-иконку (Android 8+) так, как её показывает лаунчер.
     *
     * Слои adaptive-иконки занимают сетку 108dp с bleed-полями по краям,
     * а лаунчер сверху накладывает маску (круг/сквиркл). Без маски в PNG
     * попадают bleed-поля: фон залит до самых углов, логотип выглядит
     * мельче и «квадратным» по сравнению с соседними иконками в списке.
     */
    private fun drawAdaptiveIcon(canvas: Canvas, drawable: AdaptiveIconDrawable) {
        val radius = APP_ICON_SIZE / 2f
        val mask = Path().apply { addCircle(radius, radius, radius, Path.Direction.CW) }
        val checkpoint = canvas.save()
        canvas.clipPath(mask)
        drawable.draw(canvas)
        canvas.restoreToCount(checkpoint)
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
     * Просит систему заново привязать слушатель уведомлений.
     *
     * `requestRebind` появился в Android 7.0 (API 24). Без него на
     * Xiaomi/HyperOS после обновления APK служба остаётся замороженной:
     * разрешение выдано, `onNotificationPosted` не вызывается.
     * Ошибки не пробрасываем — перехват просто останется в текущем состоянии.
     */
    private fun rebindListener() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return
        try {
            NotificationListenerService.requestRebind(
                ComponentName(this, BankNotificationListenerService::class.java)
            )
            Log.i(TAG, "notification listener rebind requested")
        } catch (e: Exception) {
            Log.w(TAG, "can't request listener rebind: ${e.message}")
        }
    }

    /**
     * Реальная привязка слушателя: системное разрешение выдано И служба
     * действительно подключена (`BankNotificationListenerService.isConnected`).
     *
     * false при выданном разрешении означает, что прошивка заморозила
     * службу — push банков не приходят, нужно переподключить доступ.
     */
    private fun isListenerConnected(): Boolean {
        if (!hasNotificationAccess()) return false
        return BankNotificationListenerService.isConnected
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
