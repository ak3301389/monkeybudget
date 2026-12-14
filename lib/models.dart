import 'package:flutter/material.dart';

// ============================================================
// БЕЗОПАСНОЕ ПРИВЕДЕНИЕ ЧИСЛОВЫХ ЗНАЧЕНИЙ ИЗ JSON
// (поддержка num и строк, без исключений)
// ============================================================

double _asDouble(dynamic value, [double fallback = 0]) {
  if (value is num) return value.toDouble();
  if (value is String) {
    final parsed = double.tryParse(value.trim().replaceAll(',', '.'));
    if (parsed != null) return parsed;
  }
  return fallback;
}

int _asInt(dynamic value, [int fallback = 0]) {
  if (value is num) return value.toInt();
  if (value is String) {
    final text = value.trim().replaceAll(',', '.');
    final parsed = int.tryParse(text) ?? double.tryParse(text)?.toInt();
    if (parsed != null) return parsed;
  }
  return fallback;
}

int? _asIntOrNull(dynamic value) {
  if (value is num) return value.toInt();
  if (value is String) {
    final text = value.trim().replaceAll(',', '.');
    return int.tryParse(text) ?? double.tryParse(text)?.toInt();
  }
  return null;
}

class Account {
  final String id;
  final String name;
  final String type; // cash, debit, credit
  final double balance;
  final double creditLimit;
  final String bank;
  final String cardNumber;
  final String color;
  final String icon;
  final String? iconPath;
  final int order;

  /// Код валюты счёта: 'RUB' или 'USD'.
  /// У старых записей поля нет — подставляется 'RUB'.
  final String currency;

  Account({
    required this.id,
    required this.name,
    required this.type,
    required this.balance,
    this.creditLimit = 0,
    this.bank = '',
    this.cardNumber = '',
    this.color = '#00897B',
    this.icon = 'wallet',
    this.iconPath,
    this.order = 0,
    this.currency = 'RUB',
  });

  Account copyWith({
    String? name,
    String? type,
    double? balance,
    double? creditLimit,
    String? bank,
    String? cardNumber,
    String? color,
    String? icon,
    String? iconPath,
    int? order,
    String? currency,
  }) {
    return Account(
      id: id,
      name: name ?? this.name,
      type: type ?? this.type,
      balance: balance ?? this.balance,
      creditLimit: creditLimit ?? this.creditLimit,
      bank: bank ?? this.bank,
      cardNumber: cardNumber ?? this.cardNumber,
      color: color ?? this.color,
      icon: icon ?? this.icon,
      iconPath: iconPath ?? this.iconPath,
      order: order ?? this.order,
      currency: currency ?? this.currency,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'type': type,
        'balance': balance,
        'creditLimit': creditLimit,
        'bank': bank,
        'cardNumber': cardNumber,
        'color': color,
        'icon': icon,
        'iconPath': iconPath,
        'order': order,
        'currency': currency,
      };

  factory Account.fromJson(Map<String, dynamic> json) => Account(
        id: json['id'] ?? DateTime.now().toString(),
        name: json['name'] ?? '',
        type: json['type'] ?? 'cash',
        balance: _asDouble(json['balance']),
        creditLimit: _asDouble(json['creditLimit']),
        bank: json['bank'] ?? '',
        cardNumber: json['cardNumber'] ?? '',
        color: json['color'] ?? '#4CAF50',
        icon: json['icon'] ?? 'wallet',
        iconPath: json['iconPath'],
        order: _asInt(json['order']),
        currency: json['currency']?.toString() ?? 'RUB',
      );
}

class Category {
  final String name;
  final String iconName; // имя иконки ('shopping', 'home', ...)
  final String color;

  Category(this.name, this.iconName, this.color);

  Map<String, dynamic> toJson() => {
        'name': name,
        'iconName': iconName,
        'color': color,
      };

  factory Category.fromJson(Map<String, dynamic> json) => Category(
        json['name'] ?? '',
        json['iconName'] ?? 'category',
        json['color'] ?? '#607D8B',
      );
}

class SubCategory {
  final String name;
  final String parentName;
  final IconData icon;

