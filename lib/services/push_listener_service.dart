import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models.dart';
import 'bank_registry_service.dart';
import 'sms_parser_service.dart';

/// Операция, распознанная из push-уведомления банка.
class PushEvent {
  /// Уникальный id уведомления (или сгенерированный).
  final String id;

  /// Имя банка («Сбербанк»).
  final String bankName;

  /// packageName приложения банка.
  final String packageName;

  /// Сумма операции (всегда > 0).
  final double amount;

  /// true — доход (зачисление), false — расход (списание).
  final bool isIncome;

  /// Короткая заметка (текст уведомления).
  final String note;

  /// Дата операции (время уведомления).
  final DateTime date;

  /// Полный текст уведомления.
  final String raw;

  /// Иконка банка в assets.
  final String iconPath;

  const PushEvent({
    required this.id,
    required this.bankName,
    required this.packageName,
    required this.amount,
    required this.isIncome,
    required this.note,
    required this.date,
    required this.raw,
    required this.iconPath,
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'bankName': bankName,
        'packageName': packageName,
        'amount': amount,
        'isIncome': isIncome,
        'note': note,
        'date': date.toIso8601String(),
        'raw': raw,
        'iconPath': iconPath,
      };

  factory PushEvent.fromMap(Map<String, dynamic> json) => PushEvent(
        id: json['id']?.toString() ?? '',
        bankName: json['bankName']?.toString() ?? '',
        packageName: json['packageName']?.toString() ?? '',
        amount: (json['amount'] as num?)?.toDouble() ?? 0,
        isIncome: json['isIncome'] == true,
        note: json['note']?.toString() ?? '',
        date:
            DateTime.tryParse(json['date']?.toString() ?? '') ?? DateTime.now(),
        raw: json['raw']?.toString() ?? '',
        iconPath: json['iconPath']?.toString() ?? 'assets/icons/banks/a.png',
      );

  @override
  String toString() =>
      'PushEvent($bankName, $amount, isIncome: $isIncome, $note)';
}

/// Запись отладочного журнала: ЛЮБОЕ приходящее push, включая отброшенные.
///
/// Пишется в prefs до всех фильтров ([PushListenerService.debugKey]),
/// чтобы было видно, какие packageName реально приходят и почему уведомление
/// не превратилось в операцию.
class PushDebugEntry {
  /// packageName приложения, приславшего уведомление.
  final String packageName;

  /// Заголовок уведомления.
  final String title;

  /// Текст уведомления.
  final String text;

  /// Расширенный текст (bigText), если банк его присылает.
  final String bigText;

  /// Время уведомления.
  final DateTime timestamp;

  /// true — уведомление прошло фильтры и разобралось в операцию.
  final bool passedFilter;

  /// Причина отбрасывания / ошибка разбора. null — ошибок не было.
  final String? parseError;

  const PushDebugEntry({
    required this.packageName,
    required this.title,
    required this.text,
    required this.bigText,
    required this.timestamp,
    required this.passedFilter,
    this.parseError,
  });

  Map<String, dynamic> toMap() => {
        'packageName': packageName,
        'title': title,
        'text': text,
        'bigText': bigText,
        'timestamp': timestamp.toIso8601String(),
        'passedFilter': passedFilter,
        'parseError': parseError,
      };

  factory PushDebugEntry.fromMap(Map<String, dynamic> json) => PushDebugEntry(
        packageName: json['packageName']?.toString() ?? '',
        title: json['title']?.toString() ?? '',
        text: json['text']?.toString() ?? '',
        bigText: json['bigText']?.toString() ?? '',
        timestamp: DateTime.tryParse(json['timestamp']?.toString() ?? '') ??
            DateTime.now(),
        passedFilter: json['passedFilter'] == true,
        parseError: json['parseError']?.toString(),
      );
}

/// Перехват push-уведомлений банков (только Android).
///
/// Перехват и фильтрация — в нативном `BankNotificationListenerService`
/// (android/.../BankNotificationListenerService.kt): он проверяет
/// `bank_push_enabled` / `enabled_banks` / `bank_registry_packages` и
/// складывает подходящие уведомления в JSON-буфер `native_raw_pushes`.
///
/// Dart-часть только забирает буфер ([drainNativeRawPushes]), разбирает текст
/// тем же парсером, что и SMS ([SmsParserService.parsePush]) и складывает
/// операции в SharedPreferences ('bank_pushes').
class PushListenerService {
  PushListenerService._();

