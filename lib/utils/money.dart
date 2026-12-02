import '../models.dart';

// ============================================================
// ВАЛЮТЫ: коды, символы, форматирование сумм
// ============================================================

/// Базовая валюта приложения (используется как значение по умолчанию).
const String kDefaultCurrency = 'RUB';

/// Поддерживаемые валюты: код -> символ.
const Map<String, String> currencySymbols = {
  'RUB': '₽',
  'USD': r'$',
};

/// Поддерживаемые валюты: код -> название для интерфейса.
const Map<String, String> currencyNames = {
  'RUB': 'Рубли',
  'USD': 'Доллары',
};

/// Порядок вывода валют в интерфейсе.
const List<String> supportedCurrencies = ['RUB', 'USD'];

/// Приводит любое представление валюты ('₽', '$', 'rub', 'USD') к коду ('RUB' / 'USD').
String normalizeCurrency(String? value) {
  final raw = value?.trim();
  if (raw == null || raw.isEmpty) return kDefaultCurrency;

  final upper = raw.toUpperCase();
  if (currencySymbols.containsKey(upper)) return upper;

  switch (raw) {
    case '₽':
    case 'руб':
    case 'руб.':
    case 'рубль':
    case 'рубли':
      return 'RUB';
    case r'$':
    case 'доллар':
    case 'доллары':
      return 'USD';
  }
  return upper;
}

/// Символ валюты по коду (для неизвестных кодов вернёт сам код).
String currencySymbol(String? currency) {
  final code = normalizeCurrency(currency);
  return currencySymbols[code] ?? code;
}

/// Название валюты для интерфейса.
String currencyName(String? currency) {
  final code = normalizeCurrency(currency);
  return currencyNames[code] ?? code;
}

/// Сумма с указанным числом знаков и символом валюты.
String formatMoneyFixed(
  double amount,
  String? currency, {
  int fractionDigits = 2,
}) {
  return '${amount.toStringAsFixed(fractionDigits)} ${currencySymbol(currency)}';
}

/// Сумма с символом валюты: `1234.56 ₽`.
String formatMoney(double amount, [String? currency]) =>
    formatMoneyFixed(amount, currency);

/// Сумма без копеек: `1235 ₽` (для итоговых карточек).
String formatMoneyShort(double amount, [String? currency]) =>
    formatMoneyFixed(amount, currency, fractionDigits: 0);

/// Добавляет сумму в копилку по валютам (ключ — код валюты).
void addToCurrencyTotals(
  Map<String, double> totals,
  String? currency,
  double amount,
) {
  final code = normalizeCurrency(currency);
  totals[code] = (totals[code] ?? 0) + amount;
}

/// Складывает два словаря «валюта -> сумма» (второй добавляется в первый).
void mergeCurrencyTotals(Map<String, double> target, Map<String, double> source) {
  source.forEach((code, amount) => addToCurrencyTotals(target, code, amount));
}

/// Строка итогов по валютам: `1000.00 ₽ + 100.00 $`.
/// Если валюта одна — выводится только она, если сумм нет — `0` в базовой валюте.
String formatCurrencyTotals(
  Map<String, double> totals, {
  int fractionDigits = 2,
  String? fallbackCurrency,
  String separator = ' + ',
}) {
  final normalized = <String, double>{};
  totals.forEach((code, amount) => addToCurrencyTotals(normalized, code, amount));

  final codes = normalized.keys.where((code) => normalized[code] != 0).toList()
    ..sort(compareCurrencies);

  if (codes.isEmpty) {
    return formatMoneyFixed(
      0,
      fallbackCurrency ?? kDefaultCurrency,
      fractionDigits: fractionDigits,
    );
  }

  return codes
      .map((code) => formatMoneyFixed(
            normalized[code]!,
            code,
            fractionDigits: fractionDigits,
          ))
      .join(separator);
}

/// Сравнение кодов валют для стабильного порядка вывода.
int compareCurrencies(String a, String b) {
  final ia = supportedCurrencies.indexOf(a);
  final ib = supportedCurrencies.indexOf(b);
  if (ia != -1 && ib != -1) return ia.compareTo(ib);
  if (ia != -1) return -1;
  if (ib != -1) return 1;
  return a.compareTo(b);
}

/// Валюта счёта по его id. Если счёт не найден — [fallback] (или базовая валюта).
String getAccountCurrency(
  String? accountId,
  List<Account> accounts, {
  String? fallback,
}) {
  if (accountId != null && accountId.isNotEmpty) {
    for (final account in accounts) {
      if (account.id == accountId) {
        return normalizeCurrency(account.currency);
      }
    }
  }
  return normalizeCurrency(fallback);
}

/// Валюта операции: сохранённая в операции либо валюта её счёта.
String getTransactionCurrency(
  Transaction transaction,
  List<Account> accounts, {
  String? fallback,
}) {
  final stored = transaction.currency;
  if (stored != null && stored.isNotEmpty) return normalizeCurrency(stored);
  return getAccountCurrency(transaction.accountId, accounts, fallback: fallback);
}

/// Валюта платежа: счёт зачисления для доходов, счёт списания для остальных.
String getPaymentCurrency(
  Payment payment,
  List<Account> accounts, {
  String? fallback,
}) {
  final accountId =
      payment.isIncome ? payment.toAccountId : payment.fromAccountId;
  return getAccountCurrency(accountId, accounts, fallback: fallback);
}
