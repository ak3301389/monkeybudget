import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../models.dart';

/// Разбор QR-кодов кассовых чеков (ФНС) и загрузка списка товаров
/// через API proverkacheka.com.
class ScannerService {
  /// Ключ в SharedPreferences с токеном API проверки чеков.
  static const String apiTokenKey = 'receipt_api_token';

  static const String _apiUrl = 'https://proverkacheka.com/api/v1/check/get';
  static const Duration _apiTimeout = Duration(seconds: 8);

  /// Парсит QR-код чека.
  ///
  /// Для QR ФНС (`t=...&s=...&fn=...&i=...&fp=...&n=...`) возвращает сумму,
  /// дату/время и реквизиты. Если в настройках задан `receipt_api_token`,
  /// дополнительно запрашивает позиции чека. При любой ошибке сети/API
  /// возвращает данные, распознанные из QR, без позиций.
  ///
  /// Возвращает `null`, если распознать сумму или реквизиты не удалось.
  Future<ReceiptData?> parseReceipt(String qrData) async {
    final raw = qrData.trim();
    if (raw.isEmpty) return null;
    debugPrint('=== QR DATA ===');
    debugPrint(raw);

    final fns = _parseFnsQr(raw);
    if (fns != null) {
      final base = ReceiptData(
        dateTime: fns.dateTime,
        fn: fns.fn,
        fd: fns.fd,
        fp: fns.fp,
        rawQr: raw,
        amount: fns.amount,
        items: const [],
      );
      final token = await _loadApiToken();
      if (token.isEmpty) return base;
      final loaded =
          await _loadItemsFromApi(token: token, rawQr: raw, base: base);
      return loaded ?? base;
    }

    // Совместимость со старыми форматами (JSON или текст с суммой).
    return _parseLegacy(raw);
  }

  // ============================================================
  // QR ФНС
  // ============================================================

  /// Поле QR-кода по имени ключа (`t`, `s`, `fn`, `i`, `fp`, `n`).
  String? _qrParam(String raw, String key) {
    final match = RegExp(
      '(?:^|[&?\\s])${RegExp.escape(key)}=([^&\\s]+)',
      caseSensitive: false,
    ).firstMatch(raw);
    final value = match?.group(1);
    if (value == null) return null;
    try {
      final decoded = Uri.decodeComponent(value).trim();
      return decoded.isEmpty ? null : decoded;
    } catch (_) {
      return value.trim();
    }
  }

  _ReceiptQrFields? _parseFnsQr(String raw) {
    final t = _qrParam(raw, 't');
    final s = _qrParam(raw, 's');
    final fn = _qrParam(raw, 'fn');
    if (fn == null || (t == null && s == null)) return null;

    final amount = s == null ? 0.0 : _parseQrAmount(s);
    final dateTime = t == null ? null : _parseQrDateTime(t);
    if (amount <= 0 && dateTime == null) return null;

    return _ReceiptQrFields(
      amount: amount,
      dateTime: dateTime,
      fn: fn,
      fd: _qrParam(raw, 'i'),
      fp: _qrParam(raw, 'fp'),
    );
  }

  /// Сумма из QR: поддерживает точку и запятую (`1250.50`, `1250,50`).
  double _parseQrAmount(String value) {
    final normalized =
        value.replaceAll(',', '.').replaceAll(RegExp(r'[^0-9.]'), '');
    return double.tryParse(normalized) ?? 0;
  }