  /// Единственный экземпляр сервиса.
  static final PushListenerService instance = PushListenerService._();

  /// Ключ prefs со списком перехваченных операций (JSON-массив).
  static const String pushesKey = 'bank_pushes';

  /// Ключ prefs со списком включённых банков (JSON-массив packageName).
  static const String enabledBanksKey = 'enabled_banks';

  /// Ключ prefs с общим переключателем перехвата.
  static const String masterKey = 'bank_push_enabled';

  /// Ключ prefs с буфером сырых push от нативного слушателя.
  ///
  /// Kotlin пишет сюда JSON-массив объектов (packageName/title/text/bigText/
  /// lines/key/postTime) в файл `FlutterSharedPreferences` с префиксом
  /// `flutter.`, поэтому в Dart ключ читается без префикса.
  static const String nativeRawKey = 'native_raw_pushes';

  /// Ключ prefs с JSON-массивом ВСЕХ пакетов реестра банков.
  ///
  /// Дубликат [BankRegistryService.nativePackagesKey] для нативного фильтра
  /// (`flutter.bank_registry_packages`).
  static const String registryPackagesKey =
      BankRegistryService.nativePackagesKey;

  /// Максимум хранимых уведомлений.
  static const int maxEvents = 100;

  /// Срок жизни записи.
  static const Duration ttl = Duration(days: 30);

  /// Ключ prefs с отладочным журналом ВСЕХ входящих push (JSON-массив).
  static const String debugKey = 'push_debug';

  /// Максимум записей в отладочном журнале.
  static const int maxDebugEntries = 50;

  /// Срок жизни записи отладочного журнала.
  static const Duration debugTtl = Duration(days: 1);

  /// Пакеты, уведомления которых заведомо не банковские: VPN-клиенты
  /// (v2raytun, Hiddify), аккумулятор (AccuBattery), системный UI, сам Android
  /// и само приложение (его служебные уведомления).
  ///
  /// Отбрасываются в самом начале [_handleNativePush] — до разбора парсером
  /// и до записи в [debugKey]: иначе диагностика забивается посторонними push
  /// и в ней не видно банковских уведомлений.
  static const Set<String> kIgnoredPackages = {
    'com.digibites.accubattery',
    'com.v2raytun.android',
    // VPN (Hiddify) — постоянные уведомления о статусе подключения.
    'app.hiddify.com',
    'com.android.systemui',
    'android',
    // Само приложение: служебные уведомления («Перехват уведомлений» и т.п.).
    'com.example.home_budget',
  };

  final SmsParserService _parser = SmsParserService();

  /// Канал к нативному слою перехвата push (MainActivity.kt).
  ///
  /// Методы: `start` / `stop` — foreground-служба-«якорь»
  /// (`PushKeepAliveService`), которая держит процесс живым, чтобы системный
  /// `BankNotificationListenerService` ловил уведомления и когда приложение в
  /// фоне/закрыто; `hasPermission` / `openSettings` — проверка и выдача доступа
  /// к уведомлениям (`NotificationManagerCompat.getEnabledListenerPackages`).
  static const MethodChannel _nativeChannel =
      MethodChannel('home_budget/push_keepalive');

  /// true — идёт разбор буфера: повторный вызов [drainNativeRawPushes]
  /// (например, resume + открытие диалога) не должен разбирать одни и те же
  /// записи дважды.
  bool _draining = false;

  /// true — перехват включён пользователем.
  bool _master = false;

  /// null — включены все банки из реестра ([BankRegistryService]).
  Set<String>? _enabledBanks;

  /// Кэш реестра банков. null — ещё не читали из prefs.
  List<BankConfig>? _banks;

  /// Ключ prefs с `buildNumber` APK, при котором последний раз проверяли
  /// привязку слушателя (защита от заморозки службы после обновления APK).
  static const String lastCheckedBuildKey = 'last_push_checked_build';

  /// Android (не web и не настольные платформы).
  bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<SharedPreferences> get _prefs => SharedPreferences.getInstance();

