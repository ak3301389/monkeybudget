package com.example.home_budget

import android.app.Notification
import android.content.SharedPreferences
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject

/**
 * Автономный перехват push-уведомлений банков (только Android).
 *
 * Заменяет сервис плагина `flutter_notification_listener`: перехват и
 * фильтрация целиком в нативном коде, Dart-часть при старте/возобновлении
 * забирает накопленный буфер (`PushListenerService.drainNativeRawPushes`).
 *
 * Настройки читаются напрямую из SharedPreferences Flutter
 * (`FlutterSharedPreferences`, MODE_PRIVATE), поэтому ключи имеют префикс
 * `flutter.` — без него Dart-сторона значения не увидит (и наоборот).
 *
 * Фильтры (в этом порядке):
 *  1. `flutter.bank_push_enabled` — общий переключатель перехвата;
 *  2. [IGNORED_PACKAGES] — системный мусор, VPN, само приложение;
 *  3. `flutter.bank_registry_packages` — пакеты из реестра банков;
 *  4. `flutter.enabled_banks` — включённые пользователем банки (пусто — все).
 *
 * Прошедшие фильтр уведомления складываются в `flutter.native_raw_pushes`
 * (JSON-массив объектов, не больше [MAX_RAW_PUSHES], дедуп по `key`+`postTime`).
 */
class BankNotificationListenerService : NotificationListenerService() {

    /**
     * Служба привязана системой — уведомления снова приходят.
     *
     * Дополнительно разово разбираем `activeNotifications`: на Xiaomi/HyperOS
     * после обновления APK разрешение остаётся «выданным», но служба
     * заморожена и `onNotificationPosted` по висящим в шторке push уже не
     * вызывается. Без этого прохода такие уведомления теряются.
     */
    override fun onListenerConnected() {
        super.onListenerConnected()
        isConnected = true
        Log.i(TAG, "bank notification listener connected")
        val active = try {
            activeNotifications
        } catch (e: Exception) {
            Log.e(TAG, "can't read active notifications: ${e.message}", e)
            null
        } ?: return
        for (sbn in active) {
            // Ошибка разбора одного уведомления не должна ронять остальные.
            try {
                handle(sbn)
            } catch (e: Exception) {
                Log.e(TAG, "can't handle active notification: ${e.message}", e)
            }
        }
    }

