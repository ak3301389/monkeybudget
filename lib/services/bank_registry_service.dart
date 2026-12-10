import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models.dart';

/// Реестр банков, уведомления которых перехватываем.
///
/// Список полностью управляется из UI (Настройки → «Банки для перехвата»)
/// и хранится в prefs['user_banks'] как JSON-массив [BankConfig].
/// Раньше банки были захардкожены в карте `kBankPackages`; теперь код читает
/// только этот реестр, а стартовый набор переносится одноразовой миграцией
/// ([migrateFromOldKBanks]).
class BankRegistryService {
  BankRegistryService._();

  /// Единственный экземпляр сервиса.
  static final BankRegistryService instance = BankRegistryService._();

  /// Ключ prefs с JSON-массивом [BankConfig].
  static const String prefsKey = 'user_banks';

  /// Ключ prefs с JSON-массивом ВСЕХ пакетов реестра.
  ///
  /// Читается нативным слушателем уведомлений (в Kotlin это
  /// `flutter.bank_registry_packages`): пакеты не из реестра отбрасываются
  /// ещё до записи в буфер push.
  static const String nativePackagesKey = 'bank_registry_packages';

  Future<SharedPreferences> get _prefs => SharedPreferences.getInstance();

  /// Стартовые банки: перенос старого захардкоженного списка
  /// (`kBankPackages`) в данные. Используются миграцией и как запасной
  /// вариант, если ключа в prefs ещё нет.
  static List<BankConfig> get defaultBanks => [
        const BankConfig(
          packageName: 'ru.alfabank.mobile.android',
          bankName: 'Альфа-Банк',
          accountNames: ['Альфа'],
          defaultIndex: 0,
          iconPath: 'assets/icons/banks/alfa.png',
        ),
        const BankConfig(
          packageName: 'ru.ozon.fintech.app',
          bankName: 'Ozon Банк',
          accountNames: ['Озон К', 'OZON'],
          defaultIndex: 0,
          iconPath: 'assets/icons/banks/ozon.png',
        ),
        // Новый packageName того же приложения (приходит с 2026 г.).
        const BankConfig(
          packageName: 'ru.ozon.fintech.finance',
          bankName: 'Ozon Банк',
          accountNames: ['Озон К', 'OZON'],
          defaultIndex: 0,
          iconPath: 'assets/icons/banks/ozon.png',
        ),
        const BankConfig(
          packageName: 'ru.sberbankmobile',
          bankName: 'Сбербанк',
          accountNames: ['Сбер К', 'Сбер'],
          defaultIndex: 0,
          iconPath: 'assets/icons/banks/sber_k.png',
        ),
        const BankConfig(
          packageName: 'ru.sovcombank.halva',
          bankName: 'Халва',
          accountNames: ['Халва'],
          defaultIndex: 0,
          iconPath: 'assets/icons/banks/halva.png',
        ),
        const BankConfig(
          packageName: 'com.idamob.tinkoff.android',
          bankName: 'Т-Банк',
          accountNames: ['Т-Банк', 'Тинькофф'],
          defaultIndex: 0,
          iconPath: 'assets/icons/banks/tbank.png',
        ),
      ];

  /// Список банков из prefs (свежие настройки пользователя).
  ///
  /// Ключа нет — возвращаем стартовый набор (он же пишется миграцией).
  /// Пустой сохранённый список — значит пользователь удалил все банки.
  Future<List<BankConfig>> load() async {
    final prefs = await _prefs;
    final raw = prefs.getString(prefsKey);
    if (raw == null) return defaultBanks;
    return _decode(raw);
  }

  /// Сохраняет список банков целиком.
  ///
  /// Дополнительно дублирует список packageName в [nativePackagesKey]:
  /// этот ключ читает нативный слушатель уведомлений, поэтому после
  /// добавления/удаления банка фильтрация в Kotlin обновляется сразу.
  Future<void> save(List<BankConfig> banks) async {
    final prefs = await _prefs;
    await prefs.setString(
      prefsKey,
      jsonEncode(banks.map((bank) => bank.toJson()).toList()),
    );
    await prefs.setString(
      nativePackagesKey,
      jsonEncode(banks.map((bank) => bank.packageName).toList()),
    );
  }

  /// Добавляет банк. Если банк с таким packageName уже есть — заменяет его.
  Future<void> add(BankConfig bank) async {
    final banks = await load();
    final index = banks.indexWhere(
      (item) => item.packageName == bank.packageName,
    );
    if (index >= 0) {
      banks[index] = bank;
    } else {
      banks.add(bank);
    }
    await save(banks);
  }

  /// Удаляет банк по packageName.
  Future<void> remove(String packageName) async {
    final banks = await load();
    final before = banks.length;
    banks.removeWhere((bank) => bank.packageName == packageName);
    if (banks.length == before) return;
    await save(banks);
  }

  /// Находит банк по packageName.
  Future<BankConfig?> find(String packageName) async {
    final banks = await load();
    return findIn(banks, packageName);
  }

  /// Находит банк в готовом списке (без чтения prefs).
  static BankConfig? findIn(List<BankConfig> banks, String packageName) {
    for (final bank in banks) {
      if (bank.packageName == packageName) return bank;
    }
    return null;
  }

  /// Иконка для packageName: старая иконка банка, иначе пустая строка
  /// (стандартная иконка в UI).
  static String iconFor(String packageName) {
    for (final bank in defaultBanks) {
      if (bank.packageName == packageName) return bank.iconPath;
    }
    return BankConfig.defaultIcon;
  }

  /// Одноразовая миграция старого захардкоженного списка банков.
  ///
  /// Если ключа 'user_banks' ещё нет — записывает стартовый набор
  /// ([defaultBanks]) и сохраняет. Повторно не выполняется: даже пустой
  /// сохранённый список ('[]') считается настройкой пользователя.
  Future<void> migrateFromOldKBanks() async {
    try {
      final prefs = await _prefs;
      if (prefs.getString(prefsKey) != null) return;
      await save(defaultBanks);
    } catch (e) {
      debugPrint('user_banks migrate error: $e');
    }
  }

  /// Разбирает JSON-массив банков, отбрасывая битые записи.
  List<BankConfig> _decode(String raw) {
    if (raw.trim().isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      final banks = <BankConfig>[];
      for (final item in decoded) {
        if (item is! Map) continue;
        final bank = BankConfig.fromJson(Map<String, dynamic>.from(item));
        if (bank.packageName.isEmpty) continue;
        banks.add(bank);
      }
      return banks;
    } catch (e) {
      debugPrint('user_banks decode error: $e');
      return [];
    }
  }
}
