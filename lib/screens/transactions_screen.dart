import 'package:flutter/material.dart';
import '../models.dart';
import '../services/storage_service.dart';
import '../utils/money.dart';

class TransactionsScreen extends StatefulWidget {
  final List<Transaction> transactions;
  final List<Account> accounts;
  final List<Category> expenseCategories;
  final List<Category> incomeCategories;
  final List<SubCategory> expenseSubCategories;
  final List<SubCategory> incomeSubCategories;
  final String currency;
  final StorageService storageService;
  final Function(Transaction) onAddTransaction;
  final Function(Transaction, Transaction) onUpdateTransaction;
  final Function(Transaction) onDeleteTransaction;
  final Function(Category) onAddIncomeCategory;
  final Function(Category) onAddExpenseCategory;
  final VoidCallback onAddIncome;
  final VoidCallback onAddExpense;
  final VoidCallback onAddTransfer;
  final VoidCallback onScanReceipt;

  /// Выбор и разбор QR кассового чека (реализация из HomeScreen).
  final Future<ReceiptData?> Function(BuildContext) onPickReceiptQr;

  /// Реквизиты чека одной строкой (реализация из HomeScreen).
  final String Function(ReceiptData) receiptRequisitesText;

  const TransactionsScreen({
    super.key,
    required this.transactions,
    required this.accounts,
    required this.expenseCategories,
    required this.incomeCategories,
    required this.expenseSubCategories,
    required this.incomeSubCategories,
    required this.currency,
    required this.storageService,
    required this.onAddTransaction,
    required this.onUpdateTransaction,
    required this.onDeleteTransaction,
    required this.onAddIncomeCategory,
    required this.onAddExpenseCategory,
    required this.onAddIncome,
    required this.onAddExpense,
    required this.onAddTransfer,
    required this.onScanReceipt,
    required this.onPickReceiptQr,
    required this.receiptRequisitesText,
  });

  @override
  _TransactionsScreenState createState() => _TransactionsScreenState();
}

class _TransactionsScreenState extends State<TransactionsScreen> {
  String _filterType = 'all';
  String _filterCategory = 'all';
  String _filterAccount = 'all'; // ⭐ ДОБАВЛЕНО: фильтр по счетам
  DateTime? _filterDateStart;
  DateTime? _filterDateEnd;

  // ⭐ ДОБАВЛЕНО: вычисление сумм (с разбивкой по валютам)
  Map<String, double> get _incomeTotals {
    final totals = <String, double>{};
    for (final t in _filteredTransactions) {
      if (t.isIncome && !t.isTransfer) {
        addToCurrencyTotals(
            totals, getTransactionCurrency(t, widget.accounts), t.amount);
      }
    }
    return totals;
  }

  Map<String, double> get _expenseTotals {
    final totals = <String, double>{};
    for (final t in _filteredTransactions) {
      if (!t.isIncome && !t.isTransfer) {
        addToCurrencyTotals(
            totals, getTransactionCurrency(t, widget.accounts), t.amount);
      }
    }
    return totals;
  }

  Map<String, double> get _transferTotals {
    final totals = <String, double>{};
    for (final t in _filteredTransactions) {
      if (t.isTransfer) {
        addToCurrencyTotals(
            totals, getTransactionCurrency(t, widget.accounts), t.amount);
      }
    }
    return totals;
  }

  /// Сумма операции с учётом валюты (для перевода — обе валюты).
  String _formatTransactionAmount(Transaction transaction) {
    final fromCurrency = getTransactionCurrency(transaction, widget.accounts);
    if (transaction.isTransfer &&
        transaction.toAccountId != null &&
        normalizeCurrency(fromCurrency) !=
            getAccountCurrency(transaction.toAccountId!, widget.accounts)) {
      final toCurrency =
          getAccountCurrency(transaction.toAccountId!, widget.accounts);
      return '${formatMoney(transaction.amount, fromCurrency)}'
          ' → ${formatMoney(transaction.effectiveToAmount, toCurrency)}';
    }
    return formatMoney(transaction.amount, fromCurrency);
  }