  // ================= РАЗРЕШЕНИЯ =================

  /// Есть ли доступ к уведомлениям (галочка в системных настройках).
  ///
  /// Проверка нативная: `NotificationManagerCompat.getEnabledListenerPackages`
  /// в MainActivity — содержит ли список включённых слушателей наш packageName.
  /// Плагин `flutter_notification_listener` больше не используется.
  Future<bool> hasPermission() async {
    if (!isSupported) return false;
    try {
      return await _nativeChannel.invokeMethod<bool>('hasPermission') ?? false;
    } catch (e) {
      debugPrint('push permission check error: $e');
      return false;
    }
  }

  /// Проверяет доступ и, если его нет, открывает настройки уведомлений.
  /// true — доступ уже есть.
  Future<bool> ensurePermission() async {
    if (!isSupported) return false;
    if (await hasPermission()) return true;
    try {
      await _nativeChannel.invokeMethod<bool>('openSettings');
    } catch (e) {
      debugPrint('push permission settings error: $e');
    }
    return false;
  }

  /// Реально ли служба уведомлений привязана к системе прямо сейчас.
  ///
  /// Разрешение может быть выдано ([hasPermission] == true), но прошивка
  /// (Xiaomi/HyperOS) держит службу замороженной — уведомления тогда не
  /// приходят. Kotlin отдаёт флаг `BankNotificationListenerService.isConnected`.
  Future<bool> isListenerConnected() async {
    if (!isSupported) return false;
    try {
      return await _nativeChannel.invokeMethod<bool>('isListenerConnected') ??
          false;
    } catch (e) {
      debugPrint('push listener connection check error: $e');
      return false;
    }
  }

  /// Принудительно открывает системный экран «Доступ к уведомлениям».
  ///
  /// В отличие от [ensurePermission] не проверяет текущий доступ: нужно для
  /// напоминания, когда разрешение выдано, но служба заморожена.
  Future<bool> openNotificationAccessSettings() async {
    if (!isSupported) return false;
    try {
      return await _nativeChannel.invokeMethod<bool>('openSettings') ?? false;
    } catch (e) {
      debugPrint('push settings open error: $e');
      return false;
    }
  }

  /// Нужно ли напомнить переподключить доступ к уведомлениям.
  ///
  /// true — APK обновился (сохранённый [lastCheckedBuildKey] не совпал с
  /// текущим `buildNumber`) либо служба не привязана
  /// ([isListenerConnected] == false) при выданном разрешении. Новый
  /// `buildNumber` сразу сохраняется, чтобы диалог не повторялся каждый запуск.
  Future<bool> shouldPromptListenerRebind() async {
    if (!isSupported) return false;
    final prefs = await _prefs;
    // Напоминание имеет смысл только при включённом перехвате и выданном
    // системном разрешении.
    if (prefs.getBool(masterKey) != true) return false;
    if (!await hasPermission()) return false;

    final build = await _buildNumber();
    final saved = prefs.getString(lastCheckedBuildKey);
    var prompt = build != null && saved != build;

    if (!prompt) {
      // Разрешение выдано — проверяем фактическую привязку службы. После
      // requestRebind система подключает её не мгновенно, поэтому пара повторов.
      prompt = !await _waitListenerConnected();
    }
    if (!prompt) return false;
    if (build != null) await prefs.setString(lastCheckedBuildKey, build);
    return true;
  }

  /// `buildNumber` APK (на Android — `versionCode`); null — получить не удалось.
  Future<String?> _buildNumber() async {
    try {
      final info = await PackageInfo.fromPlatform();
      final build = info.buildNumber.trim();
      return build.isEmpty ? null : build;
    } catch (e) {
      debugPrint('package info error: $e');
      return null;
    }
  }

