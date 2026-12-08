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

  /// Сумма с валютой, возможно со знаком: «+ 15 ₽», «на 15.00 RUR»,
  /// «-1 250,00 руб». Группа 1 — знак, группа 2 — число.
  static final RegExp _pushCurrencyAmount = RegExp(
    '([+−–-])?\\s*($_numPattern)\\s*(?:₽|руб\\w*|р\\.|rur|rub)',
    caseSensitive: false,
    unicode: true,
  );

  /// Сумма из форматов push, где число привязано к операции, а не
  /// к остатку. Проверяются ДО [_pushCurrencyAmount]: в уведомлениях Альфы
  /// остаток идёт первым («Снижение с 4 570 ₽»), а сумма операции — позже
  /// («Перевод на 16.00 RUB»), и первое число с валютой брать нельзя.
  static final List<RegExp> _pushFormatAmounts = [
    // Альфа: «Перевод на 16.00 RUB», «Списание со счёта 4*3165 … на 15.00 RUR»,
    // «Перевод с карты на 100,00 RUR».
    RegExp(
      '(?:перевод|перев[её]л|списан\\w*)[^\\d\\-+]{0,40}?\\s+на\\s+($_numPattern)',
      caseSensitive: false,
      unicode: true,
    ),
    // Сбер: «16 ₽ - Плат. счет •• 6050», «+ 15 ₽ — Плат. счёт».
    RegExp(
      '($_numPattern)\\s*(?:₽|руб\\w*|р\\.|rur|rub)\\s*[-−–—]?\\s*'
      '(?:плат|перевод|зачислен|пополнен|снят)',
      caseSensitive: false,
      unicode: true,
    ),
    // Озон: «Перевод по СБП 1 500 ₽».
    RegExp('перевод\\s+по\\s+сбп[^\\d\\-+]{0,25}?($_numPattern)',
        caseSensitive: false, unicode: true),
    // Альфа: «Снижение с 4 570 ₽» — суммы операции в тексте нет,
    // берём единственное число (это остаток).
    RegExp('снижени\\w*[^\\d\\-+]{0,20}?($_numPattern)',
        caseSensitive: false, unicode: true),
  ];

  /// Признаки зачисления в заголовке push: «денежный привет»,
  /// «Деньги от ИВАНОВ И.».
  static final RegExp _pushIncomeTitle =
      RegExp(r'привет|деньги\s+от', caseSensitive: false, unicode: true);

  /// Признаки зачисления в тексте push, которых нет в SMS-шаблонах:
  /// «Перевод по СБП от …», «Деньги от …».
  static final RegExp _pushIncomeText = RegExp(
    r'деньги\s+от|перевод\s+(?:по\s+сбп\s+)?от',
    caseSensitive: false,
    unicode: true,
  );

  /// Признаки расхода в тексте push: «Снижение с 4 570 ₽»,
  /// «Списание со счёта …», «Перевод … Получатель …».
  static final RegExp _pushExpenseText = RegExp(
    r'снижени|списан|получател',
    caseSensitive: false,
    unicode: true,
  );

  static final RegExp _pushDate =
      RegExp(r'(\d{1,2})[.\-/](\d{1,2})[.\-/](\d{2,4})(?!\d)');

  /// Время в тексте push: 23:25 или 23:25:12.
  static final RegExp _pushTime =
      RegExp(r'(\d{1,2}):(\d{2})(?::(\d{2}))?(?!\d)');

  /// Признаки «содержательного» текста уведомления (выбор заметки).
  static final List<RegExp> _contentPatterns = [
    RegExp(
      r'перевод|перевел|перевёл|списан|покупк|оплат|зачислен|поступлен|'
      r'платёж|платеж|сняти|снял',
      caseSensitive: false,
      unicode: true,
    ),
  ];

  /// Слово «перевод» без указания направления («Перевод с карты на 100 RUR»):
  /// в push-уведомлениях такие операции почти всегда расходные.
  static final RegExp _transferPattern =
      RegExp(r'перевод|перевел|перевёл', caseSensitive: false, unicode: true);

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

  /// Разбор банковского push-уведомления (а не SMS).
  ///
  /// Отличия от [parse]:
  /// * сумма ищется сначала по шаблонам операции («Перевод на 16.00 RUB»,
  ///   «16 ₽ - Плат. счет», «Перевод по СБП 1 500 ₽»), затем по «на 15.00 RUR»
  ///   / «+ 15 ₽» (числа из масок карт и счетов вроде «4*3165» и «791*1389»
  ///   вычищаются заранее, остаток «Снижение с 4 570 ₽» не берётся);
  /// * направление: знак «+/-» → слова → «Снижение»/«Списание»/«Получатель»
  ///   → «привет»/«Деньги от»/«Перевод по СБП от» → «Перевод» = расход;
  /// * дата берётся из текста («08.12.2026 23:25:12»), [receivedAt] —
  ///   только если даты в тексте нет;
  /// * заметка — bigText/text до 100 символов, а не заголовок «Уведомление».
  ///
  /// null — уведомление не похоже на операцию (или непонятно направление).
  ParsedSms? parsePush({
    required String title,
    String text = '',
    String bigText = '',
    String sender = '',
    DateTime? receivedAt,
  }) {
    final cleanTitle = _squeeze(title);
    final cleanText = _squeeze(text);
    final cleanBigText = _squeeze(bigText);

    final full = [cleanTitle, cleanBigText, cleanText]
        .where((part) => part.isNotEmpty)
        .join(' ')
        .trim();
    if (full.isEmpty) return null;

    final lower = full.toLowerCase();
    if (_junkPatterns.any((re) => re.hasMatch(lower))) return null;

    final cleaned = _clean(full);

    final signed = _pushAmount(cleaned);
    // Сумма по формату операции («Перевод на 16.00 RUB», «16 ₽ - Плат. счет»)
    // важнее первого числа с валютой: в push Альфы первым идёт остаток.
    final amount = _pushFormatAmount(cleaned) ??
        signed?.value ??
        _keywordAmount(cleaned) ??
        _fallbackAmount(cleaned);
    if (amount == null || amount <= 0 || amount > 100000000) return null;

    final titleLower = cleanTitle.toLowerCase();
    final incomeIndex = _firstIndex(_incomePatterns, lower);
    final expenseIndex = _firstIndex(_expensePatterns, lower);
    final bool isIncome;
    if (signed?.income != null) {
      // Явный знак в push («+ 15 ₽» / «-15 ₽») важнее слов.
      isIncome = signed!.income!;
    } else if (incomeIndex >= 0 || expenseIndex >= 0) {
      isIncome =
          incomeIndex >= 0 && (expenseIndex < 0 || incomeIndex < expenseIndex);
    } else if (_pushExpenseText.hasMatch(lower)) {
      // «Снижение с 4 570 ₽», «Списание со счёта 4*3165», «Получатель …».
      isIncome = false;
    } else if (_pushIncomeTitle.hasMatch(titleLower) ||
        _pushIncomeText.hasMatch(lower)) {
      // «Банк денежный привет от …», «Деньги от …», «Перевод по СБП от …».
      isIncome = true;
    } else if (_transferPattern.hasMatch(lower)) {
      // «Перевод … на 100 RUR» без пояснений — считаем расходом.
      isIncome = false;
    } else {
      return null;
    }

    return ParsedSms(
      amount: amount,
      isIncome: isIncome,
      note: _pushNote(
        title: cleanTitle,
        text: cleanText,
        bigText: cleanBigText,
      ),
      date: _dateFromText(full) ?? receivedAt ?? DateTime.now(),
      raw: full,
      sender: sender,
    );
  }

  String _squeeze(String value) =>
      value.replaceAll(RegExp(r'\s+'), ' ').trim();

  /// Сумма с валютой из текста push (со знаком, если он был).
  _PushAmount? _pushAmount(String text) {
    for (final match in _pushCurrencyAmount.allMatches(text)) {
      final value = _parseNumber(match.group(2) ?? '');
      if (value == null || value <= 0 || value > 100000000) continue;
      final sign = match.group(1);
      if (sign == '+') return _PushAmount(value, true);
      if (sign == '-' || sign == '−' || sign == '–') {
        return _PushAmount(value, false);
      }
      return _PushAmount(value, null);
    }
    return null;
  }

  /// Сумма по «форматным» шаблонам push ([_pushFormatAmounts]).
  /// null — ни один шаблон не сработал (тогда берётся сумма с валютой).
  double? _pushFormatAmount(String text) {
    for (final pattern in _pushFormatAmounts) {
      final match = pattern.firstMatch(text);
      if (match == null) continue;
      final value = _parseNumber(match.group(1) ?? '');
      if (value != null && value > 0 && value <= 100000000) return value;
    }
    return null;
  }

  /// Сумма по контекстным шаблонам («Списание 1250,00»).
  double? _keywordAmount(String text) {
    for (final pattern in _amountPatterns) {
      final match = pattern.firstMatch(text);
      if (match == null) continue;
      final value = _parseNumber(match.group(1) ?? '');
      if (value != null && value > 0) return value;
    }
    return null;
  }

  /// Заметка: bigText → text → title, приоритет содержимому с
  /// «Перевод» / «Списание». Обрезается до 100 символов.
  String _pushNote({
    required String title,
    required String text,
    required String bigText,
  }) {
    final candidates = <String>[
      if (bigText.isNotEmpty) bigText,
      if (text.isNotEmpty) text,
      if (title.isNotEmpty) title,
    ];
    if (candidates.isEmpty) return '';
    for (final candidate in candidates) {
      if (_contentPatterns.any((re) => re.hasMatch(candidate))) {
        return _truncate(candidate, 100);
      }
    }
    return _truncate(candidates.first, 100);
  }

  String _truncate(String value, int limit) {
    final text = value.trim();
    if (text.length <= limit) return text;
    return '${text.substring(0, limit - 3).trimRight()}...';
  }

  /// Дата из текста push. null — даты в тексте нет.
  DateTime? _dateFromText(String text) {
    for (final match in _pushDate.allMatches(text)) {
      final day = int.tryParse(match.group(1) ?? '');
      final month = int.tryParse(match.group(2) ?? '');
      var year = int.tryParse(match.group(3) ?? '');
      if (day == null || month == null || year == null) continue;
      if (year < 100) year += 2000;
      if (year < 2000 || year > 2100) continue;
      if (month < 1 || month > 12 || day < 1 || day > 31) continue;

      var hour = 0;
      var minute = 0;
      var second = 0;
      final rest = text.substring(match.end);
      final time = _pushTime.firstMatch(rest);
      if (time != null && time.start <= 4) {
        final hh = int.tryParse(time.group(1) ?? '');
        final mm = int.tryParse(time.group(2) ?? '');
        final ss = int.tryParse(time.group(3) ?? '');
        if (hh != null && mm != null && hh < 24 && mm < 60) {
          hour = hh;
          minute = mm;
          second = ss != null && ss < 60 ? ss : 0;
        }
      }

      final parsed = DateTime(year, month, day, hour, minute, second);
      // 31.02 и прочие невозможные даты отбрасываем.
      if (parsed.year != year || parsed.month != month || parsed.day != day) {
        continue;
      }
      return parsed;
    }
    return null;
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
        // Маски «4*3165», «791*1389», «12 * 3456», «XX 1234».
        .replaceAll(RegExp(r'\d{1,7}\s*[*•xX]\s*\d{2,7}'), ' ')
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

/// Сумма из push-уведомления: число и знак операции.
///
/// [income]: true — «+», false — «-», null — знака в тексте не было
/// (направление определяется по словам «списание» / «зачисление»).
class _PushAmount {
  final double value;
  final bool? income;

  const _PushAmount(this.value, this.income);
}

