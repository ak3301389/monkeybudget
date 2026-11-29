// payment_schedule.dart
class PaymentSchedule {
  final List<DateTime> dates;
  final int currentIndex;

  PaymentSchedule({
    required this.dates,
    this.currentIndex = 0,
  });

  DateTime? get nextDate =>
      currentIndex < dates.length ? dates[currentIndex] : null;

  bool get isComplete => currentIndex >= dates.length;

  PaymentSchedule advance() {
    if (isComplete) return this;
    return PaymentSchedule(
      dates: dates,
      currentIndex: currentIndex + 1,
    );
  }

  // Создание графика по шаблону
  factory PaymentSchedule.fromPattern({
    required DateTime startDate,
    required String frequency,
    int interval = 1,
    int? dayOfWeek,
    int? dayOfMonth,
    int count = 12,
  }) {
    final dates = <DateTime>[];

    // ⭐ Разовый платёж ('once'): ровно одна дата, повторов нет.
    // count игнорируется — иначе разовый платёж превратится в серию.
    if (frequency == 'once') {
      dates.add(startDate);
      return PaymentSchedule(dates: dates);
    }

    DateTime current = startDate;

    // Запоминаем день месяца из startDate, чтобы он не менялся
    final fixedDayOfMonth = dayOfMonth ?? startDate.day;

    for (int i = 0; i < count; i++) {
      dates.add(current);
      current = _addInterval(
        current,
        frequency,
        interval,
        dayOfWeek,
        fixedDayOfMonth,
      );
    }
    return PaymentSchedule(dates: dates);
  }

  /// Ограничивает день последним днём месяца,
  /// например 31 января + 1 месяц → 28/29 февраля.
  static DateTime _clampDayToMonth(int year, int month, int day) {
    final lastDay = DateTime(year, month + 1, 0).day;
    return DateTime(year, month, day > lastDay ? lastDay : day);
  }

  static DateTime _addInterval(
    DateTime date,
    String frequency,
    int interval,
    int? dayOfWeek,
    int? dayOfMonth,
  ) {
    switch (frequency) {
      case 'once':
        // Разовый платёж не повторяется
        return date;
      case 'daily':
        return date.add(Duration(days: interval));
      case 'weekly':
        final targetDay = dayOfWeek ?? date.weekday;
        var daysUntil = (targetDay - date.weekday) % 7;
        if (daysUntil <= 0) daysUntil += 7;
        return date.add(Duration(days: daysUntil + (interval - 1) * 7));
      case 'biweekly':
        return date.add(const Duration(days: 14));
      case 'monthly':
        final targetDay = dayOfMonth ?? date.day;
        DateTime next = _clampDayToMonth(date.year, date.month, targetDay);
        if (!next.isAfter(date)) {
          final targetMonth = DateTime(date.year, date.month + interval);
          next = _clampDayToMonth(
            targetMonth.year,
            targetMonth.month,
            targetDay,
          );
        }
        return next;
      case 'yearly':
        // 29 февраля в невисокосный год → 28 февраля
        return _clampDayToMonth(
          date.year + interval,
          date.month,
          date.day,
        );
      default:
        return date.add(Duration(days: interval));
    }
  }

  // Сериализация для хранения
  Map<String, dynamic> toJson() => {
        'dates': dates.map((d) => d.toIso8601String()).toList(),
        'currentIndex': currentIndex,
      };

  factory PaymentSchedule.fromJson(Map<String, dynamic> json) =>
      PaymentSchedule(
        dates: (json['dates'] as List).map((d) => DateTime.parse(d)).toList(),
        currentIndex: json['currentIndex'] ?? 0,
      );
}
