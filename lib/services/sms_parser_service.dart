import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_sms_inbox/flutter_sms_inbox.dart';
import 'package:permission_handler/permission_handler.dart';

/// Операция, распознанная из SMS.
class ParsedSms {
  /// Сумма операции (всегда > 0).
  final double amount;

  /// true — доход (зачисление), false — расход (списание).
  final bool isIncome;

  /// Короткая заметка (текст SMS, обрезанный до 120 символов).
  final String note;

  /// Дата SMS (дата операции, которую подставляем в диалог).
  final DateTime date;

  /// Полный текст SMS (для предпросмотра в списке).
  final String raw;

  /// Отправитель (номер/имя банка).
  final String sender;

  const ParsedSms({
    required this.amount,
    required this.isIncome,
    required this.note,
    required this.date,
    required this.raw,
    this.sender = '',
  });

  /// Представление в виде карты: {amount, isIncome, note, date, raw}.
  Map<String, dynamic> toMap() => {
        'amount': amount,
        'isIncome': isIncome,
        'note': note,
        'date': date,
        'raw': raw,
        'sender': sender,
      };

  @override
  String toString() => 'ParsedSms($amount, isIncome: $isIncome, note: $note)';
}

/// Разбор банковских SMS: сумма, направление операции, заметка, дата.
///
/// Работает только на Android ([kIsWeb] и другие платформы возвращают
/// пустой результат). Требует разрешение READ_SMS.
class SmsParserService {
  // ================= РЕГУЛЯРКИ =================

  /// Куски суммы: `1 250,00`, `1250.00`, `1.250`, `1250`.
  static const String _numPattern =
      r'\d{1,3}(?:[ \u00A0\u202F]\d{3})+(?:[.,]\d{1,2})?'
      r'|\d+[.,]\d{3}'
      r'|\d+[.,]\d{1,2}'
      r'|\d+';

  /// Служебные SMS — пароли, OTP, коды подтверждения: сумму не берём.
  /// Коды в реальных SMS об операциях («код авторизации 123456»)
  /// намеренно не считаются мусором — иначе терялись бы покупки.
  static final List<RegExp> _junkPatterns = [
    RegExp(r'\b(otp|pin|password|passcode)\b',
        caseSensitive: false, unicode: true),
    RegExp(r'пароль|пин-?код', caseSensitive: false, unicode: true),
    RegExp(r'код\w*\s*(для)?\s*(вход|подтвержд|восстановлен)',
        caseSensitive: false, unicode: true),
    RegExp(r'никому\s+не\s+сообщайте', caseSensitive: false, unicode: true),
  ];

  /// Признаки дохода.
  static final List<RegExp> _incomePatterns = [
    RegExp(
      r'зачислен|поступлен|пополнен|начислен|возврат|зарплат|'
      r'перевод\s+от|получен\w*\s+перевод|кэшбэк|cashback|credited|you\s+received',
      caseSensitive: false,
      unicode: true,
    ),
  ];

  /// Признаки расхода.
  static final List<RegExp> _expensePatterns = [
    RegExp(
      r'списан|оплат|покупк|платёж|платеж|сняти|перевод\s+на|отправлен|'
      r'израсходован|debit|purchase|payment|withdraw',
      caseSensitive: false,
      unicode: true,
    ),
  ];

  /// Контекстные шаблоны поиска суммы (в порядке приоритета).
  static final List<RegExp> _amountPatterns = [
    // «Сумма: 1 250,00», «на сумму 1250.00», «Итого 500»
    RegExp('(?:сумм\\w*|итого|total)[^\\d\\-+]{0,20}($_numPattern)',
        caseSensitive: false, unicode: true),
    // «Списание 1250,00», «Оплата 1 250.00», «Зачисление 5000»
    RegExp(
      '(?:списан\\w*|оплат\\w*|покупк\\w*|зачислен\\w*|поступлен\\w*|'
      'пополнен\\w*|начислен\\w*|возврат\\w*|перевод\\w*|платёж\\w*|'
      'платеж\\w*|сняти\\w*|отправлен\\w*|credited|debit)'
      '[^\\d\\-+]{0,25}($_numPattern)',
      caseSensitive: false,
      unicode: true,
    ),
    // «1250,00 RUB», «1 250.00 ₽»
    RegExp('($_numPattern)\\s*(?:₽|руб|р\\.|rub|rur)',
        caseSensitive: false, unicode: true),
  ];

  bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Запрос разрешения на чтение SMS. true — можно читать входящие.
  Future<bool> ensurePermissions() async {
    if (!isSupported) return false;
    try {
      var status = await Permission.sms.status;
      if (status.isGranted) return true;
      if (status.isPermanentlyDenied) {
        await openAppSettings();
        return false;
      }
      status = await Permission.sms.request();
      if (status.isGranted) return true;
      if (status.isPermanentlyDenied) {
        await openAppSettings();
      }
      return false;
    } catch (e) {
      debugPrint('SMS permission error: $e');
      return false;
    }
  }