  SubCategory(this.name, this.parentName, this.icon);

  Map<String, dynamic> toJson() => {
        'name': name,
        'parentName': parentName,
        'icon': icon.codePoint.toString(),
      };

  factory SubCategory.fromJson(Map<String, dynamic> json) => SubCategory(
        json['name'] ?? '',
        json['parentName'] ?? '',
        // ignore: non_const_argument_for_const_parameter
        IconData(int.tryParse(json['icon']?.toString() ?? '0') ?? 0,
            fontFamily: 'MaterialIcons'),
      );
}

// ============================================================
// КАССОВЫЙ ЧЕК (QR ФНС / API proverkacheka.com)
// ============================================================

/// Позиция кассового чека.
class ReceiptItem {
  final String name;
  final double price;
  final double quantity;
  final double sum;

  const ReceiptItem({
    required this.name,
    this.price = 0,
    this.quantity = 1,
    this.sum = 0,
  });

  Map<String, dynamic> toJson() => {
        'name': name,
        'price': price,
        'quantity': quantity,
        'sum': sum,
      };

  factory ReceiptItem.fromJson(Map<String, dynamic> json) => ReceiptItem(
        name: json['name']?.toString() ?? '',
        price: _asDouble(json['price']),
        quantity: json['quantity'] == null ? 1 : _asDouble(json['quantity'], 1),
        sum: _asDouble(json['sum']),
      );
}

/// Данные кассового чека, прикреплённого к операции.
///
/// [items] может быть пустым, если нет токена API проверки чеков —
/// тогда остаются только сумма, дата/время и реквизиты из QR.
class ReceiptData {
  final String? storeName;
  final DateTime? dateTime;

  /// Номер фискального накопителя.
  final String? fn;

  /// Номер фискального документа (поле `i` в QR).
  final String? fd;

  /// Фискальный признак документа.
  final String? fp;

  /// Исходный текст QR-кода.
  final String? rawQr;

  /// Итоговая сумма чека.
  final double amount;

  final List<ReceiptItem> items;

  const ReceiptData({
    this.storeName,
    this.dateTime,
    this.fn,
    this.fd,
    this.fp,
    this.rawQr,
    this.amount = 0,
    this.items = const [],
  });

  bool get hasItems => items.isNotEmpty;

  /// Сумма по позициям; если позиций нет — итоговая сумма чека.
  double get total {
    if (items.isEmpty) return amount;
    return items.fold<double>(0, (sum, item) => sum + item.sum);
  }

  ReceiptData copyWith({
    String? storeName,
    DateTime? dateTime,
    String? fn,
    String? fd,
    String? fp,
    String? rawQr,
    double? amount,
    List<ReceiptItem>? items,
  }) {
    return ReceiptData(
      storeName: storeName ?? this.storeName,
      dateTime: dateTime ?? this.dateTime,
      fn: fn ?? this.fn,
      fd: fd ?? this.fd,
      fp: fp ?? this.fp,
      rawQr: rawQr ?? this.rawQr,
      amount: amount ?? this.amount,
      items: items ?? this.items,
    );
  }

  Map<String, dynamic> toJson() => {
        'storeName': storeName,
        'dateTime': dateTime?.toIso8601String(),
        'fn': fn,
        'fd': fd,
        'fp': fp,
        'rawQr': rawQr,
        'amount': amount,
        'items': items.map((item) => item.toJson()).toList(),
      };

  factory ReceiptData.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'];
    return ReceiptData(
      storeName: json['storeName']?.toString(),
      dateTime: json['dateTime'] != null
          ? DateTime.tryParse(json['dateTime'].toString())
          : null,
      fn: json['fn']?.toString(),
      fd: json['fd']?.toString(),
      fp: json['fp']?.toString(),
      rawQr: json['rawQr']?.toString(),
      amount: _asDouble(json['amount']),
      items: rawItems is List
          ? rawItems
              .whereType<Map>()
              .map((item) =>
                  ReceiptItem.fromJson(Map<String, dynamic>.from(item)))
              .toList()
          : const [],
    );
  }
}

