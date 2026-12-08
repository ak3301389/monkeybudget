import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:ui' show IsolateNameServer;

import 'package:flutter/foundation.dart';
import 'package:flutter_notification_listener/flutter_notification_listener.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'sms_parser_service.dart';

/// Описание банка, чьи push-уведомления умеем перехватывать.
class BankInfo {
  /// Отображаемое имя банка.
  final String name;

  /// Названия счетов приложения, которые могут соответствовать банку.
  final List<String> accounts;

  /// Счёт по умолчанию (подставляется первым).
  final String defaultAccount;

  /// Путь к иконке банка в assets.
  final String icon;

  const BankInfo({
    required this.name,
    required this.accounts,
    required this.defaultAccount,
    required this.icon,
  });
}

/// Пакеты банков, уведомления которых разбираем.
/// Ключ — packageName из Android (evt.packageName).
const Map<String, BankInfo> kBankPackages = {
  'ru.alfabank.mobile.android': BankInfo(
    name: 'Альфа-Банк',
    accounts: ['Альфа'],
    defaultAccount: 'Альфа',
    icon: 'assets/icons/banks/alfa.png',
  ),
  'ru.ozon.fintech.app': BankInfo(
    name: 'Ozon Банк',
    accounts: ['Озон К', 'OZON'],
    defaultAccount: 'Озон К',
    icon: 'assets/icons/banks/ozon.png',
  ),
  'ru.sberbankmobile': BankInfo(
    name: 'Сбербанк',
    accounts: ['Сбер К', 'Сбер'],
    defaultAccount: 'Сбер К',
    icon: 'assets/icons/banks/sber_k.png',
  ),
  'ru.sovcombank.halva': BankInfo(
    name: 'Халва',
    accounts: ['Халва'],
    defaultAccount: 'Халва',
    icon: 'assets/icons/banks/halva.png',
  ),
  'com.idamob.tinkoff.android': BankInfo(
    name: 'Т-Банк',
    accounts: ['Т-Банк', 'Тинькофф'],
    defaultAccount: 'Т-Банк',
    icon: 'assets/icons/banks/tbank.png',
  ),
};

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

