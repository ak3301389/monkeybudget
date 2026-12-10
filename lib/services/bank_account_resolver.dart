import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models.dart';
import 'bank_registry_service.dart';

/// Вариант счёта для подстановки: имя + id.
class AccountOption {
  /// Название счёта (как в [Account.name]).
  final String name;

  /// id счёта.
  final String id;

  const AccountOption({required this.name, required this.id});
}

/// Результат сопоставления банка и счёта.
class ResolvedAccount {
  /// Найденный счёт (null — счёт для банка не создан).
  final String? accountId;

  /// Остальные счета этого банка (без выбранного).
  final List<AccountOption> alternatives;

  /// Все найденные счета банка, включая выбранный.
  final List<AccountOption> candidates;

  const ResolvedAccount({
    this.accountId,
    this.alternatives = const [],
    this.candidates = const [],
  });

  /// Есть между чем выбирать (чипсы под полем счёта).
  bool get hasChoice => candidates.length > 1;
}

/// Сопоставление packageName банка и счёта приложения.
///
/// Порядок: сохранённый в prefs['bank_push_map'] счёт → счёт по умолчанию
/// банка из реестра ([BankRegistryService], defaultIndex) → первый
/// существующий счёт из списка банка.
class BankAccountResolver {
  BankAccountResolver._();

  /// Единственный экземпляр.
  static final BankAccountResolver instance = BankAccountResolver._();

  /// Ключ prefs: {"packageName": "accountId"}.
  static const String mapKey = 'bank_push_map';

  Future<SharedPreferences> get _prefs => SharedPreferences.getInstance();

  /// Подбирает счёт для уведомления банка [packageName].
  Future<ResolvedAccount> resolve(
    String packageName, [
    SharedPreferences? prefs,
  ]) async {
    final bank = await BankRegistryService.instance.find(packageName);
    if (bank == null) return const ResolvedAccount();

    final store = prefs ?? await _prefs;
    final accounts = _loadAccounts(store);
    final remembered = _loadMap(store)[packageName];

    // Кандидаты — счета приложения, названия которых совпадают с именами
    // счетов банка из реестра (по порядку списка банка).
    final candidates = <AccountOption>[];
    for (final name in bank.accountNames) {
      for (final account in accounts) {
        if (account.name.trim().toLowerCase() != name.trim().toLowerCase()) {
          continue;
        }
        if (candidates.any((option) => option.id == account.id)) continue;
        candidates.add(AccountOption(name: account.name, id: account.id));
      }
    }

    // 1) Сохранённый пользователем счёт (если он ещё существует).
    if (remembered != null && accounts.any((a) => a.id == remembered)) {
      return _build(remembered, candidates);
    }

    // 2) Счёт по умолчанию для этого банка (defaultIndex в реестре).
    final defaultName = bank.defaultAccountName.trim().toLowerCase();
    for (final option in candidates) {
      if (option.name.trim().toLowerCase() == defaultName) {
        return _build(option.id, candidates);
      }
    }

    // 3) Первый подходящий счёт банка.
    if (candidates.isNotEmpty) {
      return _build(candidates.first.id, candidates);
    }

    return const ResolvedAccount();
  }

  /// Запоминает выбранный счёт для банка [packageName].
  Future<void> remember(String packageName, String accountId) async {
    final prefs = await _prefs;
    final map = _loadMap(prefs);
    map[packageName] = accountId;
    await prefs.setString(mapKey, jsonEncode(map));
  }

  /// Забыть привязку банка к счёту.
  Future<void> forget(String packageName) async {
    final prefs = await _prefs;
    final map = _loadMap(prefs);
    if (map.remove(packageName) == null) return;
    await prefs.setString(mapKey, jsonEncode(map));
  }

  ResolvedAccount _build(String accountId, List<AccountOption> candidates) {
    return ResolvedAccount(
      accountId: accountId,
      alternatives: candidates.where((o) => o.id != accountId).toList(),
      candidates: candidates,
    );
  }

  /// Счета из prefs['accounts'] (только чтение, StorageService не меняем).
  List<Account> _loadAccounts(SharedPreferences prefs) {
    final raw = prefs.getString('accounts');
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded
          .whereType<Map>()
          .map((item) => Account.fromJson(Map<String, dynamic>.from(item)))
          .toList();
    } catch (e) {
      debugPrint('bank_push_map accounts decode error: $e');
      return [];
    }
  }

  /// Привязки банк → счёт.
  Map<String, String> _loadMap(SharedPreferences prefs) {
    final raw = prefs.getString(mapKey);
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      return decoded.map(
        (key, value) => MapEntry(key.toString(), value.toString()),
      );
    } catch (e) {
      debugPrint('bank_push_map decode error: $e');
      return {};
    }
  }
}