class Transaction {
  final String id;
  final double amount;
  final String category;
  final String? subCategory;
  final bool isIncome;
  final String note;
  final DateTime date;
  final String accountId;
  final String? toAccountId;
  final bool isPlanned;
  final DateTime? plannedDate;

  /// Код валюты операции (валюта счёта списания/зачисления).
  /// null у старых записей — тогда берётся валюта счёта.
  final String? currency;

  /// Сумма зачисления при переводе в другую валюту (у счёта-получателя своя валюта).
  final double? toAmount;

  /// Прикреплённый кассовый чек (QR ФНС).
  final ReceiptData? receipt;

  Transaction({
    required this.id,
    required this.amount,
    required this.category,
    this.subCategory,
    required this.isIncome,
    required this.note,
    required this.date,
    required this.accountId,
    this.toAccountId,
    this.isPlanned = false,
    this.plannedDate,
    this.currency,
    this.toAmount,
    this.receipt,
  });

  bool get isTransfer => toAccountId != null;

  /// Сколько реально зачислится на счёт-получатель.
  double get effectiveToAmount => toAmount ?? amount;

  Transaction copyWith({
    double? amount,
    String? category,
    String? subCategory,
    bool? isIncome,
    String? note,
    DateTime? date,
    String? accountId,
    String? toAccountId,
    bool? isPlanned,
    DateTime? plannedDate,
    String? currency,
    double? toAmount,
    bool clearToAmount = false,
    ReceiptData? receipt,
    bool clearReceipt = false,
  }) {
    return Transaction(
      id: id,
      amount: amount ?? this.amount,
      category: category ?? this.category,
      subCategory: subCategory ?? this.subCategory,
      isIncome: isIncome ?? this.isIncome,
      note: note ?? this.note,
      date: date ?? this.date,
      accountId: accountId ?? this.accountId,
      toAccountId: toAccountId ?? this.toAccountId,
      isPlanned: isPlanned ?? this.isPlanned,
      plannedDate: plannedDate ?? this.plannedDate,
      currency: currency ?? this.currency,
      toAmount: clearToAmount ? null : (toAmount ?? this.toAmount),
      receipt: clearReceipt ? null : (receipt ?? this.receipt),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'amount': amount,
        'category': category,
        'subCategory': subCategory,
        'isIncome': isIncome,
        'note': note,
        'date': date.toIso8601String(),
        'accountId': accountId,
        'toAccountId': toAccountId,
        'isPlanned': isPlanned,
        'plannedDate': plannedDate?.toIso8601String(),
        'currency': currency,
        'toAmount': toAmount,
        'receipt': receipt?.toJson(),
      };

  factory Transaction.fromJson(Map<String, dynamic> json) => Transaction(
        id: json['id'] ?? DateTime.now().toString(),
        amount: _asDouble(json['amount']),
        category: json['category'] ?? '',
        subCategory: json['subCategory'],
        isIncome: json['isIncome'] ?? false,
        note: json['note'] ?? '',
        date: json['date'] != null
            ? DateTime.tryParse(json['date'].toString()) ?? DateTime.now()
            : DateTime.now(),
        accountId: json['accountId'] ?? json['accountName'] ?? '',
        toAccountId: json['toAccountId'],
        isPlanned: json['isPlanned'] ?? false,
        plannedDate: json['plannedDate'] != null
            ? DateTime.tryParse(json['plannedDate'].toString())
            : null,
        currency: json['currency']?.toString(),
        toAmount: json['toAmount'] == null ? null : _asDouble(json['toAmount']),
        receipt: json['receipt'] is Map
            ? ReceiptData.fromJson(
                Map<String, dynamic>.from(json['receipt'] as Map))
            : null,
      );
}

class RecurringPayment {
  final String id;
  final String name;
  final double amount;
  final String category;
  final String? subCategory;
  final bool isIncome;
  final String accountId;
  String? fromAccountId;
  String? paymentType;
  final String frequency;
  final int interval;
  final int? dayOfWeek;
  final int? dayOfMonth;
  final DateTime? startDate;
  final DateTime? nextDate;
  final bool isActive;