/// Перехват push-уведомлений банков (только Android).
///
/// Слушатель — системный NotificationListenerService плагина
/// `flutter_notification_listener`. Текст уведомления разбирается тем же
/// парсером, что и SMS ([SmsParserService.parse]), найденные операции
/// складываются в SharedPreferences ('bank_pushes').
///
/// Класс помечен `@pragma('vm:entry-point')`: нативный код плагина через
/// callback-хендл обращается к `_onBackgroundEvent` внутри этого класса, и в
/// release-сборке (AOT) без аннотации на классе движок падает с
/// `Dart Error: ERROR: To access 'PushListenerService' from native code,
/// it must be annotated`.
@pragma('vm:entry-point')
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

  /// Максимум хранимых уведомлений.
  static const int maxEvents = 100;

  /// Срок жизни записи.
  static const Duration ttl = Duration(days: 30);

  final SmsParserService _parser = SmsParserService();

  /// Имя порта, через который фоновый изолят плагина отдаёт события в UI.
  static const String eventsPortName = 'home_budget_push_events';

  /// Порт приёма событий из фонового изолята (создаётся в [listen]).
  ReceivePort? _receivePort;

  StreamSubscription<dynamic>? _subscription;
  bool _initialized = false;

  /// Колбэк, который плагин вызывает из своего фонового изолята.
  ///
  /// Должен быть static и помечен `@pragma('vm:entry-point')`: иначе в
  /// release-сборке (AOT) функция вырезается tree-shaking'ом и движок пишет
  /// `Dart Error: Class '...' not found in library ''` — события не доходят.
  @pragma('vm:entry-point')
  static void _onBackgroundEvent(NotificationEvent event) {
    final send = IsolateNameServer.lookupPortByName(eventsPortName);
    if (send == null) {
      debugPrint('push background: send port "$eventsPortName" not found');
      return;
    }
    send.send(event);
  }

  /// true — перехват включён пользователем.
  bool _master = false;

  /// null — включены все банки из [kBankPackages].
  Set<String>? _enabledBanks;

  /// Android (не web и не настольные платформы).
  bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<SharedPreferences> get _prefs => SharedPreferences.getInstance();

  // ================= РАЗРЕШЕНИЯ =================

  /// Есть ли доступ к уведомлениям (галочка в системных настройках).
  Future<bool> hasPermission() async {
    if (!isSupported) return false;
    try {
      return await NotificationsListener.hasPermission ?? false;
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
      await NotificationsListener.openPermissionSettings();
    } catch (e) {
      debugPrint('push permission settings error: $e');
    }
    return false;
  }

  // ================= СЛУШАТЕЛЬ =================

  /// Включает перехват: подписка на плагин + запуск системного сервиса.
  Future<void> listen() async {
    if (!isSupported) return;
    final prefs = await _prefs;
    await prefs.setBool(masterKey, true);
    _master = true;
    _enabledBanks = _decodeEnabled(prefs.getString(enabledBanksKey));

    try {
      // Свой порт под события фонового изолята. Регистрируем ДО старта
      // сервиса, чтобы не потерять первые уведомления.
      final port = _receivePort ??= ReceivePort();
      IsolateNameServer.removePortNameMapping(eventsPortName);
      IsolateNameServer.registerPortWithName(port.sendPort, eventsPortName);
      _subscription ??= port.listen(_onRawEvent);

      if (!_initialized) {
        // ВАЖНО: передаём собственный колбэк. Со встроенным по умолчанию
        // (статический метод NotificationsListener) в release-сборке движок
        // не находит класс: "Dart Error: Class 'NotificationsListener'
        // not found in library ''" — и push не перехватывается.
        await NotificationsListener.initialize(
          callbackHandle: _onBackgroundEvent,
        );
        _initialized = true;
      }
      if (await NotificationsListener.isRunning != true) {
        await NotificationsListener.startService(
          foreground: false,
          title: 'Перехват уведомлений',
          description: 'Бухгалтерия читает уведомления банков',
        );
      }
    } catch (e) {
      debugPrint('push listen error: $e');
    }
  }

  /// Выключает перехват и останавливает системный сервис.
  Future<void> stop() async {
    _master = false;
    final prefs = await _prefs;
    await prefs.setBool(masterKey, false);
    if (!isSupported) return;
    try {
      await NotificationsListener.stopService();
    } catch (e) {
      debugPrint('push stop error: $e');
    }
  }

  /// Включён ли перехват в настройках приложения.
  Future<bool> isListeningEnabled() async {
    final prefs = await _prefs;
    return prefs.getBool(masterKey) ?? false;
  }

  /// Запускает перехват при старте приложения, если он был включён.
  Future<void> resumeIfEnabled() async {
    if (!isSupported) return;
    final prefs = await _prefs;
    if (prefs.getBool(masterKey) != true) return;
    if (!await hasPermission()) return;
    await listen();
  }

  /// Останавливает подписку (вызывать при выходе из приложения).
  Future<void> dispose() async {
    await _subscription?.cancel();
    _subscription = null;
    IsolateNameServer.removePortNameMapping(eventsPortName);
    _receivePort?.close();
    _receivePort = null;
    _initialized = false;
  }

  // ================= БАНКИ =================

  /// Включённые банки (по умолчанию — все из [kBankPackages]).
  Future<Set<String>> enabledBanks() async {
    final prefs = await _prefs;
    final decoded = _decodeEnabled(prefs.getString(enabledBanksKey));
    _enabledBanks ??= decoded;
    return decoded ?? kBankPackages.keys.toSet();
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

  /// Обработчик события плагина: фильтр по банку, разбор, запись в prefs.
  void _onRawEvent(dynamic raw) {
    if (!_master) return;
    if (raw is! NotificationEvent) return;

    final packageName = raw.packageName ?? '';
    final bank = kBankPackages[packageName];
    if (bank == null) return;

    final enabled = _enabledBanks;
    if (enabled != null && !enabled.contains(packageName)) return;

    final text = _composeText(raw);
    if (text.isEmpty) return;

    final date = _eventDate(raw);
    // Переиспользуем регэкспы SMS-парсера: сумма, направление, заметка.
    final parsed = _parser.parse(text, sender: bank.name, date: date);
    if (parsed == null) return;

    final event = PushEvent(
      id: raw.uniqueId ??
          raw.key ??
          '${date.millisecondsSinceEpoch}_${packageName.hashCode}',
      bankName: bank.name,
      packageName: packageName,
      amount: parsed.amount,
      isIncome: parsed.isIncome,
      note: parsed.note,
      date: parsed.date,
      raw: parsed.raw,
      iconPath: bank.icon,
    );
    unawaited(_append(event));
  }

  /// Текст уведомления: заголовок + содержимое.
  String _composeText(NotificationEvent event) {
    final parts = [event.title, event.text]
        .whereType<String>()
        .map((part) => part.trim())
        .where((part) => part.isNotEmpty);
    return parts.join(' ').trim();
  }

  /// Время уведомления: timestamp из Android, иначе время получения.
  DateTime _eventDate(NotificationEvent event) {
    final timestamp = event.timestamp;
    if (timestamp != null && timestamp > 0) {
      return DateTime.fromMillisecondsSinceEpoch(timestamp);
    }
    return event.createAt ?? DateTime.now();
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