  List<Transaction> get _filteredTransactions {
    var list = widget.transactions.toList();

    // Фильтр по типу
    if (_filterType != 'all') {
      list = list.where((t) {
        if (_filterType == 'income') return t.isIncome && !t.isTransfer;
        if (_filterType == 'expense') return !t.isIncome && !t.isTransfer;
        if (_filterType == 'transfer') return t.isTransfer;
        return true;
      }).toList();
    }

    // Фильтр по категории
    if (_filterCategory != 'all') {
      list = list.where((t) => t.category == _filterCategory).toList();
    }

    // ⭐ ДОБАВЛЕНО: фильтр по счету
    if (_filterAccount != 'all') {
      list = list
          .where((t) =>
              t.accountId == _filterAccount || t.toAccountId == _filterAccount)
          .toList();
    }

    // Фильтр по дате
    if (_filterDateStart != null) {
      list = list
          .where((t) => t.date
              .isAfter(_filterDateStart!.subtract(const Duration(days: 1))))
          .toList();
    }

    if (_filterDateEnd != null) {
      list = list
          .where((t) =>
              t.date.isBefore(_filterDateEnd!.add(const Duration(days: 1))))
          .toList();
    }

    return list;
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        // ⭐ ДОБАВЛЕНО: блок с суммами
        _buildSummaryCards(),
        _buildFilterBar(),
        Expanded(
          child: _filteredTransactions.isEmpty
              ? const Center(
                  child: Text('Нет операций'),
                )
              : ListView.builder(
                  itemCount: _filteredTransactions.length,
                  itemBuilder: (context, index) {
                    return _buildTransactionCard(_filteredTransactions[index]);
                  },
                ),
        ),
      ],
    );
  }

  // ⭐ ДОБАВЛЕНО: карточки с суммами
  Widget _buildSummaryCards() {
    return Container(
      padding: const EdgeInsets.all(8),
      child: Row(
        children: [
          Expanded(
            child: Card(
              color: Colors.green.shade50,
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Column(
                  children: [
                    const Text('Доходы',
                        style: TextStyle(
                            color: Colors.green, fontWeight: FontWeight.bold)),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        '+${formatCurrencyTotals(_incomeTotals, fallbackCurrency: widget.currency)}',
                        style: const TextStyle(
                            color: Colors.green,
                            fontWeight: FontWeight.bold,
                            fontSize: 16),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Expanded(
            child: Card(
              color: Colors.red.shade50,
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Column(
                  children: [
                    const Text('Расходы',
                        style: TextStyle(
                            color: Colors.red, fontWeight: FontWeight.bold)),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        '-${formatCurrencyTotals(_expenseTotals, fallbackCurrency: widget.currency)}',
                        style: const TextStyle(
                            color: Colors.red,
                            fontWeight: FontWeight.bold,
                            fontSize: 16),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_transferTotals.values.any((value) => value != 0))
            Expanded(
              child: Card(
                color: Colors.blue.shade50,
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Column(
                    children: [
                      const Text('Переводы',
                          style: TextStyle(
                              color: Colors.blue, fontWeight: FontWeight.bold)),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          formatCurrencyTotals(_transferTotals,
                              fallbackCurrency: widget.currency),
                          style: const TextStyle(
                              color: Colors.blue,
                              fontWeight: FontWeight.bold,
                              fontSize: 16),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildFilterBar() {
    return Container(
      padding: const EdgeInsets.all(8),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField(
                  initialValue: _filterType,
                  decoration: InputDecoration(
                    filled: true,
                    fillColor: Theme.of(context).brightness == Brightness.dark
                        ? const Color(0xFF2A2A2A)
                        : Colors.white,
                    border: const OutlineInputBorder(),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  items: const [
                    DropdownMenuItem(value: 'all', child: Text('Все')),
                    DropdownMenuItem(value: 'income', child: Text('Доходы')),
                    DropdownMenuItem(value: 'expense', child: Text('Расходы')),
                    DropdownMenuItem(
                        value: 'transfer', child: Text('Переводы')),
                  ],
                  onChanged: (value) {
                    setState(() {
                      _filterType = value!;
                    });
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: DropdownButtonFormField(
                  initialValue: _filterCategory,
                  decoration: InputDecoration(
                    filled: true,
                    fillColor: Theme.of(context).brightness == Brightness.dark
                        ? const Color(0xFF2A2A2A)
                        : Colors.white,
                    border: const OutlineInputBorder(),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  items: [
                    const DropdownMenuItem(
                        value: 'all', child: Text('Все категории')),
                    ...widget.expenseCategories.map((c) =>
                        DropdownMenuItem(value: c.name, child: Text(c.name))),
                    ...widget.incomeCategories.map((c) =>
                        DropdownMenuItem(value: c.name, child: Text(c.name))),
                  ],
                  onChanged: (value) {
                    setState(() {
                      _filterCategory = value!;
                    });
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          // ⭐ ДОБАВЛЕНО: фильтр по счетам
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField(
                  initialValue: _filterAccount,
                  decoration: InputDecoration(
                    filled: true,
                    fillColor: Theme.of(context).brightness == Brightness.dark
                        ? const Color(0xFF2A2A2A)
                        : Colors.white,
                    border: const OutlineInputBorder(),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  items: [
                    const DropdownMenuItem(
                        value: 'all', child: Text('Все счета')),
                    ...widget.accounts.map((a) =>
                        DropdownMenuItem(value: a.id, child: Text(a.name))),
                  ],
                  onChanged: (value) {
                    setState(() {
                      _filterAccount = value!;
                    });
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Row(
                  children: [
                    Expanded(
                      child: InkWell(
                        onTap: () => _selectDateRange(),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              vertical: 12, horizontal: 8),
                          decoration: BoxDecoration(
                            color:
                                Theme.of(context).brightness == Brightness.dark
                                    ? const Color(0xFF2A2A2A)
                                    : Colors.white,
                            border: Border.all(color: Colors.grey.shade400),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.calendar_today, size: 16),
                              const SizedBox(width: 4),
                              Expanded(
                                child: Text(
                                  _filterDateStart != null &&
                                          _filterDateEnd != null
                                      ? '${_filterDateStart!.day}.${_filterDateStart!.month} - ${_filterDateEnd!.day}.${_filterDateEnd!.month}'
                                      : 'Дата',
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (_filterDateStart != null || _filterDateEnd != null)
                      IconButton(
                        icon: const Icon(Icons.close, size: 16),
                        onPressed: () {
                          setState(() {
                            _filterDateStart = null;
                            _filterDateEnd = null;
                          });
                        },
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          // ⭐ 4 кнопки быстрых действий
          Row(
            children: [
              Expanded(
                child: _buildActionButton(
                  icon: Icons.document_scanner,
                  label: 'Скан',
                  color: Colors.purple.shade600,
                  onTap: _onScanReceipt,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildActionButton(
                  icon: Icons.swap_horiz,
                  label: 'Перевод',
                  color: Colors.blue,
                  onTap: _onAddTransfer,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildActionButton(
                  icon: Icons.arrow_downward,
                  label: 'Доход',
                  color: Colors.green,
                  onTap: _onAddIncome,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildActionButton(
                  icon: Icons.arrow_upward,
                  label: 'Расход',
                  color: Colors.red,
                  onTap: _onAddExpense,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildActionButton({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF2A2A2A) : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: color.withValues(alpha: isDark ? 0.5 : 0.3),
          ),
        ),
        child: Column(
          children: [
            Icon(icon, color: isDark ? Colors.white : color, size: 24),
            const SizedBox(height: 4),
            Text(label,
                style: TextStyle(
                    color: isDark ? Colors.white : color,
                    fontSize: 13,
                    fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }

  void _onScanReceipt() => widget.onScanReceipt();
  void _onAddTransfer() => widget.onAddTransfer();
  void _onAddIncome() => widget.onAddIncome();
  void _onAddExpense() => widget.onAddExpense();

  // ⭐ ДОБАВЛЕНО: выбор даты
  Future<void> _selectDateRange() async {
    final result = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(2030),
      initialDateRange: _filterDateStart != null && _filterDateEnd != null
          ? DateTimeRange(
              start: _filterDateStart!,
              end: _filterDateEnd!,
            )
          : null,
    );

    if (result != null) {
      setState(() {
        _filterDateStart = result.start;
        _filterDateEnd = result.end;
      });
    }
  }

  Widget _buildTransactionCard(Transaction transaction) {
    // ignore: unused_local_variable
    final account = widget.accounts.firstWhere(
      (a) => a.id == transaction.accountId,
      orElse: () =>
          Account(id: '', name: 'Неизвестно', type: 'cash', balance: 0),
    );

    Color color;
    // ignore: unused_local_variable
    IconData icon;
    String sign;
    // ignore: unused_local_variable
    String typeText;

    if (transaction.isTransfer) {
      color = Colors.blue;
      icon = Icons.swap_horiz;
      sign = '';
      typeText = 'Перевод';
    } else if (transaction.isIncome) {
      color = Colors.green;
      icon = Icons.arrow_downward;
      sign = '+';
      typeText = 'Доход';
    } else {
      color = Colors.red;
      icon = Icons.arrow_upward;
      sign = '-';
      typeText = 'Расход';
    }

    // ⭐ ИСПОЛЬЗУЕМ Dismissible ДЛЯ СВАЙПА
    return Dismissible(
      key: Key(transaction.id),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        decoration: BoxDecoration(
          color: Colors.red,
          borderRadius: BorderRadius.circular(8),
        ),
        child: const Icon(Icons.delete, color: Colors.white, size: 30),
      ),
      onDismissed: (direction) {
        _showDeleteDialog(transaction);
      },
      child: Card(
        margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: ListTile(
          leading: _buildTransactionLeading(transaction),
          title: Row(
            children: [
              Expanded(
                child: Text(
                  transaction.category,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
              Flexible(
                child: Text(
                  '$sign${_formatTransactionAmount(transaction)}',
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: color,
                  ),
                ),
              ),
            ],
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (transaction.subCategory != null)
                Text(
                  transaction.subCategory!,
                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                ),
              if (transaction.note.isNotEmpty)
                Text(
                  transaction.note,
                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                ),
              Text(
                '${transaction.date.day}.${transaction.date.month}.${transaction.date.year}',
                style: const TextStyle(fontSize: 12, color: Colors.grey),
              ),
            ],
          ),
          onTap: () => _showActionDialog(transaction),
          trailing: transaction.receipt == null
              ? null
              : IconButton(
                  icon: const Icon(Icons.receipt_long, color: Colors.teal),
                  tooltip: 'Чек',
                  onPressed: () => _showReceiptSheet(
                    transaction.receipt!,
                    getTransactionCurrency(transaction, widget.accounts),
                  ),
                ),
          // ⭐ УБРАЛИ КНОПКУ КОРЗИНЫ
        ),
      ),
    );
  }

  Widget _buildAccountIcon(String accountId, {double size = 40}) {
    final account = widget.accounts.firstWhere(
      (a) => a.id == accountId,
      orElse: () => Account(id: '', name: '?', type: 'cash', balance: 0),
    );

    if (account.iconPath != null && account.iconPath!.isNotEmpty) {
      return Container(
        width: size,
        height: size,
        padding: EdgeInsets.all(size * 0.13),
        decoration: BoxDecoration(
          color: Colors.grey.shade100,
          borderRadius: BorderRadius.circular(size * 0.2),
        ),
        child: Image.asset(account.iconPath!, fit: BoxFit.contain),
      );
    }

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Colors.grey.shade100,
        borderRadius: BorderRadius.circular(size * 0.2),
      ),
      child: Icon(
        _getAccountIcon(account.icon),
        color: Colors.grey.shade700,
        size: size * 0.6,
      ),
    );
  }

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
      case 'phone':
        return Icons.phone_android;
      case 'home':
        return Icons.home;
      case 'car':
        return Icons.directions_car;
      case 'food':
        return Icons.restaurant;
      case 'shopping':
        return Icons.shopping_cart;
      case 'travel':
        return Icons.flight;
      case 'health':
        return Icons.local_hospital;
      case 'wallet':
      default:
        return Icons.account_balance_wallet;
    }
  }

  void _showActionDialog(Transaction transaction) {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (context) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  'Выберите действие',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.edit, color: Colors.blue),
                title: const Text('Редактировать'),
                onTap: () {
                  Navigator.pop(context);
                  _showEditDialog(transaction);
                },
              ),
              ListTile(
                leading: const Icon(Icons.copy, color: Colors.orange),
                title: const Text('Дублировать'),
                subtitle: const Text('Создать копию операции'),
                onTap: () {
                  Navigator.pop(context);
                  _duplicateTransaction(transaction);
                },
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }

  void _duplicateTransaction(Transaction original) {
    final duplicated = Transaction(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      amount: original.amount,
      category: original.category,
      subCategory: original.subCategory,
      isIncome: original.isIncome,
      note: original.note,
      date: DateTime.now(),
      accountId: original.accountId,
      toAccountId: original.toAccountId,
      currency: original.currency,
      toAmount: original.toAmount,
    );

    _showEditDialog(duplicated, isDuplicate: true);
  }

  double _parseAmount(String input) {
    final parts = input.split('+');
    double sum = 0;
    for (var part in parts) {
      sum += double.tryParse(part.trim().replaceAll(',', '.')) ?? 0;
    }
    return sum;
  }

  void _showEditDialog(Transaction transaction, {bool isDuplicate = false}) {
    if (widget.accounts.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Нет доступных счетов')),
      );
      return;
    }

    final amountController =
        TextEditingController(text: transaction.amount.toString());
    final noteController = TextEditingController(text: transaction.note);

    String selectedAccountId =
        widget.accounts.any((a) => a.id == transaction.accountId)
            ? transaction.accountId
            : widget.accounts.first.id;
    String? selectedCategory = transaction.category;
    String? selectedSubCategory = transaction.subCategory;
    String? toAccountId = transaction.toAccountId;
    bool isIncome = transaction.isIncome;
    DateTime selectedDate = transaction.date;

    // Прикреплённый чек и признак его удаления при сохранении.
    ReceiptData? editedReceipt = transaction.receipt;
    bool clearReceipt = false;
    bool receiptBusy = false;
    // Исходное имя продавца из чека (для запоминания автозамены).
    String rawReceiptStore = transaction.receipt?.storeName?.trim() ?? '';

    final categoriesList =
        isIncome ? widget.incomeCategories : widget.expenseCategories;
    final categoryNames = categoriesList.map((c) => c.name).toSet().toList();
    if (!categoryNames.contains(selectedCategory)) {
      categoryNames.insert(0, selectedCategory);
    }

    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setState) {
            final availableSubs = (isIncome
                    ? widget.incomeSubCategories
                    : widget.expenseSubCategories)
                .where((s) => s.parentName == selectedCategory)
                .map((s) => s.name)
                .toSet()
                .toList();
            if (selectedSubCategory != null &&
                !availableSubs.contains(selectedSubCategory)) {
              selectedSubCategory = null;
            }

            Future<void> attachReceipt() async {
              if (receiptBusy) return;
              setState(() => receiptBusy = true);
              ReceiptData? data;
              try {
                data = await widget.onPickReceiptQr(context);
              } finally {
                if (context.mounted) setState(() => receiptBusy = false);
              }
              if (data == null || !context.mounted) return;
              final receiptData = data;
              final rawStore = receiptData.storeName?.trim() ?? '';
              setState(() {
                editedReceipt = receiptData;
                clearReceipt = false;
                rawReceiptStore = rawStore;
                if (rawStore.isNotEmpty && noteController.text.trim().isEmpty) {
                  noteController.text =
                      widget.storageService.resolveMerchantAlias(rawStore);
                }
              });
            }

            return AlertDialog(
              title: Text(isDuplicate
                  ? 'Дублировать операцию'
                  : 'Редактировать операцию'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: amountController,
                      keyboardType: TextInputType.text,
                      decoration: InputDecoration(
                        labelText: 'Сумма (можно 100+50)',
                        prefixText:
                            '${currencySymbol(getAccountCurrency(selectedAccountId, widget.accounts))} ',
                        border: const OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: selectedCategory,
                      decoration: const InputDecoration(labelText: 'Категория'),
                      items: categoryNames
                          .map((name) =>
                              DropdownMenuItem(value: name, child: Text(name)))
                          .toList(),
                      onChanged: (value) {
                        setState(() {
                          selectedCategory = value;
                          selectedSubCategory = null;
                        });
                      },
                    ),
                    if (selectedCategory != null &&
                        availableSubs.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        initialValue: selectedSubCategory,
                        decoration: const InputDecoration(
                          labelText: 'Подкатегория',
                          border: OutlineInputBorder(),
                        ),
                        items: availableSubs
                            .map((name) => DropdownMenuItem(
                                  value: name,
                                  child: Text(name),
                                ))
                            .toList(),
                        onChanged: (value) =>
                            setState(() => selectedSubCategory = value),
                      ),
                    ],
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: selectedAccountId,
                      decoration: const InputDecoration(labelText: 'Счёт'),
                      items: widget.accounts
                          .map((a) => DropdownMenuItem(
                              value: a.id, child: Text(a.name)))
                          .toList(),
                      onChanged: (value) =>
                          setState(() => selectedAccountId = value!),
                    ),
                    const SizedBox(height: 12),
                    ListTile(
                      title: Text(
                          'Дата: ${selectedDate.day}.${selectedDate.month}.${selectedDate.year}'),
                      leading: const Icon(Icons.calendar_today),
                      onTap: () async {
                        final date = await showDatePicker(
                          context: context,
                          initialDate: selectedDate,
                          firstDate: DateTime(2020),
                          lastDate: DateTime(2030),
                        );
                        if (date != null) setState(() => selectedDate = date);
                      },
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: noteController,
                      decoration: const InputDecoration(
                        labelText: 'Заметка',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (editedReceipt == null)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: OutlinedButton.icon(
                          onPressed: receiptBusy ? null : attachReceipt,
                          icon: receiptBusy
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.receipt_long, size: 18),
                          label: Text(receiptBusy
                              ? 'Загрузка чека…'
                              : 'Прикрепить чек (QR)'),
                        ),
                      )
                    else
                      Container(
                        padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
                        decoration: BoxDecoration(
                          color: Colors.grey.shade100,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.grey.shade300),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.receipt,
                                size: 20, color: Colors.teal),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    (editedReceipt!.storeName ?? '')
                                            .trim()
                                            .isNotEmpty
                                        ? editedReceipt!.storeName!.trim()
                                        : 'Чек ФНС',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  Text(
                                    editedReceipt!.hasItems
                                        ? 'Позиций: ${editedReceipt!.items.length}'
                                        : widget.receiptRequisitesText(
                                            editedReceipt!),
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: Colors.grey.shade700,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (receiptBusy)
                              const Padding(
                                padding: EdgeInsets.symmetric(horizontal: 8),
                                child: SizedBox(
                                  width: 16,
                                  height: 16,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2),
                                ),
                              )
                            else
                              TextButton(
                                onPressed: attachReceipt,
                                style: TextButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8),
                                  minimumSize: Size.zero,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                child: const Text('Заменить'),
                              ),
                            IconButton(
                              icon: const Icon(Icons.close, size: 18),
                              tooltip: 'Открепить',
                              onPressed: receiptBusy
                                  ? null
                                  : () => setState(() {
                                        editedReceipt = null;
                                        clearReceipt = true;
                                      }),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Отмена'),
                ),
                ElevatedButton(
                  onPressed: () async {
                    final amount = _parseAmount(amountController.text);
                    if (amount <= 0 || selectedCategory == null) return;
                    final finalNote = noteController.text.trim();
                    // Запоминаем автозамену продавца, если пользователь
                    // изменил название из чека на своё.
                    if (rawReceiptStore.isNotEmpty &&
                        finalNote.isNotEmpty &&
                        finalNote.toLowerCase() !=
                            rawReceiptStore.toLowerCase()) {
                      await widget.storageService
                          .saveMerchantAlias(rawReceiptStore, finalNote);
                      if (!context.mounted) return;
                    }

                    final fromCurrency =
                        getAccountCurrency(selectedAccountId, widget.accounts);
                    final toCurrency = toAccountId == null
                        ? fromCurrency
                        : getAccountCurrency(toAccountId, widget.accounts);

                    final updatedTransaction = transaction.copyWith(
                      amount: amount,
                      category: selectedCategory!,
                      subCategory: selectedSubCategory,
                      note: finalNote,
                      date: selectedDate,
                      accountId: selectedAccountId,
                      toAccountId: toAccountId,
                      currency: fromCurrency,
                      clearToAmount: normalizeCurrency(fromCurrency) ==
                          normalizeCurrency(toCurrency),
                      receipt: editedReceipt,
                      clearReceipt: clearReceipt,
                    );

                    if (isDuplicate) {
                      widget.onAddTransaction(updatedTransaction);
                    } else {
                      widget.onUpdateTransaction(
                          transaction, updatedTransaction);
                    }

                    Navigator.pop(context);
                  },
                  child: Text(isDuplicate ? 'Дублировать' : 'Сохранить'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showDeleteDialog(Transaction transaction) {
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Удалить операцию?'),
          content: Text(
              '${transaction.category} - ${formatMoney(transaction.amount, getTransactionCurrency(transaction, widget.accounts))}'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Отмена'),
            ),
            ElevatedButton(
              onPressed: () {
                widget.onDeleteTransaction(transaction);
                Navigator.pop(context);
              },
              style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
              child:
                  const Text('Удалить', style: TextStyle(color: Colors.white)),
            ),
          ],
        );
      },
    );
  }

  /// Модалка с содержимым кассового чека.
  void _showReceiptSheet(ReceiptData receipt, String currency) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (context) {
        final items = receipt.items;
        final total = receipt.total;
        const bold = TextStyle(
          fontWeight: FontWeight.bold,
          fontFamily: 'monospace',
        );
        final header = TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.bold,
          color: Colors.grey.shade700,
        );
        const cell = TextStyle(fontSize: 13, fontFamily: 'monospace');

        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.85,
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Center(
                    child: Text(
                      'КАССОВЫЙ ЧЕК',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        letterSpacing: 2,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  if ((receipt.storeName ?? '').trim().isNotEmpty)
                    Center(
                      child: Text(
                        receipt.storeName!.trim(),
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  if (receipt.dateTime != null)
                    Center(
                      child: Text(
                        _formatReceiptDateTime(receipt.dateTime!),
                        style: TextStyle(
                            fontSize: 12, color: Colors.grey.shade700),
                      ),
                    ),
                  const Divider(height: 24),
                  if (items.isEmpty) ...[
                    const Text(
                      'Список товаров недоступен',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Чтобы загружать позиции чека, задайте токен API '
                      'проверки чеков в Настройках (proverkacheka.com). '
                      'Сейчас сохранены сумма и реквизиты из QR.',
                      style:
                          TextStyle(fontSize: 12, color: Colors.grey.shade700),
                    ),
                  ] else ...[
                    Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: Text('Название', style: header),
                        ),
                        Expanded(
                          flex: 2,
                          child: Text('Цена × Кол-во',
                              textAlign: TextAlign.right, style: header),
                        ),
                        Expanded(
                          flex: 2,
                          child: Text('Сумма',
                              textAlign: TextAlign.right, style: header),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    for (final item in items)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              flex: 3,
                              child: Text(item.name, style: cell),
                            ),
                            Expanded(
                              flex: 2,
                              child: Text(
                                '${_receiptNumber(item.price)} × '
                                '${_receiptNumber(item.quantity)}',
                                textAlign: TextAlign.right,
                                style: cell,
                              ),
                            ),
                            Expanded(
                              flex: 2,
                              child: Text(
                                _receiptNumber(item.sum),
                                textAlign: TextAlign.right,
                                style: cell,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                  const Divider(height: 24),
                  Row(
                    children: [
                      const Expanded(child: Text('ИТОГО', style: bold)),
                      Text(formatMoney(total, currency), style: bold),
                    ],
                  ),
                  const Divider(height: 24),
                  Text('Реквизиты', style: header),
                  ..._receiptRequisiteRows(receipt),
                  const SizedBox(height: 8),
                  Center(
                    child: TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Закрыть'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  String _receiptNumber(double value) {
    if (value == value.roundToDouble()) return value.toInt().toString();
    return value.toStringAsFixed(2);
  }

  String _formatReceiptDateTime(DateTime date) {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${two(date.day)}.${two(date.month)}.${date.year} '
        '${two(date.hour)}:${two(date.minute)}';
  }

  List<Widget> _receiptRequisiteRows(ReceiptData receipt) {
    final rows = <Widget>[];
    void add(String label, String? value) {
      if (value == null || value.trim().isEmpty) return;
      rows.add(Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Row(
          children: [
            SizedBox(
              width: 32,
              child: Text(
                label,
                style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
              ),
            ),
            Expanded(
              child: Text(
                value.trim(),
                style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
              ),
            ),
          ],
        ),
      ));
    }

    add('ФН', receipt.fn);
    add('ФД', receipt.fd);
    add('ФП', receipt.fp);
    if (rows.isEmpty) {
      rows.add(Text(
        'Реквизиты не распознаны',
        style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
      ));
    }
    return rows;
  }

  Widget _buildTransactionLeading(Transaction transaction) {
    // Если перевод — показываем две иконки
    if (transaction.isTransfer && transaction.toAccountId != null) {
      return SizedBox(
        width: 90,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildAccountIcon(transaction.accountId, size: 36),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Icon(
                Icons.arrow_forward,
                size: 14,
                color: Colors.blue.shade400,
              ),
            ),
            _buildAccountIcon(transaction.toAccountId!, size: 36),
          ],
        ),
      );
    }

    // Обычная операция — иконка счёта + маленькая стрелка вверх/вниз
    return SizedBox(
      width: 60,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildAccountIcon(transaction.accountId, size: 36),
          const SizedBox(width: 4),
          Icon(
            transaction.isIncome ? Icons.arrow_downward : Icons.arrow_upward,
            size: 16,
            color: transaction.isIncome ? Colors.green : Colors.red,
          ),
        ],
      ),
    );
  }
}