  RecurringPayment({
    required this.id,
    required this.name,
    required this.amount,
    required this.category,
    this.subCategory,
    required this.isIncome,
    required this.accountId,
    this.fromAccountId,
    this.paymentType,
    required this.frequency,
    this.interval = 1,
    this.dayOfWeek,
    this.dayOfMonth,
    this.startDate,
    this.nextDate,
    this.isActive = true,
  });

  RecurringPayment copyWith({
    String? name,
    double? amount,
    String? category,
    String? subCategory,
    bool? isIncome,
    String? accountId,
    String? fromAccountId,
    String? paymentType,
    String? frequency,
    int? interval,
    int? dayOfWeek,
    int? dayOfMonth,
    DateTime? startDate,
    DateTime? nextDate,
    bool? isActive,
  }) {
    return RecurringPayment(
      id: id,
      name: name ?? this.name,
      amount: amount ?? this.amount,
      category: category ?? this.category,
      subCategory: subCategory ?? this.subCategory,
      isIncome: isIncome ?? this.isIncome,
      accountId: accountId ?? this.accountId,
      fromAccountId: fromAccountId ?? this.fromAccountId,
      paymentType: paymentType ?? this.paymentType,
      frequency: frequency ?? this.frequency,
      interval: interval ?? this.interval,
      dayOfWeek: dayOfWeek ?? this.dayOfWeek,
      dayOfMonth: dayOfMonth ?? this.dayOfMonth,
      startDate: startDate ?? this.startDate,
      nextDate: nextDate ?? this.nextDate,
      isActive: isActive ?? this.isActive,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'amount': amount,
        'category': category,
        'subCategory': subCategory,
        'isIncome': isIncome,
        'accountId': accountId,
        'fromAccountId': fromAccountId,
        'paymentType': paymentType,
        'frequency': frequency,
        'interval': interval,
        'dayOfWeek': dayOfWeek,
        'dayOfMonth': dayOfMonth,
        'startDate': startDate?.toIso8601String(),
        'nextDate': nextDate?.toIso8601String(),
        'isActive': isActive,
      };

  factory RecurringPayment.fromJson(Map<String, dynamic> json) =>
      RecurringPayment(
        id: json['id'] ?? DateTime.now().toString(),
        name: json['name'] ?? '',
        amount: _asDouble(json['amount']),
        category: json['category'] ?? '',
        subCategory: json['subCategory'],
        isIncome: json['isIncome'] ?? false,
        accountId: json['accountId'] ?? json['accountName'] ?? '',
        fromAccountId: json['fromAccountId'],
        paymentType: json['paymentType'],
        frequency: json['frequency'] ?? 'monthly',
        interval: _asInt(json['interval'], 1),
        dayOfWeek: _asIntOrNull(json['dayOfWeek']),
        dayOfMonth: _asIntOrNull(json['dayOfMonth']),
        startDate: json['startDate'] != null
            ? DateTime.tryParse(json['startDate'].toString())
            : null,
        nextDate: json['nextDate'] != null
            ? DateTime.tryParse(json['nextDate'].toString())
            : null,
        isActive: json['isActive'] ?? true,
      );
}

// ============================================================
// НОВАЯ МОДЕЛЬ ПЛАТЕЖА (для раздела "Ближайшие платежи")
// ============================================================

class Payment {
  final String id;
  final String? seriesId; // null, если платёж разовый
  final String name;
  final double amount;
  final bool isIncome;
  final String category;
  final String? subCategory;
  final String fromAccountId;
  final String toAccountId;
  final DateTime dueDate; // когда должен быть оплачен
  final String status; // 'pending' | 'paid'
  final DateTime? paidAt; // когда фактически оплачен
  final String frequency;
  final int interval;
  final String? iconPath;
  final String? color;