  /// Ждёт привязку слушателя: первая проверка сразу, дальше — с паузой.
  Future<bool> _waitListenerConnected({int attempts = 3}) async {
    for (var attempt = 0; attempt < attempts; attempt++) {
      if (await isListenerConnected()) return true;
      if (attempt == attempts - 1) break;
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    return false;
  }

  // ================= FOREGROUND-«ЯКОРЬ» =================

  /// Запускает нативную foreground-службу, которая держит процесс живым.
  ///
  /// Ошибку не пробрасываем: перехват работает и без «якоря» (хуже только то,
  /// что Android может выгрузить процесс и push перестанут приходить).
  Future<void> _startKeepAlive() async {
    if (!isSupported) return;
    try {
      await _nativeChannel.invokeMethod<bool>('start');
    } catch (e) {
      debugPrint('push keep-alive start error: $e');
    }
  }

  /// Останавливает нативную foreground-службу и убирает её уведомление.
  Future<void> _stopKeepAlive() async {
    if (!isSupported) return;
    try {
      await _nativeChannel.invokeMethod<bool>('stop');
    } catch (e) {
      debugPrint('push keep-alive stop error: $e');
    }
  }

  // ================= СЛУШАТЕЛЬ =================

  /// Включает перехват: пишет ключи для нативного фильтра, поднимает
  /// foreground-«якорь» и забирает то, что успело накопиться в буфере.
  ///
  /// Сам системный слушатель — `BankNotificationListenerService` в Kotlin.
  /// Он взводится системой (разрешение выдаётся вручную), поэтому «запускать»
  /// его из Dart не нужно: достаточно держать процесс живым ([_startKeepAlive])
  /// и синхронизировать ключи фильтрации.
  Future<void> listen() async {
    if (!isSupported) return;
    final prefs = await _prefs;
    await prefs.setBool(masterKey, true);
    _master = true;
    // Реестр банков мог измениться в настройках — читаем заново.
    _banks = null;
    _enabledBanks = _decodeEnabled(prefs.getString(enabledBanksKey));

    // Ключи `bank_push_enabled` / `enabled_banks` / `bank_registry_packages`
    // читает Kotlin: без них нативный фильтр ничего не пропустит.
    await syncNativeFilter();
    await _startKeepAlive();
    // Всё, что пришло, пока приложение было закрыто, разбираем сразу.
    await drainNativeRawPushes();
  }

  /// Выключает перехват: снимает общий флаг и останавливает foreground-службу.
  ///
  /// Нативный слушатель при `bank_push_enabled=false` игнорирует все
  /// уведомления, а недообработанный буфер очищается.
  Future<void> stop() async {
    _master = false;
    final prefs = await _prefs;
    await prefs.setBool(masterKey, false);
    await prefs.remove(nativeRawKey);
    if (!isSupported) return;
    await _stopKeepAlive();
  }

  /// Включён ли перехват в настройках приложения.
  Future<bool> isListeningEnabled() async {
    final prefs = await _prefs;
    return prefs.getBool(masterKey) ?? false;
  }

  /// Запускает перехват при старте/возобновлении приложения.
  ///
  /// Дополнительно забирает нативный буфер push: пока приложение было
  /// закрыто, уведомления копились в Kotlin (`native_raw_pushes`).
  Future<void> resumeIfEnabled() async {
    if (!isSupported) return;
    final prefs = await _prefs;
    if (prefs.getBool(masterKey) == true && await hasPermission()) {
      // listen() сам синхронизирует ключи, поднимет «якорь» и сделает drain.
      await listen();
      return;
    }
    // Перехват выключен или нет доступа — просто чистим/разбираем остатки.
    await drainNativeRawPushes();
  }

  // ================= БАНКИ =================

  /// Реестр банков (кэш до [invalidateBanks]).
  Future<List<BankConfig>> _registry() async =>
      _banks ??= await BankRegistryService.instance.load();

  /// Сбрасывает кэш реестра банков.
  ///
  /// Вызывать после добавления/изменения/удаления банка в настройках,
  /// иначе фильтр продолжит работать по старому списку.
  void invalidateBanks() {
    _banks = null;
  }

  /// Включённые банки (по умолчанию — все банки реестра).
  Future<Set<String>> enabledBanks() async {
    final prefs = await _prefs;
    final decoded = _decodeEnabled(prefs.getString(enabledBanksKey));
    _enabledBanks ??= decoded;
    if (decoded != null) return decoded;
    final banks = await _registry();
    return banks.map((bank) => bank.packageName).toSet();
  }

  /// Включает/выключает перехват по конкретному банку.
  Future<void> setBankEnabled(String packageName, bool enabled) async {
    final current = await enabledBanks();
    if (enabled) {
      current.add(packageName);
    } else {
      current.remove(packageName);
    }
    _enabledBanks = current;
    final prefs = await _prefs;
    await prefs.setString(enabledBanksKey, jsonEncode(current.toList()));
  }

  // ================= ПРИЁМ УВЕДОМЛЕНИЙ =================

  /// Пишет ключи фильтрации, которые читает нативный слушатель уведомлений.
  ///
  /// Kotlin видит их как `flutter.bank_push_enabled`, `flutter.enabled_banks`,
  /// `flutter.bank_registry_packages`: без синхронизации нативный фильтр
  /// отбрасывает всё (реестр пуст).
  Future<void> syncNativeFilter() async {
    if (!isSupported) return;
    try {
      final prefs = await _prefs;
      final banks = await _registry();
      await prefs.setString(
        registryPackagesKey,
        jsonEncode(banks.map((bank) => bank.packageName).toList()),
      );
      await prefs.setString(
        enabledBanksKey,
        jsonEncode((await enabledBanks()).toList()),
      );
    } catch (e) {
      debugPrint('push native sync error: $e');
    }
  }

  /// Забирает буфер сырых push, накопленный нативным слушателем.
  ///
  /// Каждая запись проходит реестр банков и [SmsParserService.parsePush],
  /// найденные операции сохраняются через [_append]. Буфер очищается после
  /// разбора — повторно те же уведомления не разбираются.
  ///
  /// Возвращает число сохранённых операций.
  Future<int> drainNativeRawPushes() async {
    if (!isSupported) return 0;
    // Повторный вызов (resume + открытие диалога) не должен разбирать буфер
    // параллельно.
    if (_draining) return 0;
    _draining = true;
    try {
      final prefs = await _prefs;
      // Обязательно: нативный слушатель пишет буфер напрямую в
      // SharedPreferences, а Dart-сторона держит свою копию значений в памяти.
      // Без reload() свежие push из Kotlin не видно.
      await prefs.reload();
      final raw = prefs.getString(nativeRawKey);
      if (raw == null || raw.trim().isEmpty) return 0;

      // Настройки могли измениться, пока буфер копился.
      _master = prefs.getBool(masterKey) ?? false;
      _enabledBanks = _decodeEnabled(prefs.getString(enabledBanksKey));
      final banks = await _registry();
      final enabled = _enabledBanks;

      List<dynamic> records;
      try {
        final decoded = jsonDecode(raw);
        records = decoded is List ? decoded : const [];
      } catch (e) {
        debugPrint('native_raw_pushes decode error: $e');
        records = const [];
      }

      var saved = 0;
      for (final item in records) {
        if (item is! Map) continue;
        final record = Map<String, dynamic>.from(item);
        if (await _handleNativePush(record, banks, enabled)) saved++;
      }
      await prefs.remove(nativeRawKey);
      return saved;
    } catch (e) {
      debugPrint('native_raw_pushes drain error: $e');
      return 0;
    } finally {
      _draining = false;
    }
  }

  /// Фильтр по банку, разбор одной записи буфера, запись в prefs.
  ///
  /// true — операция сохранена.
  Future<bool> _handleNativePush(
    Map<String, dynamic> record,
    List<BankConfig> banks,
    Set<String>? enabled,
  ) async {
    final packageName = record['packageName']?.toString() ?? '';
    if (packageName.isEmpty) return false;
    // Игнорируемые пакеты отсекаем и здесь: в буфере могли остаться записи
    // от прошлых версий настроек.
    if (kIgnoredPackages.contains(packageName)) return false;

    final title = _asText(record['title']?.toString());
    final text = _asText(record['text']?.toString());
    final lines = _asText(record['lines']?.toString());
    var bigText = _asText(record['bigText']?.toString());
    // EXTRA_TEXT_LINES — запасной вариант, если bigText банк не прислал.
    if (bigText.isEmpty) bigText = lines;
    final postTime = record['postTime'];
    final date = _dateOf(postTime);
    final key = record['key']?.toString() ?? '';

    // Диагностика пишется ДО фильтров — видно и отброшенные push.
    void debug({required bool passed, String? error}) {
      _recordDebug(
        packageName: packageName,
        title: title,
        text: text,
        bigText: bigText,
        date: date,
        passed: passed,
        error: error,
      );
    }

    if (!_master) {
      debug(
          passed: false, error: 'перехват выключен (bank_push_enabled=false)');
      return false;
    }

    final bank = BankRegistryService.findIn(banks, packageName);
    if (bank == null) {
      debug(
        passed: false,
        error: 'packageName нет в списке банков — добавьте банк '
            'в Настройках («Банки для перехвата»)',
      );
      return false;
    }

    // Пустой набор = включены все банки (так же решает нативный фильтр:
    // Kotlin считает пустой `enabled_banks` разрешением для всех).
    if (enabled != null &&
        enabled.isNotEmpty &&
        !enabled.contains(packageName)) {
      debug(
          passed: false,
          error: 'банк выключен в настройках (${bank.bankName})');
      return false;
    }

    ParsedSms? parsed;
    String? error;
    try {
      parsed = _parser.parsePush(
        title: title,
        text: text,
        bigText: bigText,
        sender: bank.bankName,
        receivedAt: date,
      );
      if (parsed == null) error = 'парсер не нашёл операцию в тексте';
    } catch (e) {
      error = 'исключение парсера: $e';
      parsed = null;
    }

    debug(passed: parsed != null, error: error);
    if (parsed == null) return false;

    // id строится из нативного key+postTime: одно уведомление не задвоится
    // при повторном появлении в буфере.
    final id = key.isEmpty
        ? '${date.millisecondsSinceEpoch}_${packageName.hashCode}'
        : '${key}_${postTime ?? date.millisecondsSinceEpoch}';
    await _append(PushEvent(
      id: id,
      bankName: bank.bankName,
      packageName: packageName,
      amount: parsed.amount,
      isIncome: parsed.isIncome,
      note: parsed.note,
      date: parsed.date,
      raw: parsed.raw,
      iconPath: bank.iconPath,
    ));
    return true;
  }

  /// Текст поля уведомления без лишних пробелов.
  String _asText(String? value) =>
      value?.replaceAll(RegExp(r'\s+'), ' ').trim() ?? '';

  /// Время уведомления из `postTime` (миллисекунды Android).
  DateTime _dateOf(dynamic value) {
    final millis =
        value is num ? value.toInt() : int.tryParse(value?.toString() ?? '');
    if (millis == null || millis <= 0) return DateTime.now();
    return DateTime.fromMillisecondsSinceEpoch(millis);
  }

  // ================= ХРАНИЛИЩЕ =================

  /// Добавляет операцию в список (без дублей, максимум [maxEvents]).
  Future<void> _append(PushEvent event) async {
    final prefs = await _prefs;
    final events = _readEvents(prefs);
    final duplicate = events.any((item) =>
        item.id == event.id ||
        (item.raw == event.raw &&
            item.amount == event.amount &&
            item.date.difference(event.date).inMinutes.abs() < 2));
    if (!duplicate) {
      events.insert(0, event);
    }
    await _saveEvents(prefs, events);
  }

  /// Список перехваченных операций (свежие сверху).
  Future<List<PushEvent>> load() async {
    final prefs = await _prefs;
    return _readEvents(prefs);
  }

  /// Очищает накопленные уведомления.
  Future<void> clear() async {
    final prefs = await _prefs;
    await prefs.remove(pushesKey);
  }

  /// Читает список, отбрасывая записи старше [ttl].
  List<PushEvent> _readEvents(SharedPreferences prefs) {
    final raw = prefs.getString(pushesKey);
    if (raw == null || raw.isEmpty) return [];
    final cutoff = DateTime.now().subtract(ttl);
    final events = <PushEvent>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      for (final item in decoded) {
        if (item is! Map) continue;
        final event = PushEvent.fromMap(Map<String, dynamic>.from(item));
        if (event.amount <= 0) continue;
        if (event.date.isBefore(cutoff)) continue;
        events.add(event);
      }
    } catch (e) {
      debugPrint('bank_pushes decode error: $e');
      return [];
    }
    events.sort((a, b) => b.date.compareTo(a.date));
    return events.length > maxEvents ? events.sublist(0, maxEvents) : events;
  }