    /**
     * Служба отвязана системой (заморозка прошивкой, отзыв доступа,
     * перезапуск). Dart-сторона увидит это через `isConnected` и напомнит
     * переподключить разрешение.
     */
    override fun onListenerDisconnected() {
        super.onListenerDisconnected()
        isConnected = false
        Log.w(TAG, "bank notification listener disconnected")
    }

    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        if (sbn == null) return
        // Любая ошибка разбора не должна убивать слушатель.
        try {
            handle(sbn)
        } catch (e: Exception) {
            Log.e(TAG, "can't handle notification: ${e.message}", e)
        }
    }

    // ================= ОБРАБОТКА =================

    private fun handle(sbn: StatusBarNotification) {
        val packageName = sbn.packageName.orEmpty()
        if (packageName.isEmpty()) return

        // Мусор отбрасываем до любых обращений к prefs и extras.
        if (IGNORED_PACKAGES.contains(packageName)) return
        if (packageName == this.packageName) return

        val prefs = flutterPrefs() ?: return
        if (!isMasterEnabled(prefs)) return
        if (!isBankWatched(prefs, packageName)) return

        val extras = sbn.notification?.extras ?: return
        val title = normalize(extras.getCharSequence(Notification.EXTRA_TITLE)?.toString())
        val text = normalize(extras.getCharSequence(Notification.EXTRA_TEXT)?.toString())
        val bigText = normalize(extras.getCharSequence(Notification.EXTRA_BIG_TEXT)?.toString())
        val lines = normalize(textLines(extras.getCharSequenceArray(Notification.EXTRA_TEXT_LINES)))

        // Пустое уведомление парсить бессмысленно.
        if (title.isEmpty() && text.isEmpty() && bigText.isEmpty() && lines.isEmpty()) {
            return
        }

        val record = JSONObject().apply {
            put(KEY_PACKAGE, packageName)
            put(KEY_TITLE, title)
            put(KEY_TEXT, text)
            put(KEY_BIG_TEXT, bigText)
            put(KEY_LINES, lines)
            put(KEY_NOTIFICATION_KEY, sbn.key.orEmpty())
            put(KEY_POST_TIME, sbn.postTime)
        }
        append(prefs, record)
    }

    // ================= БУФЕР =================

    /**
     * Дописывает запись в буфер `flutter.native_raw_pushes`.
     *
     * Дубль (тот же `sbn.key` и `postTime`) не пишется: банки обновляют
     * уведомление несколько раз, иначе буфер забивается копиями.
     * `commit()` — синхронно, чтобы запись не потерялась при выгрузке процесса.
     */
    private fun append(prefs: SharedPreferences, record: JSONObject) {
        val array = readBuffer(prefs)
        val key = record.optString(KEY_NOTIFICATION_KEY)
        val postTime = record.optLong(KEY_POST_TIME)
        for (index in 0 until array.length()) {
            val item = array.optJSONObject(index) ?: continue
            if (item.optString(KEY_NOTIFICATION_KEY) == key &&
                item.optLong(KEY_POST_TIME) == postTime
            ) {
                return
            }
        }
        array.put(record)
        // Переполнение — вытесняем самые старые записи.
        while (array.length() > MAX_RAW_PUSHES) {
            array.remove(0)
        }
        prefs.edit().putString(KEY_RAW_PUSHES, array.toString()).commit()
    }

    /** Текущий буфер; битое значение считаем пустым. */
    private fun readBuffer(prefs: SharedPreferences): JSONArray {
        val raw = stringOrNull(prefs, KEY_RAW_PUSHES)
        if (raw.isNullOrEmpty()) return JSONArray()
        return try {
            JSONArray(raw)
        } catch (e: Exception) {
            Log.w(TAG, "can't parse $KEY_RAW_PUSHES: ${e.message}")
            JSONArray()
        }
    }

    // ================= НАСТРОЙКИ =================

    private fun flutterPrefs(): SharedPreferences? = try {
        getSharedPreferences(PREFS_NAME, MODE_PRIVATE)
    } catch (e: Exception) {
        Log.e(TAG, "can't open $PREFS_NAME: ${e.message}", e)
        null
    }

    /** Общий переключатель перехвата (`flutter.bank_push_enabled`). */
    private fun isMasterEnabled(prefs: SharedPreferences): Boolean = try {
        prefs.getBoolean(KEY_MASTER_ENABLED, false)
    } catch (e: Exception) {
        Log.w(TAG, "bad $KEY_MASTER_ENABLED: ${e.message}")
        false
    }

    /**
     * Пакет есть в реестре банков и не выключен пользователем.
     *
     * Пустой реестр — перехватывать нечего (ключи ещё не синхронизированы
     * Dart-стороной либо пользователь удалил все банки).
     */
    private fun isBankWatched(prefs: SharedPreferences, packageName: String): Boolean {
        val registry = readPackages(prefs, KEY_REGISTRY_PACKAGES)
        if (!registry.contains(packageName)) return false
        val enabled = readPackages(prefs, KEY_ENABLED_BANKS)
        if (enabled.isEmpty()) return true
        return enabled.contains(packageName)
    }

    /** JSON-массив строк из prefs (Dart пишет `jsonEncode(List<String>)`). */
    private fun readPackages(prefs: SharedPreferences, key: String): Set<String> {
        val raw = stringOrNull(prefs, key)
        if (raw.isNullOrEmpty()) return emptySet()
        val result = mutableSetOf<String>()
        try {
            val array = JSONArray(raw)
            for (index in 0 until array.length()) {
                val value = array.optString(index)
                if (value.isNotEmpty()) result.add(value)
            }
        } catch (e: Exception) {
            Log.w(TAG, "can't parse $key: ${e.message}")
        }
        return result
    }

    /** Строковое значение prefs; несовпадение типа — null (а не краш). */
    private fun stringOrNull(prefs: SharedPreferences, key: String): String? = try {
        prefs.getString(key, null)
    } catch (e: Exception) {
        Log.w(TAG, "bad $key: ${e.message}")
        null
    }

    // ================= ТЕКСТ =================

    /** `EXTRA_TEXT_LINES` (строки развёрнутого уведомления) одной строкой. */
    private fun textLines(lines: Array<CharSequence>?): String {
        if (lines == null || lines.isEmpty()) return ""
        val builder = StringBuilder()
        for (line in lines) {
            val value = normalize(line.toString())
            if (value.isEmpty()) continue
            if (builder.isNotEmpty()) builder.append(' ')
            builder.append(value)
        }
        return builder.toString()
    }

    /** Схлопывает пробелы/переводы строк — парсер в Dart ждёт одну строку. */
    private fun normalize(value: String?): String {
        if (value.isNullOrEmpty()) return ""
        return value.replace(WHITESPACE, " ").trim()
    }

    companion object {
        private const val TAG = "BankPushListener"

        /**
         * true — служба реально привязана системой прямо сейчас.
         *
         * Системное разрешение (`Settings.Secure.enabled_notification_listeners`)
         * может быть выдано, но прошивка (Xiaomi/HyperOS) держит службу
         * замороженной — тогда `onNotificationPosted` не вызывается. Флаг
         * читает `MainActivity` (метод канала `isListenerConnected`), чтобы
         * UI мог напомнить переподключить доступ.
         *
         * Значение живёт в процессе: после перезапуска процесса снова false
         * до первого [onListenerConnected].
         */
        @Volatile
        var isConnected: Boolean = false

        /** Файл prefs Flutter-плагина shared_preferences. */
        private const val PREFS_NAME = "FlutterSharedPreferences"

        /** Префикс ключей Dart-стороны (`shared_preferences`). */
        private const val PREFIX = "flutter."

        /** Общий переключатель перехвата (Dart: `bank_push_enabled`). */
        const val KEY_MASTER_ENABLED = "${PREFIX}bank_push_enabled"

        /** JSON-массив включённых банков (Dart: `enabled_banks`). */
        const val KEY_ENABLED_BANKS = "${PREFIX}enabled_banks"

        /** JSON-массив ВСЕХ пакетов реестра банков (Dart: `bank_registry_packages`). */
        const val KEY_REGISTRY_PACKAGES = "${PREFIX}bank_registry_packages"

        /** Буфер сырых push для забора из Dart (Dart: `native_raw_pushes`). */
        const val KEY_RAW_PUSHES = "${PREFIX}native_raw_pushes"

        /** Максимум записей в буфере. */
        private const val MAX_RAW_PUSHES = 50

        private const val KEY_PACKAGE = "packageName"
        private const val KEY_TITLE = "title"
        private const val KEY_TEXT = "text"
        private const val KEY_BIG_TEXT = "bigText"
        private const val KEY_LINES = "lines"
        private const val KEY_NOTIFICATION_KEY = "key"
        private const val KEY_POST_TIME = "postTime"

        private val WHITESPACE = Regex("\\s+")

        /**
         * Пакеты, уведомления которых заведомо не банковские: VPN-клиенты
         * (v2raytun, Hiddify), аккумулятор (AccuBattery), системный UI, сам
         * Android и само приложение.
         *
         * Дублирует `PushListenerService.kIgnoredPackages` в Dart: нативная
         * фильтрация отсекает мусор до записи в буфер (буфер на 50 записей
         * иначе вытесняется посторонними push и теряет банковские).
         */
        val IGNORED_PACKAGES = setOf(
            "com.digibites.accubattery",
            "com.v2raytun.android",
            "app.hiddify.com",
            "com.android.systemui",
            "android",
            "com.example.home_budget",
        )
    }
}