  /// Сумма зачисления при переводе на счёт в другой валюте.
  final double? toAmount;

  /// id операции, созданной при оплате (чтобы корректно откатывать платёж).
  final String? transactionId;

  Payment({
    required this.id,
    this.seriesId,
    required this.name,
    required this.amount,
    required this.isIncome,
    required this.category,
    this.subCategory,
    required this.fromAccountId,
    required this.toAccountId,
    required this.dueDate,
    this.status = 'pending',
    this.paidAt,
    this.frequency = 'monthly',
    this.interval = 1,
    this.iconPath,
    this.color,
    this.toAmount,
    this.transactionId,
  });

  /// Сколько реально зачислится на счёт-получатель.
  double get effectiveToAmount => toAmount ?? amount;

  Payment copyWith({
    String? id,
    String? seriesId,
    String? name,
    double? amount,
    bool? isIncome,
    String? category,
    String? subCategory,
    String? fromAccountId,
    String? toAccountId,
    DateTime? dueDate,
    String? status,
    DateTime? paidAt,
    String? frequency,
    int? interval,
    String? iconPath,
    String? color,
    double? toAmount,
    bool clearToAmount = false,
    String? transactionId,
  }) {
    return Payment(
      id: id ?? this.id,
      seriesId: seriesId ?? this.seriesId,
      name: name ?? this.name,
      amount: amount ?? this.amount,
      isIncome: isIncome ?? this.isIncome,
      category: category ?? this.category,
      subCategory: subCategory ?? this.subCategory,
      fromAccountId: fromAccountId ?? this.fromAccountId,
      toAccountId: toAccountId ?? this.toAccountId,
      dueDate: dueDate ?? this.dueDate,
      status: status ?? this.status,
      paidAt: paidAt ?? this.paidAt,
      frequency: frequency ?? this.frequency,
      interval: interval ?? this.interval,
      iconPath: iconPath ?? this.iconPath,
      color: color ?? this.color,
      toAmount: clearToAmount ? null : (toAmount ?? this.toAmount),
      transactionId: transactionId ?? this.transactionId,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'seriesId': seriesId,
        'name': name,
        'amount': amount,
        'isIncome': isIncome,
        'category': category,
        'subCategory': subCategory,
        'fromAccountId': fromAccountId,
        'toAccountId': toAccountId,
        'dueDate': dueDate.toIso8601String(),
        'status': status,
        'paidAt': paidAt?.toIso8601String(),
        'frequency': frequency,
        'interval': interval,
        'iconPath': iconPath,
        'color': color,
        'toAmount': toAmount,
        'transactionId': transactionId,
      };

  factory Payment.fromJson(Map<String, dynamic> json) => Payment(
        id: json['id']?.toString() ?? '',
        seriesId: json['seriesId'],
        name: json['name']?.toString() ?? '',
        amount: _asDouble(json['amount']),
        isIncome: json['isIncome'] ?? false,
        category: json['category'] ?? '',
        subCategory: json['subCategory'],
        fromAccountId: json['fromAccountId'] ?? '',
        toAccountId: json['toAccountId'] ?? '',
        dueDate: DateTime.tryParse(json['dueDate']?.toString() ?? '') ??
            DateTime.now(),
        status: json['status'] ?? 'pending',
        paidAt: json['paidAt'] != null
            ? DateTime.tryParse(json['paidAt'].toString())
            : null,
        frequency: json['frequency'] ?? 'monthly',
        interval: _asInt(json['interval'], 1),
        iconPath: json['iconPath'],
        color: json['color'],
        toAmount: json['toAmount'] == null ? null : _asDouble(json['toAmount']),
        transactionId: json['transactionId']?.toString(),
      );
}

// ============================================================
// СПИСОК БАНКОВСКИХ ИКОНОК
// ============================================================

final List<Map<String, String>> bankIcons = [
  {'name': 'Сбер', 'path': 'assets/icons/banks/sber.png'},
  {'name': 'Сбер К', 'path': 'assets/icons/banks/sber_k.png'},
  {'name': 'Альфа', 'path': 'assets/icons/banks/alfa.png'},
  {'name': 'Альфа 70', 'path': 'assets/icons/banks/a.png'},
  {'name': 'Альфа 90', 'path': 'assets/icons/banks/a.png'},
  {'name': 'Т-Банк', 'path': 'assets/icons/banks/tbank.png'},
  {'name': 'АТБ', 'path': 'assets/icons/banks/atb.png'},
  {'name': 'Халва', 'path': 'assets/icons/banks/halva.png'},
  {'name': 'Озон', 'path': 'assets/icons/banks/ozon.png'},
  {'name': 'WB', 'path': 'assets/icons/banks/wb.png'},
];

// ============================================================
// НАСТРОЙКА БАНКА ДЛЯ ПЕРЕХВАТА PUSH-УВЕДОМЛЕНИЙ
// ============================================================

/// Банк, уведомления которого перехватываем (настраивается в UI).
///
/// Хранится в prefs['user_banks'] как JSON-массив
/// (см. BankRegistryService). Заменяет старый захардкоженный
/// список банков: пакет, название, счета и иконка — данные, а не код.
class BankConfig {
  /// packageName приложения банка из Android (evt.packageName).
  final String packageName;

