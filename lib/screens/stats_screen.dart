import 'package:flutter/material.dart';
import '../models.dart';
import '../utils/money.dart';

class StatsScreen extends StatefulWidget {
  final List<Transaction> transactions;
  final List<Account> accounts;
  final String currency;

  const StatsScreen({
    super.key,
    required this.transactions,
    required this.accounts,
    required this.currency,
  });

  @override
  _StatsScreenState createState() => _StatsScreenState();
}

class _StatsScreenState extends State<StatsScreen> {
  String _filterType = 'month'; // month, lastMonth, year, all, custom
  DateTime? _customStart;
  DateTime? _customEnd;

  final Set<String> _expandedExpenses = {};
  final Set<String> _expandedIncomes = {};

  @override
  Widget build(BuildContext context) {
    final currency = widget.currency;
    final filtered = _getFilteredTransactions();

    final incomeTotals = <String, double>{};
    final expenseTotals = <String, double>{};

    for (var t in filtered) {
      if (t.isTransfer) continue;
      final code = getTransactionCurrency(t, widget.accounts,
          fallback: currency);
      addToCurrencyTotals(
          t.isIncome ? incomeTotals : expenseTotals, code, t.amount);
    }

    // Группировка расходов: категория -> подкатегория -> суммы по валютам
    final expenseGroups = <String, Map<String, Map<String, double>>>{};
    for (var t in filtered.where((t) => !t.isIncome && !t.isTransfer)) {
      final cat = t.category;
      final sub = (t.subCategory == null || t.subCategory!.isEmpty)
          ? 'Без подкатегории'
          : t.subCategory!;
      final code = getTransactionCurrency(t, widget.accounts,
          fallback: currency);
      expenseGroups.putIfAbsent(cat, () => {});
      final subTotals = expenseGroups[cat]!.putIfAbsent(sub, () => {});
      addToCurrencyTotals(subTotals, code, t.amount);
    }

    // Группировка доходов
    final incomeGroups = <String, Map<String, Map<String, double>>>{};
    for (var t in filtered.where((t) => t.isIncome && !t.isTransfer)) {
      final cat = t.category;
      final sub = (t.subCategory == null || t.subCategory!.isEmpty)
          ? 'Без подкатегории'
          : t.subCategory!;
      final code = getTransactionCurrency(t, widget.accounts,
          fallback: currency);
      incomeGroups.putIfAbsent(cat, () => {});
      final subTotals = incomeGroups[cat]!.putIfAbsent(sub, () => {});
      addToCurrencyTotals(subTotals, code, t.amount);
    }

    // Сортируем категории по сумме (убывание)
    final sortedExpenses = _sortCategories(expenseGroups);
    final sortedIncomes = _sortCategories(incomeGroups);

    final colors = [
      Colors.red, Colors.orange, Colors.blue, Colors.green,
      Colors.purple, Colors.pink, Colors.teal, Colors.indigo,
    ];

    // Обычные счета и кредитки
    final regularAccounts = widget.accounts.where((a) => a.type != 'credit').toList();
    final creditAccounts = widget.accounts.where((a) => a.type == 'credit').toList();

    return Scaffold(
      appBar: AppBar(title: const Text('Статистика')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // ==== Фильтр по дате ====
          _buildFilterBar(),
          const SizedBox(height: 16),

          // ==== Доходы / Расходы ====
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  Column(
                    children: [
                      const Icon(Icons.arrow_downward, color: Colors.green),
                      const Text('Доходы'),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                            formatCurrencyTotals(incomeTotals,
                                fallbackCurrency: currency),
                            style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                                color: Colors.green)),
                      ),
                    ],
                  ),
                  Column(
                    children: [
                      const Icon(Icons.arrow_upward, color: Colors.red),
                      const Text('Расходы'),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                            formatCurrencyTotals(expenseTotals,
                                fallbackCurrency: currency),
                            style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                                color: Colors.red)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          // ==== Расходы по категориям ====
          if (sortedExpenses.isNotEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Расходы по категориям',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 12),
                    for (int i = 0; i < sortedExpenses.length; i++)
                      _buildCategoryTile(
                        category: sortedExpenses[i].key,
                        subcategories: sortedExpenses[i].value,
                        color: colors[i % colors.length],
                        currency: currency,
                        expandedSet: _expandedExpenses,
                      ),
                  ],
                ),
              ),
            ),

          const SizedBox(height: 16),

          // ==== Доходы по категориям ====
          if (sortedIncomes.isNotEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Доходы по категориям',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 12),
                    for (int i = 0; i < sortedIncomes.length; i++)
                      _buildCategoryTile(
                        category: sortedIncomes[i].key,
                        subcategories: sortedIncomes[i].value,
                        color: colors[i % colors.length],
                        currency: currency,
                        expandedSet: _expandedIncomes,
                      ),
                  ],
                ),
              ),
            ),

          const SizedBox(height: 16),

          // ==== Обычные счета ====
          if (regularAccounts.isNotEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Счета', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    for (var account in regularAccounts)
                      ListTile(
                        leading: Icon(_getAccountIcon(account.icon)),
                        title: Text(account.name),
                        trailing: Text(
                          formatMoney(account.balance, account.currency),
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: account.balance >= 0 ? Colors.green : Colors.red,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),

          const SizedBox(height: 16),

          // ==== Кредитные карты ====
          if (creditAccounts.isNotEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Кредитные карты',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    for (var account in creditAccounts)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(account.name,
                                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                                Text(formatMoney(account.balance, account.currency),
                                    style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        color: account.balance >= 0 ? Colors.green : Colors.red)),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text('Долг:',
                                    style: TextStyle(fontSize: 12, color: Colors.grey)),
                                Text(
                                    formatMoney(
                                        account.creditLimit - account.balance,
                                        account.currency),
                                    style: const TextStyle(fontSize: 12, color: Colors.red)),
                              ],
                            ),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text('Лимит:',
                                    style: TextStyle(fontSize: 12, color: Colors.grey)),
                                Text(
                                    formatMoney(
                                        account.creditLimit, account.currency),
                                    style: TextStyle(fontSize: 12, color: Colors.grey.shade700)),
                              ],
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),

          const SizedBox(height: 16),
        ],
      ),
    );
  }

  // ============================================================
  // ФИЛЬТР ПО ДАТЕ
  // ============================================================

  Widget _buildFilterBar() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: _filterType,
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    ),
                    items: const [
                      DropdownMenuItem(value: 'month', child: Text('Этот месяц')),
                      DropdownMenuItem(value: 'lastMonth', child: Text('Прошлый месяц')),
                      DropdownMenuItem(value: 'year', child: Text('Этот год')),
                      DropdownMenuItem(value: 'all', child: Text('Всё время')),
                      DropdownMenuItem(value: 'custom', child: Text('Свой период')),
                    ],
                    onChanged: (value) {
                      setState(() {
                        _filterType = value!;
                        if (_filterType == 'custom') {
                          _selectCustomPeriod();
                        }
                      });
                    },
                  ),
                ),
              ],
            ),
            if (_filterType == 'custom' && _customStart != null && _customEnd != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  children: [
                    const Icon(Icons.calendar_today, size: 16, color: Colors.grey),
                    const SizedBox(width: 4),
                    Text(
                      '${_customStart!.day}.${_customStart!.month}.${_customStart!.year} — '
                      '${_customEnd!.day}.${_customEnd!.month}.${_customEnd!.year}',
                      style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: _selectCustomPeriod,
                      child: const Text('Изменить'),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _selectCustomPeriod() async {
    final result = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(2030),
      initialDateRange: _customStart != null && _customEnd != null
          ? DateTimeRange(start: _customStart!, end: _customEnd!)
          : null,
    );
    if (result != null) {
      setState(() {
        _customStart = result.start;
        _customEnd = result.end;
      });
    }
  }

  List<Transaction> _getFilteredTransactions() {
    final now = DateTime.now();
    DateTime? start;
    DateTime? end;

    switch (_filterType) {
      case 'month':
        start = DateTime(now.year, now.month, 1);
        end = DateTime(now.year, now.month + 1, 0, 23, 59, 59);
        break;
      case 'lastMonth':
        start = DateTime(now.year, now.month - 1, 1);
        end = DateTime(now.year, now.month, 0, 23, 59, 59);
        break;
      case 'year':
        start = DateTime(now.year, 1, 1);
        end = DateTime(now.year, 12, 31, 23, 59, 59);
        break;
      case 'custom':
        start = _customStart;
        end = _customEnd != null
            ? DateTime(_customEnd!.year, _customEnd!.month, _customEnd!.day, 23, 59, 59)
            : null;
        break;
      case 'all':
      default:
        return widget.transactions;
    }

    return widget.transactions.where((t) {
      if (start != null && t.date.isBefore(start)) return false;
      if (end != null && t.date.isAfter(end)) return false;
      return true;
    }).toList();
  }

  // ============================================================
  // СОРТИРОВКА КАТЕГОРИЙ
  // ============================================================

  List<MapEntry<String, Map<String, Map<String, double>>>> _sortCategories(
      Map<String, Map<String, Map<String, double>>> groups) {
    final list = groups.entries.toList();
    list.sort((a, b) {
      final sumA = _sumCurrencies(_mergeSubTotals(a.value));
      final sumB = _sumCurrencies(_mergeSubTotals(b.value));
      return sumB.compareTo(sumA);
    });
    return list;
  }

  /// Складывает суммы по валютам из всех подкатегорий категории.
  Map<String, double> _mergeSubTotals(Map<String, Map<String, double>> subTotals) {
    final merged = <String, double>{};
    for (final totals in subTotals.values) {
      mergeCurrencyTotals(merged, totals);
    }
    return merged;
  }

  /// Общая сумма по всем валютам (только для сортировки).
  double _sumCurrencies(Map<String, double> totals) =>
      totals.values.fold<double>(0, (sum, value) => sum + value);

  // ============================================================
  // КАРТОЧКА КАТЕГОРИИ
  // ============================================================

  Widget _buildCategoryTile({
    required String category,
    required Map<String, Map<String, double>> subcategories,
    required Color color,
    required String currency,
    required Set<String> expandedSet,
  }) {
    final totalByCurrency = _mergeSubTotals(subcategories);
    final isExpanded = expandedSet.contains(category);

    // Сортируем подкатегории по убыванию (по сумме всех валют)
    final sortedSubs = subcategories.entries.toList()
      ..sort((a, b) =>
          _sumCurrencies(b.value).compareTo(_sumCurrencies(a.value)));

    final maxSub =
        sortedSubs.isNotEmpty ? _sumCurrencies(sortedSubs.first.value) : 1.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: () {
            setState(() {
              if (isExpanded) {
                expandedSet.remove(category);
              } else {
                expandedSet.add(category);
              }
            });
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                Icon(
                  isExpanded ? Icons.expand_more : Icons.chevron_right,
                  size: 20,
                  color: Colors.grey.shade600,
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    category,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                ),
                Text(
                  formatCurrencyTotals(totalByCurrency,
                      fallbackCurrency: currency),
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: color),
                ),
              ],
            ),
          ),
        ),
        if (isExpanded)
          Padding(
            padding: const EdgeInsets.only(left: 24, bottom: 8),
            child: Column(
              children: [
                for (var sub in sortedSubs)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(sub.key, style: const TextStyle(fontSize: 13)),
                            Text(
                              formatCurrencyTotals(sub.value,
                                  fallbackCurrency: currency),
                              style: TextStyle(fontSize: 13, color: Colors.grey.shade700),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Stack(
                          children: [
                            Container(
                              height: 8,
                              decoration: BoxDecoration(
                                color: Colors.grey.shade200,
                                borderRadius: BorderRadius.circular(4),
                              ),
                            ),
                            FractionallySizedBox(
                              widthFactor: maxSub > 0
                                  ? _sumCurrencies(sub.value) / maxSub
                                  : 0,
                              child: Container(
                                height: 8,
                                decoration: BoxDecoration(
                                  color: color.withValues(alpha: 0.7),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        const Divider(height: 1),
      ],
    );
  }

  // ============================================================
  // ИКОНКА СЧЁТА
  // ============================================================

  IconData _getAccountIcon(String iconName) {
    switch (iconName) {
      case 'cash':
        return Icons.money;
      case 'card':
        return Icons.credit_card;
      case 'bank':
        return Icons.account_balance;
      case 'piggy':
        return Icons.savings;
      case 'wallet':
      default:
        return Icons.account_balance_wallet;
    }
  }
}