  /// Читает входящие SMS и возвращает распознанные операции (свежие сверху).
  Future<List<ParsedSms>> query({int count = 100, int limit = 50}) async {
    if (!isSupported) return const [];
    if (!await ensurePermissions()) return const [];

    final List<SmsMessage> messages;
    try {
      messages = await SmsQuery().querySms(
        kinds: const [SmsQueryKind.inbox],
        count: count,
      );
    } on PlatformException catch (e) {
      debugPrint('SMS query failed: ${e.code} ${e.message}');
      return const [];
    } catch (e) {
      debugPrint('SMS query failed: $e');
      return const [];
    }

    final result = <ParsedSms>[];
    final seen = <String>{};
    for (final message in messages) {
      final parsed = parse(
        message.body ?? '',
        sender: message.address ?? '',
        date: message.date ?? message.dateSent,
      );
      if (parsed == null) continue;
      if (!seen.add(parsed.raw)) continue;
      result.add(parsed);
    }

    result.sort((a, b) => b.date.compareTo(a.date));
    return result.length > limit ? result.sublist(0, limit) : result;
  }

  /// Поток новых распознанных SMS (поллинг раз в [interval]).
  /// Уже существующие на момент подписки SMS не отдаются.
  Stream<ParsedSms> listen({
    Duration interval = const Duration(seconds: 10),
  }) async* {
    if (!isSupported) return;
    final seen = <String>{};
    for (final message in await query(count: 100, limit: 100)) {
      seen.add(message.raw);
    }
    while (true) {
      await Future<void>.delayed(interval);
      if (!isSupported) continue;
      final fresh = await query(count: 20, limit: 20);
      for (final message in fresh) {
        if (seen.add(message.raw)) yield message;
      }
    }
  }

  /// Разбор одного SMS. null — сообщение не похоже на операцию.
  ParsedSms? parse(String body, {String sender = '', DateTime? date}) {
    final text = body.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.isEmpty) return null;

    final lower = text.toLowerCase();
    if (_junkPatterns.any((re) => re.hasMatch(lower))) return null;

    final incomeIndex = _firstIndex(_incomePatterns, lower);
    final expenseIndex = _firstIndex(_expensePatterns, lower);
    if (incomeIndex < 0 && expenseIndex < 0) return null;
    final isIncome =
        incomeIndex >= 0 && (expenseIndex < 0 || incomeIndex < expenseIndex);

    final cleaned = _clean(text);
    double? amount;
    for (final pattern in _amountPatterns) {
      final match = pattern.firstMatch(cleaned);
      if (match == null) continue;
      final value = _parseNumber(match.group(1) ?? '');
      if (value != null && value > 0) {
        amount = value;
        break;
      }
    }
    amount ??= _fallbackAmount(cleaned);
    if (amount == null || amount <= 0 || amount > 100000000) return null;

    final shortNote = text.length > 120 ? '${text.substring(0, 117)}...' : text;

    return ParsedSms(
      amount: amount,
      isIncome: isIncome,
      note: shortNote,
      date: date ?? DateTime.now(),
      raw: text,
      sender: sender,
    );
  }

  int _firstIndex(List<RegExp> patterns, String text) {
    var best = -1;
    for (final pattern in patterns) {
      final match = pattern.firstMatch(text);
      if (match == null) continue;
      if (best < 0 || match.start < best) best = match.start;
    }
    return best;
  }

  /// Убирает маски карт, номера счетов и телефоны,
  /// чтобы они не были приняты за сумму.
  String _clean(String text) {
    final result = text
        .replaceAll(RegExp(r'[*•xX]{2,}\s*\d{2,4}'), ' ')
        .replaceAll(RegExp(r'\d{4}([ -]?\d{4}){2,3}'), ' ')
        .replaceAll(RegExp(r'\d{7,}'), ' ')
        .replaceAll(RegExp(r'\+?\d[\d\s()-]{9,}\d'), ' ');
    return result.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  /// Резервный вариант: максимальное число из «очищенного» текста.
  double? _fallbackAmount(String text) {
    double? best;
    for (final match in RegExp(_numPattern).allMatches(text)) {
      final value = _parseNumber(match.group(0) ?? '');
      if (value == null || value <= 0) continue;
      if (best == null || value > best) best = value;
    }
    return best;
  }

  /// Приводит строку из SMS к double: `1 250,00` → 1250.0, `1250.00` → 1250.0.
  double? _parseNumber(String raw) {
    var value = raw.replaceAll(RegExp(r'[\s\u00A0\u202F]'), '');
    if (value.isEmpty) return null;

    final lastComma = value.lastIndexOf(',');
    final lastDot = value.lastIndexOf('.');
    if (lastComma >= 0 && lastDot >= 0) {
      value = lastComma > lastDot
          ? value.replaceAll('.', '').replaceAll(',', '.') // 1.234,56
          : value.replaceAll(',', ''); // 1,234.56
    } else if (lastComma >= 0) {
      value = _fixSeparator(value, ',');
    } else if (lastDot >= 0) {
      value = _fixSeparator(value, '.');
    }
    return double.tryParse(value);
  }

  String _fixSeparator(String value, String separator) {
    final parts = value.split(separator);
    if (parts.length > 2) return parts.join(); // 1.250.000 → тысячи
    if (parts.first.isEmpty) return parts.last; // ,50
    if (parts.last.isEmpty) return parts.first;
    // Ровно три знака после разделителя считаем тысячами: 1.250 → 1250
    if (parts.last.length == 3) return parts.first + parts.last;
    return '${parts.first}.${parts.last}';
  }
}