  /// Дата/время из поля `t`: `YYYYMMDDTHHmm` или `YYYYMMDDTHHmmss`.
  DateTime? _parseQrDateTime(String value) {
    final digits = value.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length >= 12) {
      final year = int.tryParse(digits.substring(0, 4));
      final month = int.tryParse(digits.substring(4, 6));
      final day = int.tryParse(digits.substring(6, 8));
      final hour = int.tryParse(digits.substring(8, 10));
      final minute = int.tryParse(digits.substring(10, 12));
      final second =
          digits.length >= 14 ? int.tryParse(digits.substring(12, 14)) : 0;
      if (year != null &&
          month != null &&
          day != null &&
          hour != null &&
          minute != null) {
        try {
          return DateTime(year, month, day, hour, minute, second ?? 0);
        } catch (_) {
          // Некорректные компоненты даты — пробуем ISO ниже.
        }
      }
    }
    return DateTime.tryParse(value.replaceAll(',', ''));
  }

  // ============================================================
  // API проверки чеков (proverkacheka.com)
  // ============================================================

  Future<String> _loadApiToken() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return (prefs.getString(apiTokenKey) ?? '').trim();
    } catch (e) {
      debugPrint('Receipt token read error: $e');
      return '';
    }
  }

  Future<ReceiptData?> _loadItemsFromApi({
    required String token,
    required String rawQr,
    required ReceiptData base,
  }) async {
    try {
      final response = await http.post(
        Uri.parse(_apiUrl),
        headers: const {'Content-Type': 'application/x-www-form-urlencoded'},
        body: {'token': token, 'qrraw': rawQr},
      ).timeout(_apiTimeout);
      if (response.statusCode != 200) return null;

      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map) return null;
      if (_asInt(decoded['code']) != 1) return null;

      final data = decoded['data'];
      if (data is! Map) return null;
      final json = _decodeApiJson(data['json']);
      if (json == null) return null;

      return _receiptFromApiJson(json, base, rawQr);
    } catch (e) {
      debugPrint('Receipt API error: $e');
      return null;
    }
  }

  /// `data.json` приходит объектом, но встречается и строкой с JSON.
  Map<String, dynamic>? _decodeApiJson(dynamic value) {
    if (value is Map) {
      try {
        return Map<String, dynamic>.from(value);
      } catch (_) {
        return null;
      }
    }
    if (value is String && value.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(value);
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  ReceiptData? _receiptFromApiJson(
    Map<String, dynamic> json,
    ReceiptData base,
    String rawQr,
  ) {
    final storeRaw = json['user'] ?? json['retailPlace'];
    final storeName = storeRaw?.toString().trim();

    final items = <ReceiptItem>[];
    final rawItems = json['items'];
    if (rawItems is List) {
      for (final item in rawItems) {
        if (item is! Map) continue;
        final name = item['name']?.toString().trim() ?? '';
        if (name.isEmpty) continue;
        items.add(ReceiptItem(
          name: name,
          price: _asDouble(item['price']) / 100.0,
          quantity:
              item['quantity'] == null ? 1 : _asDouble(item['quantity'], 1),
          sum: _asDouble(item['sum']) / 100.0,
        ));
      }
    }

    var amount = base.amount;
    final totalSum = _asDouble(json['totalSum']);
    if (totalSum > 0) {
      amount = totalSum / 100.0;
    } else if (amount <= 0 && items.isNotEmpty) {
      amount = items.fold<double>(0, (sum, item) => sum + item.sum);
    }

    return ReceiptData(
      storeName:
          (storeName == null || storeName.isEmpty) ? base.storeName : storeName,
      dateTime: base.dateTime ??
          DateTime.tryParse(json['dateTime']?.toString() ?? ''),
      fn: base.fn,
      fd: base.fd,
      fp: base.fp,
      rawQr: rawQr,
      amount: amount,
      items: items,
    );
  }

  // ============================================================
  // Старые форматы QR (JSON / текст с суммой)
  // ============================================================

  ReceiptData? _parseLegacy(String raw) {
    final fromJson = _fromJson(raw);
    if (fromJson != null) return fromJson;

    final amount = _extractAmount(raw);
    if (amount > 0) {
      return ReceiptData(amount: amount, rawQr: raw);
    }
    return null;
  }

  double _extractAmount(String data) {
    final sumPatterns = [
      RegExp(r'[sS]=(\d+[.,]?\d*)'),
      RegExp(r'sum[":\s]+(\d+[.,]?\d*)'),
      RegExp(r'СУММ?[АA]:\s*(\d+[.,]?\d*)'),
      RegExp(r'total[":\s]+(\d+[.,]?\d*)'),
    ];

    for (final pattern in sumPatterns) {
      final match = pattern.firstMatch(data);
      if (match != null) {
        final text = (match.group(1) ?? '0').replaceAll(',', '.');
        return double.tryParse(text) ?? 0;
      }
    }
    return 0;
  }

  ReceiptData? _fromJson(String raw) {
    Map<String, dynamic>? data;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      data = Map<String, dynamic>.from(decoded);
    } catch (_) {
      return null;
    }

    try {
      final amount = _asDouble(data['totalSum'] ?? data['sum']);
      final store = (data['storeName'] ?? data['user'] ?? data['retailPlace'])
          ?.toString();
      final items = <ReceiptItem>[];
      final rawItems = data['items'];
      if (rawItems is List) {
        for (final item in rawItems) {
          if (item is! Map) continue;
          final name = item['name']?.toString().trim() ?? '';
          if (name.isEmpty) continue;
          items.add(ReceiptItem(
            name: name,
            price: _asDouble(item['price']),
            quantity:
                item['quantity'] == null ? 1 : _asDouble(item['quantity'], 1),
            sum: _asDouble(item['sum']),
          ));
        }
      }
      return ReceiptData(
        storeName: (store == null || store.trim().isEmpty) ? null : store,
        dateTime: DateTime.tryParse(data['dateTime']?.toString() ?? ''),
        rawQr: raw,
        amount: amount,
        items: items,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Разобранные поля QR ФНС.
class _ReceiptQrFields {
  final double amount;
  final DateTime? dateTime;
  final String? fn;
  final String? fd;
  final String? fp;

  const _ReceiptQrFields({
    required this.amount,
    this.dateTime,
    this.fn,
    this.fd,
    this.fp,
  });
}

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
