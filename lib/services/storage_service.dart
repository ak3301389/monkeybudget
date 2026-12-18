import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../models.dart';

class StorageService {
  final SharedPreferences prefs;

  /// Словарь автозамен названий магазинов из QR-чеков (JSON-map).
  static const String merchantAliasesKey = 'merchant_aliases';

  StorageService(this.prefs);

  // Сохранение счетов
  void saveAccounts(List<Account> accounts) {
    final json = jsonEncode(accounts.map((a) => a.toJson()).toList());
    prefs.setString('accounts', json);
  }

  List<Account> loadAccounts() {
    final json = prefs.getString('accounts');
    if (json == null) return [];
    try {
      final List<dynamic> list = jsonDecode(json);
      return list.map((a) => Account.fromJson(a)).toList();
    } catch (_) {
      // Битый JSON в хранилище — не роняем приложение.
      return [];
    }
  }

  // Сохранение операций
  void saveTransactions(List<Transaction> transactions) {
    final json = jsonEncode(transactions.map((t) => t.toJson()).toList());
    prefs.setString('transactions', json);
  }

  List<Transaction> loadTransactions() {
    final json = prefs.getString('transactions');
    if (json == null) return [];
    try {
      final List<dynamic> list = jsonDecode(json);
      return list.map((t) => Transaction.fromJson(t)).toList();
    } catch (_) {
      return [];
    }
  }

  // Сохранение категорий расходов
  void saveExpenseCategories(List<Category> categories) {
    final json = jsonEncode(categories.map((c) => c.toJson()).toList());
    prefs.setString('expense_categories', json);
  }

  List<Category> loadExpenseCategories() {
    final json = prefs.getString('expense_categories');
    if (json == null) return [];
    try {
      final List<dynamic> list = jsonDecode(json);
      return list.map((c) => Category.fromJson(c)).toList();
    } catch (_) {
      return [];
    }
  }

  // Сохранение категорий доходов
  void saveIncomeCategories(List<Category> categories) {
    final json = jsonEncode(categories.map((c) => c.toJson()).toList());
    prefs.setString('income_categories', json);
  }

  List<Category> loadIncomeCategories() {
    final json = prefs.getString('income_categories');
    if (json == null) return [];
    try {
      final List<dynamic> list = jsonDecode(json);
      return list.map((c) => Category.fromJson(c)).toList();
    } catch (_) {
      return [];
    }
  }

  // Сохранение подкатегорий расходов
  void saveExpenseSubCategories(List<SubCategory> subCategories) {
    final json = jsonEncode(subCategories.map((s) => s.toJson()).toList());
    prefs.setString('expense_subcategories', json);
  }

  List<SubCategory> loadExpenseSubCategories() {
    final json = prefs.getString('expense_subcategories');
    if (json == null) return [];
    try {
      final List<dynamic> list = jsonDecode(json);
      return list.map((s) => SubCategory.fromJson(s)).toList();
    } catch (_) {
      return [];
    }
  }

  // Сохранение подкатегорий доходов
  void saveIncomeSubCategories(List<SubCategory> subCategories) {
    final json = jsonEncode(subCategories.map((s) => s.toJson()).toList());
    prefs.setString('income_subcategories', json);
  }

  List<SubCategory> loadIncomeSubCategories() {
    final json = prefs.getString('income_subcategories');
    if (json == null) return [];
    try {
      final List<dynamic> list = jsonDecode(json);
      return list.map((s) => SubCategory.fromJson(s)).toList();
    } catch (_) {
      return [];
    }
  }

  // Сохранение регулярных платежей (старые)
  void saveRecurringPayments(List<RecurringPayment> payments) {
    final json = jsonEncode(payments.map((p) => p.toJson()).toList());
    prefs.setString('recurring_payments', json);
  }

  List<RecurringPayment> loadRecurringPayments() {
    final json = prefs.getString('recurring_payments');
    if (json == null) return [];
    try {
      final List<dynamic> list = jsonDecode(json);
      return list.map((p) => RecurringPayment.fromJson(p)).toList();
    } catch (_) {
      return [];
    }
  }

  // ============================================================
  // НОВЫЕ МЕТОДЫ ДЛЯ ПЛАТЕЖЕЙ (Payment)
  // ============================================================

