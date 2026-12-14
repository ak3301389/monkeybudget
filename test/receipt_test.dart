import 'package:flutter_test/flutter_test.dart';
import 'package:home_budget/models.dart';
import 'package:home_budget/services/scanner_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ScannerService.parseReceipt — QR ФНС', () {
    final service = ScannerService();

    setUp(() {
      // Без токена API: позиции не запрашиваются, сеть не используется.
      SharedPreferences.setMockInitialValues({});
    });

    test('сумма, дата и реквизиты берутся из QR', () async {
      const qr = 't=20240115T1830&s=1250.50&fn=9289000100123456'
          '&i=12345&fp=3456789012&n=1';

      final receipt = await service.parseReceipt(qr);

      expect(receipt, isNotNull);
      expect(receipt!.amount, 1250.50);
      expect(receipt.fn, '9289000100123456');
      expect(receipt.fd, '12345');
      expect(receipt.fp, '3456789012');
      expect(receipt.dateTime, DateTime(2024, 1, 15, 18, 30));
      expect(receipt.hasItems, isFalse);
      expect(receipt.total, 1250.50);
      expect(receipt.rawQr, qr);
    });

    test('сумма с запятой и время с секундами', () async {
      const qr = 't=20240229T235959&s=99,90&fn=123&i=1&fp=2';

      final receipt = await service.parseReceipt(qr);

      expect(receipt?.amount, 99.90);
      expect(receipt?.dateTime, DateTime(2024, 2, 29, 23, 59, 59));
    });

    test('старый формат «s=сумма» распознаётся', () async {
      final receipt = await service.parseReceipt('s=99.90');

      expect(receipt?.amount, 99.90);
    });

    test('текст без суммы и реквизитов — null', () async {
      expect(await service.parseReceipt('просто текст'), isNull);
      expect(await service.parseReceipt('   '), isNull);
    });
  });

  group('ReceiptData', () {
    final receipt = ReceiptData(
      storeName: 'Магнит',
      dateTime: DateTime(2024, 1, 15, 18, 30),
      fn: 'fn1',
      fd: 'fd1',
      fp: 'fp1',
      rawQr: 't=20240115T1830&s=350.50&fn=fn1&i=fd1&fp=fp1',
      amount: 350.5,
      items: const [
        ReceiptItem(name: 'Молоко', price: 100.25, quantity: 2, sum: 200.5),
        ReceiptItem(name: 'Хлеб', price: 150, quantity: 1, sum: 150),
      ],
    );

    test('total суммирует позиции, а без позиций берёт amount', () {
      expect(receipt.total, 350.5);
      expect(receipt.hasItems, isTrue);
      expect(const ReceiptData(amount: 42).total, 42);
      expect(const ReceiptData(amount: 42).hasItems, isFalse);
    });

    test('toJson/fromJson сохраняет все поля', () {
      final restored = ReceiptData.fromJson(receipt.toJson());

      expect(restored.storeName, 'Магнит');
      expect(restored.dateTime, DateTime(2024, 1, 15, 18, 30));
      expect(restored.fn, 'fn1');
      expect(restored.fd, 'fd1');
      expect(restored.fp, 'fp1');
      expect(restored.amount, 350.5);
      expect(restored.items.length, 2);
      expect(restored.items.first.name, 'Молоко');
      expect(restored.items.first.price, 100.25);
      expect(restored.items.first.quantity, 2);
      expect(restored.total, 350.5);
    });
  });

  group('Transaction.receipt', () {
    final receipt = ReceiptData(
      storeName: 'Пятёрочка',
      dateTime: DateTime(2024, 3, 1, 12, 0),
      fn: 'fn2',
      amount: 500,
      items: const [
        ReceiptItem(name: 'Сыр', price: 500, quantity: 1, sum: 500)
      ],
    );

    Transaction buildTransaction() => Transaction(
          id: 'tx1',
          amount: 500,
          category: 'Продукты',
          isIncome: false,
          note: 'Пятёрочка',
          date: DateTime(2024, 3, 1, 12, 0),
          accountId: 'acc1',
          currency: 'RUB',
          receipt: receipt,
        );

    test('чек сохраняется при сериализации операции', () {
      final restored = Transaction.fromJson(buildTransaction().toJson());

      expect(restored.receipt, isNotNull);
      expect(restored.receipt!.storeName, 'Пятёрочка');
      expect(restored.receipt!.items.length, 1);
      expect(restored.receipt!.total, 500);
    });

    test('старые операции без чека читаются с null', () {
      final json = buildTransaction().toJson()..remove('receipt');

      expect(Transaction.fromJson(json).receipt, isNull);
    });

    test('copyWith(clearReceipt: true) отвязывает чек', () {
      final cleared = buildTransaction().copyWith(clearReceipt: true);

      expect(cleared.receipt, isNull);
      expect(buildTransaction().copyWith(receipt: null).receipt, isNotNull);
    });
  });
}
