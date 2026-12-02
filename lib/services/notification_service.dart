import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import '../models.dart';
import '../utils/money.dart';

class NotificationService {
  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  Future<void> init() async {
    const androidSettings =
        AndroidInitializationSettings('@mipmap/ic_launcher');
    const iosSettings = DarwinInitializationSettings();
    const settings = InitializationSettings(
      android: androidSettings,
      iOS: iosSettings,
    );

    await _plugin.initialize(settings);

    // Запрос разрешения на уведомления (Android 13+)
    await _plugin
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>()
        ?.requestNotificationsPermission();
  }

  /// Проверяет все платежи и показывает уведомления
  /// для тех, что наступают сегодня или завтра.
  /// [accounts] нужны, чтобы подставить символ валюты счёта платежа.
  Future<void> checkPayments(
    List<Payment> payments, {
    List<Account> accounts = const [],
  }) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final tomorrow = today.add(const Duration(days: 1));

    for (final payment in payments) {
      if (payment.status != 'pending') continue;

      final due = payment.dueDate;
      final paymentDate = DateTime(due.year, due.month, due.day);

      if (paymentDate == today || paymentDate == tomorrow) {
        final type = payment.isIncome ? 'доход' : 'платёж';
        final when = paymentDate == today ? 'Сегодня' : 'Завтра';

        await _showNotification(
          // hashCode может быть отрицательным — приводим к неотрицательному id
          id: payment.id.hashCode & 0x7fffffff,
          title: payment.name,
          body:
              '$when $type: ${formatMoney(payment.amount, getPaymentCurrency(payment, accounts))}',
        );
      }
    }
  }

  Future<void> _showNotification({
    required int id,
    required String title,
    required String body,
  }) async {
    const androidDetails = AndroidNotificationDetails(
      'recurring_payments',
      'Регулярные платежи',
      channelDescription: 'Напоминания о регулярных платежах',
      importance: Importance.high,
      priority: Priority.high,
    );

    const iosDetails = DarwinNotificationDetails();
    const details = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
    );

    await _plugin.show(id, title, body, details);
  }
}