  /// Отображаемое название банка («Сбербанк»).
  final String bankName;

  /// Названия счетов приложения, которые соответствуют банку
  /// (["Сбер К", "Сбер"]).
  final List<String> accountNames;

  /// Индекс счёта по умолчанию в [accountNames].
  final int defaultIndex;

  /// Путь к иконке банка в assets
  /// (например, 'assets/icons/banks/alfa.png').
  /// Пустая строка — стандартная иконка в UI.
  final String iconPath;

  const BankConfig({
    required this.packageName,
    required this.bankName,
    this.accountNames = const [],
    this.defaultIndex = 0,
    this.iconPath = defaultIcon,
  });

  /// Иконка по умолчанию для банков, добавленных вручную:
  /// пустая строка — в UI рисуется иконка Icons.account_balance.
  static const String defaultIcon = '';

  /// Счёт по умолчанию (индекс защищён от выхода за границы списка).
  String get defaultAccountName {
    if (accountNames.isEmpty) return bankName;
    final index = defaultIndex.clamp(0, accountNames.length - 1);
    return accountNames[index];
  }

  /// Есть ли счета, между которыми можно выбирать.
  bool get hasMultipleAccounts => accountNames.length > 1;

  BankConfig copyWith({
    String? packageName,
    String? bankName,
    List<String>? accountNames,
    int? defaultIndex,
    String? iconPath,
  }) {
    return BankConfig(
      packageName: packageName ?? this.packageName,
      bankName: bankName ?? this.bankName,
      accountNames: accountNames ?? this.accountNames,
      defaultIndex: defaultIndex ?? this.defaultIndex,
      iconPath: iconPath ?? this.iconPath,
    );
  }

  Map<String, dynamic> toJson() => {
        'packageName': packageName,
        'bankName': bankName,
        'accountNames': accountNames,
        'defaultIndex': defaultIndex,
        'iconPath': iconPath,
      };

  factory BankConfig.fromJson(Map<String, dynamic> json) {
    // accountNames может прийти не списком (битый бэкап) — не падаем.
    final rawNames = json['accountNames'];
    final names = <String>[
      if (rawNames is List)
        for (final item in rawNames)
          if (item?.toString().trim().isNotEmpty ?? false)
            item.toString().trim(),
    ];
    return BankConfig(
      packageName: json['packageName']?.toString().trim() ?? '',
      bankName: json['bankName']?.toString().trim() ?? '',
      accountNames: names,
      defaultIndex: _asInt(json['defaultIndex']),
      iconPath: json['iconPath']?.toString() ?? defaultIcon,
    );
  }

  @override
  String toString() =>
      'BankConfig($packageName, $bankName, $accountNames, $defaultIndex)';
}