  /// Сохраняет список (с обрезкой до [maxEvents]).
  Future<void> _saveEvents(
      SharedPreferences prefs, List<PushEvent> events) async {
    final cutoff = DateTime.now().subtract(ttl);
    final fresh = events.where((event) => event.date.isAfter(cutoff)).toList()
      ..sort((a, b) => b.date.compareTo(a.date));
    final trimmed =
        fresh.length > maxEvents ? fresh.sublist(0, maxEvents) : fresh;
    await prefs.setString(
      pushesKey,
      jsonEncode(trimmed.map((event) => event.toMap()).toList()),
    );
  }

  // ================= ДИАГНОСТИКА PUSH =================

  /// Пишет запись в отладочный журнал (не блокирует обработчик события).
  void _recordDebug({
    required String packageName,
    required String title,
    required String text,
    required String bigText,
    required DateTime date,
    required bool passed,
    String? error,
  }) {
    unawaited(
      _appendDebug(
        PushDebugEntry(
          packageName: packageName,
          title: title,
          text: text,
          bigText: bigText,
          timestamp: date,
          passedFilter: passed,
          parseError: error,
        ),
      ),
    );
  }

  /// Добавляет запись в отладочный журнал (без дублей, max [maxDebugEntries]).
  Future<void> _appendDebug(PushDebugEntry entry) async {
    try {
      final prefs = await _prefs;
      final entries = _readDebug(prefs);
      // Плагин присылает одно уведомление несколько раз (обновления) —
      // в этом случае обновляем статус уже сохранённой записи.
      final index = entries.indexWhere((item) =>
          item.packageName == entry.packageName &&
          item.title == entry.title &&
          item.text == entry.text &&
          item.bigText == entry.bigText &&
          item.timestamp.difference(entry.timestamp).inMinutes.abs() < 5);
      if (index >= 0) {
        entries[index] = entry;
      } else {
        entries.insert(0, entry);
      }
      await _saveDebug(prefs, entries);
    } catch (e) {
      debugPrint('push_debug save error: $e');
    }
  }