  // Сохранение платежей (новые)
  void savePayments(List<Payment> payments) {
    final json = jsonEncode(payments.map((p) => p.toJson()).toList());
    prefs.setString('payments', json);
  }

  List<Payment> loadPayments() {
    final json = prefs.getString('payments');
    if (json == null) return [];
    try {
      final List<dynamic> list = jsonDecode(json);
      return list.map((p) => Payment.fromJson(p)).toList();
    } catch (_) {
      return [];
    }
  }

  // Настройки
  String getCurrency() => prefs.getString('currency') ?? '₽';
  void setCurrency(String currency) => prefs.setString('currency', currency);

  bool getShowNotifications() => prefs.getBool('showNotifications') ?? true;
  void setShowNotifications(bool value) =>
      prefs.setBool('showNotifications', value);

  bool getIsDarkMode() => prefs.getBool('isDarkMode') ?? false;
  void setIsDarkMode(bool value) => prefs.setBool('isDarkMode', value);

  // ============================================================
  // АВТОЗАМЕНЫ МАГАЗИНОВ ИЗ ЧЕКОВ (merchant_aliases)
  // ============================================================

  /// Словарь замен: нормализованное имя продавца -> пользовательское название.
  Map<String, String> getMerchantAliases() {
    final raw = prefs.getString(merchantAliasesKey);
    if (raw == null || raw.isEmpty) return <String, String>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return <String, String>{};
      final result = <String, String>{};
      decoded.forEach((key, value) {
        if (value == null) return;
        final normalizedKey = key.toString().trim().toLowerCase();
        final normalizedValue = value.toString().trim();
        if (normalizedKey.isNotEmpty && normalizedValue.isNotEmpty) {
          result[normalizedKey] = normalizedValue;
        }
      });
      return result;
    } catch (_) {
      // Битый JSON в хранилище — не роняем приложение.
      return <String, String>{};
    }
  }

  /// Сохраняет замену: rawName -> customName (ключ в нижнем регистре).
  Future<void> saveMerchantAlias(String rawName, String customName) async {
    final key = rawName.trim().toLowerCase();
    final value = customName.trim();
    if (key.isEmpty || value.isEmpty) return;
    if (key == value.toLowerCase()) return;
    final aliases = getMerchantAliases();
    aliases[key] = value;
    await prefs.setString(merchantAliasesKey, jsonEncode(aliases));
  }

  /// Удаляет замену по ключу.
  Future<void> removeMerchantAlias(String key) async {
    final normalizedKey = key.trim().toLowerCase();
    if (normalizedKey.isEmpty) return;
    final aliases = getMerchantAliases();
    if (aliases.remove(normalizedKey) != null) {
      await prefs.setString(merchantAliasesKey, jsonEncode(aliases));
    }
  }

  /// Возвращает пользовательское название продавца или исходное, если замены нет.
  String resolveMerchantAlias(String rawName) {
    final key = rawName.trim().toLowerCase();
    if (key.isEmpty) return rawName;
    final aliases = getMerchantAliases();
    return aliases[key] ?? rawName;
  }

  // Полный экспорт данных
  String exportAllData() {
    final transferCatsJson = getString('transfer_categories');
    final transferSubsJson = getString('transfer_subcategories');

    final data = {
      'accounts': loadAccounts().map((a) => a.toJson()).toList(),
      'transactions': loadTransactions().map((t) => t.toJson()).toList(),
      'expense_categories':
          loadExpenseCategories().map((c) => c.toJson()).toList(),
      'income_categories':
          loadIncomeCategories().map((c) => c.toJson()).toList(),
      'transfer_categories':
          transferCatsJson != null ? jsonDecode(transferCatsJson) : [],
      'expense_subcategories':
          loadExpenseSubCategories().map((s) => s.toJson()).toList(),
      'income_subcategories':
          loadIncomeSubCategories().map((s) => s.toJson()).toList(),
      'transfer_subcategories':
          transferSubsJson != null ? jsonDecode(transferSubsJson) : [],
      'recurring_payments':
          loadRecurringPayments().map((p) => p.toJson()).toList(),
      'payments': loadPayments().map((p) => p.toJson()).toList(),
      // Реестр банков для перехвата push (настройка из UI).
      'user_banks': _loadUserBanks(),
      // Автозамены названий магазинов из QR-чеков.
      'merchant_aliases': getMerchantAliases(),
      'settings': {
        'currency': getCurrency(),
        'showNotifications': getShowNotifications(),
        'isDarkMode': getIsDarkMode(),
      },
    };
    return jsonEncode(data);
  }

  // Банки для перехвата push: JSON-массив из prefs как есть (для экспорта).
  List<dynamic> _loadUserBanks() {
    final raw = prefs.getString('user_banks');
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      return decoded is List ? decoded : [];
    } catch (_) {
      return [];
    }
  }

  // Полный импорт данных.
  // Этап 1 — разобрать и проверить весь JSON, этап 2 — применить данные.
  // Битый JSON не роняет приложение и не применяется частично.
  void importAllData(String json) {
    final pending = <void Function()>[];
    try {
      final decoded = jsonDecode(json);
      if (decoded is! Map) return;
      _collectImportOperations(Map<String, dynamic>.from(decoded), pending);
    } catch (_) {
      // Битый JSON или неверная структура — ничего не применяем.
      return;
    }

    // Этап 2: применяем только полностью разобранные данные.
    for (final apply in pending) {
      apply();
    }
  }

  // Этап 1 импорта: разбор JSON в список операций сохранения (без записи).
  void _collectImportOperations(
      Map<String, dynamic> data, List<void Function()> pending) {
    if (data['accounts'] != null) {
      final accounts =
          (data['accounts'] as List).map((a) => Account.fromJson(a)).toList();
      pending.add(() => saveAccounts(accounts));
    }

    if (data['transactions'] != null) {
      final transactions = (data['transactions'] as List).map((t) {
        if (t['accountId'] == null && t['accountName'] != null) {
          t['accountId'] = t['accountName'];
          t['date'] = t['date'] ?? DateTime.now().toIso8601String();
          t['isPlanned'] = false;
        }
        return Transaction.fromJson(t);
      }).toList();
      pending.add(() => saveTransactions(transactions));
    }

    // Общий формат categories (список строк)
    if (data['categories'] != null && data['expense_categories'] == null) {
      final categories = (data['categories'] as List).cast<String>();
      final expenseCategories = categories
          .where((c) => c != 'Зарплата' && c != 'Подработка')
          .map((c) => Category(c, 'category', '#607D8B'))
          .toList();
      final incomeCategories = categories
          .where((c) => c == 'Зарплата' || c == 'Подработка')
          .map((c) => Category(c, 'work', '#4CAF50'))
          .toList();

      if (expenseCategories.isNotEmpty) {
        pending.add(() => saveExpenseCategories(expenseCategories));
      }
      if (incomeCategories.isNotEmpty) {
        pending.add(() => saveIncomeCategories(incomeCategories));
      }
    }

    // Старый формат
    if (data['expense_categories'] != null) {
      final categories = (data['expense_categories'] as List)
          .map((c) => Category.fromJson(c))
          .toList();
      pending.add(() => saveExpenseCategories(categories));
    }

    if (data['income_categories'] != null) {
      final categories = (data['income_categories'] as List)
          .map((c) => Category.fromJson(c))
          .toList();
      pending.add(() => saveIncomeCategories(categories));
    }

    if (data['expense_subcategories'] != null) {
      final subCategories = (data['expense_subcategories'] as List)
          .map((s) => SubCategory.fromJson(s))
          .toList();
      pending.add(() => saveExpenseSubCategories(subCategories));
    }

    if (data['income_subcategories'] != null) {
      final subCategories = (data['income_subcategories'] as List)
          .map((s) => SubCategory.fromJson(s))
          .toList();
      pending.add(() => saveIncomeSubCategories(subCategories));
    }

    if (data['transfer_categories'] != null) {
      final transferCategories = jsonEncode(data['transfer_categories']);
      pending.add(() => setString('transfer_categories', transferCategories));
    }

    if (data['transfer_subcategories'] != null) {
      final transferSubCategories = jsonEncode(data['transfer_subcategories']);
      pending.add(
          () => setString('transfer_subcategories', transferSubCategories));
    }

    // Общий формат recurring
    if (data['recurring'] != null && data['recurring_payments'] == null) {
      final recurring = (data['recurring'] as List)
          .map((p) => RecurringPayment.fromJson(p))
          .toList();
      pending.add(() => saveRecurringPayments(recurring));
    }

    // Старый формат
    if (data['recurring_payments'] != null) {
      final recurringPayments = (data['recurring_payments'] as List)
          .map((p) => RecurringPayment.fromJson(p))
          .toList();
      pending.add(() => saveRecurringPayments(recurringPayments));
    }

    // НОВЫЕ ПЛАТЕЖИ
    if (data['payments'] != null) {
      final payments =
          (data['payments'] as List).map((p) => Payment.fromJson(p)).toList();
      pending.add(() => savePayments(payments));
    }

    // БАНКИ ДЛЯ ПЕРЕХВАТА PUSH
    if (data['user_banks'] is List) {
      final banks = (data['user_banks'] as List)
          .whereType<Map>()
          .map((b) => BankConfig.fromJson(Map<String, dynamic>.from(b)))
          .where((bank) => bank.packageName.isNotEmpty)
          .toList();
      const key = 'user_banks';
      final encoded = jsonEncode(banks.map((b) => b.toJson()).toList());
      pending.add(() => setString(key, encoded));
    }

    // АВТОЗАМЕНЫ МАГАЗИНОВ ИЗ ЧЕКОВ
    if (data['merchant_aliases'] is Map) {
      final aliases = <String, String>{};
      (data['merchant_aliases'] as Map).forEach((key, value) {
        if (value == null) return;
        final normalizedKey = key.toString().trim().toLowerCase();
        final normalizedValue = value.toString().trim();
        if (normalizedKey.isNotEmpty && normalizedValue.isNotEmpty) {
          aliases[normalizedKey] = normalizedValue;
        }
      });
      final encoded = jsonEncode(aliases);
      pending.add(() => setString(merchantAliasesKey, encoded));
    }

    // Подкатегории из облака (общий формат)
    if (data['subcategories'] != null) {
      final subs = (data['subcategories'] as List)
          .map((s) => SubCategory.fromJson(s))
          .toList();
      final expenseSubs = subs
          .where((s) => !['Зарплата', 'Подработка', 'Дежурства', 'Подарок']
              .contains(s.parentName))
          .toList();
      final incomeSubs = subs
          .where((s) => ['Зарплата', 'Подработка', 'Дежурства', 'Подарок']
              .contains(s.parentName))
          .toList();

      if (expenseSubs.isNotEmpty) {
        pending.add(() => saveExpenseSubCategories(expenseSubs));
      }
      if (incomeSubs.isNotEmpty) {
        pending.add(() => saveIncomeSubCategories(incomeSubs));
      }
    }

    if (data['settings'] is Map) {
      final settings = data['settings'] as Map;
      if (settings['currency'] != null) {
        final currency = settings['currency'].toString();
        pending.add(() => setCurrency(currency));
      }
      if (settings['showNotifications'] is bool) {
        final showNotifications = settings['showNotifications'] as bool;
        pending.add(() => setShowNotifications(showNotifications));
      }
      if (settings['isDarkMode'] is bool) {
        final isDarkMode = settings['isDarkMode'] as bool;
        pending.add(() => setIsDarkMode(isDarkMode));
      }
    }
  }

  // Очистка всех данных
  void clearAll() {
    prefs.remove('accounts');
    prefs.remove('transactions');
    prefs.remove('expense_categories');
    prefs.remove('income_categories');
    prefs.remove('expense_subcategories');
    prefs.remove('income_subcategories');
    prefs.remove('recurring_payments');
    prefs.remove('payments');
    prefs.remove(merchantAliasesKey);
  }

  String? loadLastAccountId() => prefs.getString('last_account_id');
  void saveLastAccountId(String id) => prefs.setString('last_account_id', id);

  String? loadLastCategory() => prefs.getString('last_category');
  void saveLastCategory(String category) =>
      prefs.setString('last_category', category);

  String? getString(String key) => prefs.getString(key);
  void setString(String key, String value) => prefs.setString(key, value);
}
