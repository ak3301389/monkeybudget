import 'package:flutter_test/flutter_test.dart';
import 'package:home_budget/services/sms_parser_service.dart';

void main() {
  final parser = SmsParserService();

  group('parsePush — Альфа-Банк', () {
    const title = 'Уведомление';
    const text = 'Списание со счёта 4*3165 Perevod на 15.00 RUR '
        'Получатель 791*1389 08.12.2026 23:25:12';

    test('сумма берётся из «на 15.00 RUR», а не из маски 4*3165', () {
      final parsed = parser.parsePush(title: title, text: text, sender: 'Альфа');
      expect(parsed, isNotNull);
      expect(parsed!.amount, 15.0);
      expect(parsed.isIncome, isFalse);
    });

    test('дата берётся из текста push, а не «сейчас»', () {
      final receivedAt = DateTime(2026, 1, 1, 10, 0);
      final parsed = parser.parsePush(
        title: title,
        text: text,
        sender: 'Альфа',
        receivedAt: receivedAt,
      );
      expect(parsed!.date, DateTime(2026, 12, 8, 23, 25, 12));
    });

    test('заметка — содержимое, а не заголовок «Уведомление»', () {
      final parsed = parser.parsePush(title: title, text: text, sender: 'Альфа');
      expect(parsed!.note.toLowerCase(), contains('списание'));
      expect(parsed.note.length, lessThanOrEqualTo(100));
    });

    test('заметка предпочитает bigText с «Перевод»', () {
      final parsed = parser.parsePush(
        title: title,
        text: 'Короткое уведомление',
        bigText: 'Перевод с карты на 100,00 RUR 09.12.2026 12:00',
        sender: 'Альфа',
      );
      expect(parsed!.amount, 100.0);
      expect(parsed.note, contains('Перевод'));
      expect(parsed.date, DateTime(2026, 12, 9, 12, 0));
    });
  });

  group('parsePush — Сбербанк', () {
    const text = 'Вам денежный привет от АНДРЕЙ ИВАНОВИЧ К. '
        '+ 15 ₽ — Плат. счёт ... 6050 Перевод денежных средств';

    test('«+ 15 ₽» — доход 15.00', () {
      final parsed = parser.parsePush(title: 'Сбербанк', text: text);
      expect(parsed, isNotNull);
      expect(parsed!.amount, 15.0);
      expect(parsed.isIncome, isTrue);
    });

    test('без даты в тексте берётся receivedAt', () {
      final receivedAt = DateTime(2026, 12, 9, 8, 30);
      final parsed = parser.parsePush(
        title: 'Сбербанк',
        text: text,
        receivedAt: receivedAt,
      );
      expect(parsed!.date, receivedAt);
    });
  });

  group('parsePush — Альфа «Снижение» (новый формат)', () {
    const title = 'Уведомление';
    const text = 'Снижение с 4 570 ₽. Перевод на 16.00 RUB '
        'Получатель 79111389 0912.2026 00:31:43';

    test('сумма — перевод (16.00), а не остаток после снижения', () {
      final parsed =
          parser.parsePush(title: title, text: text, sender: 'Альфа-Банк');
      expect(parsed, isNotNull);
      expect(parsed!.amount, 16.0);
      expect(parsed.isIncome, isFalse);
    });

    test('остаток 4 570 и маска получателя 79111389 не берутся за сумму', () {
      final parsed = parser.parsePush(title: title, text: text);
      expect(parsed, isNotNull);
      expect(parsed!.amount, isNot(4570.0));
      expect(parsed.amount, isNot(79111389.0));
      expect(parsed.amount, isNot(7911138.0));
    });
  });

  group('parsePush — Сбер «денежный привет» (новый формат)', () {
    const title = 'Банк денежный привет от АНДРЕЙ ИВАНОВИЧ К.';
    const text = '16 ₽ - Плат. счет •• 6050 "Перевод денежных средств"';

    test('«16 ₽ - Плат. счет» — доход 16.00', () {
      final parsed = parser.parsePush(title: title, text: text);
      expect(parsed, isNotNull);
      expect(parsed!.amount, 16.0);
      expect(parsed.isIncome, isTrue);
    });

    test('маска счёта •• 6050 не принимается за сумму', () {
      final parsed = parser.parsePush(title: title, text: text);
      expect(parsed!.amount, isNot(6050.0));
    });
  });

  group('parsePush — Ozon «Перевод по СБП»', () {
    test('исходящий перевод (Получатель) — расход', () {
      final parsed = parser.parsePush(
        title: 'Ozon Банк',
        text: 'Перевод по СБП 1 500 ₽ Получатель ИВАН И.',
        sender: 'Ozon Банк',
      );
      expect(parsed, isNotNull);
      expect(parsed!.amount, 1500.0);
      expect(parsed.isIncome, isFalse);
    });

    test('входящий перевод «от» — доход', () {
      final parsed = parser.parsePush(
        title: 'Ozon Банк',
        text: 'Перевод по СБП от МАРИЯ П. 2 000 ₽',
        sender: 'Ozon Банк',
      );
      expect(parsed, isNotNull);
      expect(parsed!.amount, 2000.0);
      expect(parsed.isIncome, isTrue);
    });
  });

  group('parsePush — отбрасывание', () {
    test('текст без суммы и операции — null', () {
      expect(parser.parsePush(title: 'Сбербанк', text: 'Вход в приложение'),
          isNull);
    });

    test('код подтверждения — null', () {
      expect(
        parser.parsePush(title: 'Сбербанк', text: 'Код для подтверждения 1234'),
        isNull,
      );
    });
  });

  group('parse (SMS) не сломан', () {
    test('покупка по SMS', () {
      final parsed = parser.parse(
        'Покупка 1 250,00 RUB, карта *1234, баланс 5000.00',
        sender: '900',
        date: DateTime(2026, 12, 9, 10, 0),
      );
      expect(parsed, isNotNull);
      expect(parsed!.amount, 1250.0);
      expect(parsed.isIncome, isFalse);
      expect(parsed.date, DateTime(2026, 12, 9, 10, 0));
    });

    test('зачисление зарплаты по SMS', () {
      final parsed = parser.parse('Зачисление зарплаты 50000 RUB', sender: '900');
      expect(parsed!.amount, 50000.0);
      expect(parsed.isIncome, isTrue);
    });
  });
}