  /// Отладочный журнал входящих push (свежие сверху).
  Future<List<PushDebugEntry>> loadDebug() async {
    final prefs = await _prefs;
    return _readDebug(prefs);
  }

  /// Очищает отладочный журнал.
  Future<void> clearDebug() async {
    final prefs = await _prefs;
    await prefs.remove(debugKey);
  }

  /// Читает журнал, отбрасывая записи старше [debugTtl].
  List<PushDebugEntry> _readDebug(SharedPreferences prefs) {
    final raw = prefs.getString(debugKey);
    if (raw == null || raw.isEmpty) return [];
    final cutoff = DateTime.now().subtract(debugTtl);
    final entries = <PushDebugEntry>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      for (final item in decoded) {
        if (item is! Map) continue;
        final entry = PushDebugEntry.fromMap(Map<String, dynamic>.from(item));
        if (entry.timestamp.isBefore(cutoff)) continue;
        entries.add(entry);
      }
    } catch (e) {
      debugPrint('push_debug decode error: $e');
      return [];
    }
    entries.sort((a, b) => b.timestamp.compareTo(a.timestamp));
    return entries.length > maxDebugEntries
        ? entries.sublist(0, maxDebugEntries)
        : entries;
  }

  /// Сохраняет журнал (с обрезкой до [maxDebugEntries]).
  Future<void> _saveDebug(
      SharedPreferences prefs, List<PushDebugEntry> entries) async {
    final cutoff = DateTime.now().subtract(debugTtl);
    final fresh = entries
        .where((entry) => !entry.timestamp.isBefore(cutoff))
        .toList()
      ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
    final trimmed = fresh.length > maxDebugEntries
        ? fresh.sublist(0, maxDebugEntries)
        : fresh;
    await prefs.setString(
      debugKey,
      jsonEncode(trimmed.map((entry) => entry.toMap()).toList()),
    );
  }

  /// Разбирает JSON-массив packageName. null — ключа нет, включены все.
  Set<String>? _decodeEnabled(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return null;
      return decoded.map((item) => item.toString()).toSet();
    } catch (e) {
      debugPrint('enabled_banks decode error: $e');
      return null;
    }
  }
}
