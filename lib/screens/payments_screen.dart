import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import '../models.dart';
import '../utils/money.dart';
import 'payment_schedule.dart';
import 'dart:convert';

class PaymentsScreen extends StatefulWidget {
  final List<Payment> payments;
  final List<Account> accounts;
  final List<Category> expenseCategories;
  final List<Category> incomeCategories;
  final List<SubCategory> incomeSubCategories;
  final List<SubCategory> expenseSubCategories;
  final String currency;
  final Function(Payment) onAdd;
  final Function(Payment, Payment) onUpdate;
  final Function(Payment) onDelete;
  final Function(List<Payment>) onDeleteAll;
  final Function(Payment) onPayNow;
  final Function(Payment) onCancelPayment;

  const PaymentsScreen({
    super.key,
    required this.payments,
    required this.accounts,
    required this.expenseCategories,
    required this.incomeCategories,
    required this.incomeSubCategories,
    required this.expenseSubCategories,
    required this.currency,
    required this.onAdd,
    required this.onUpdate,
    required this.onDelete,
    required this.onDeleteAll,
    required this.onPayNow,
    required this.onCancelPayment,
  });

  @override
  _PaymentsScreenState createState() => _PaymentsScreenState();
}

class _PaymentsScreenState extends State<PaymentsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  // Ближайшие платежи: один (самый ранний) на каждую серию
  List<Payment> get _nearestBySeries {
    final map = <String, Payment>{};
    for (final p in widget.payments) {
      if (p.status != 'pending') continue;
      final key = p.seriesId ?? p.id; // разовый платёж — сам себе серия
      final existing = map[key];
      if (existing == null || p.dueDate.isBefore(existing.dueDate)) {
        map[key] = p;
      }
    }
    final list = map.values.toList();
    list.sort((a, b) => a.dueDate.compareTo(b.dueDate));
    return list;
  }

  String _getAccountName(String accountId) {
    for (var account in widget.accounts) {
      if (account.id == accountId) return account.name;
    }
    return 'Неизвестно';
  }

  bool _isOverdue(DateTime date) {
    return date.isBefore(DateTime.now()) &&
        !date.isAtSameMomentAs(DateTime.now());
  }

  bool _isSoon(DateTime date) {
    final diff = date.difference(DateTime.now()).inDays;
    return diff >= 0 && diff <= 3;
  }

  double _parseAmount(String text) {
    return double.tryParse(text.replaceAll(',', '.')) ?? 0;
  }

  // ⭐ Валюты в диалогах платежей
  String _amountCurrency(String? accountId) =>
      getAccountCurrency(accountId, widget.accounts, fallback: widget.currency);

  // Подпись суммы платежа: для кросс-валютного перевода — `100 ₽ → 1 $`
  String _paymentAmountLabel(Payment p) {
    final fromCur = _amountCurrency(
        p.isIncome ? p.toAccountId : p.fromAccountId);
    final base = formatMoney(p.amount, fromCur);
    if (p.isIncome || p.toAmount == null) return base;
    final toCur = _amountCurrency(p.toAccountId);
    if (normalizeCurrency(fromCur) == normalizeCurrency(toCur)) return base;
    return '$base → ${formatMoney(p.toAmount!, toCur)}';
  }

  bool _isCrossCurrencyTransfer({
    required bool isIncome,
    required String expenseType,
    required String fromAccountId,
    required String? toAccountId,
  }) {
    if (isIncome || expenseType != 'transfer' || toAccountId == null) {
      return false;
    }
    return normalizeCurrency(_amountCurrency(fromAccountId)) !=
        normalizeCurrency(_amountCurrency(toAccountId));
  }

  // Человекочитаемое описание периодичности платежа
  String _frequencyLabel(String frequency, int interval) {
    switch (frequency) {
      case 'once':
        return '1-разово';
      case 'daily':
        return interval > 1 ? 'Каждые $interval дн.' : 'Ежедневно';
      case 'weekly':
        return interval > 1 ? 'Каждые $interval нед.' : 'Каждую неделю';
      case 'biweekly':
        return 'Раз в 2 недели';
      case 'monthly':
        return interval > 1 ? 'Каждые $interval мес.' : 'Каждый месяц';
      case 'yearly':
        return interval > 1 ? 'Каждые $interval лет' : 'Каждый год';
      default:
        return 'Ежемесячно';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        // Заголовок и кнопка "+"
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Платежи',
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: const Icon(Icons.upload_file,
                        color: Colors.teal, size: 28),
                    tooltip: 'Импорт из файла',
                    onPressed: _importFromJson,
                  ),
                  IconButton(
                    icon: const Icon(Icons.add_circle,
                        color: Colors.teal, size: 30),
                    onPressed: _showAddDialog,
                  ),
                ],
              ),
            ],
          ),
        ),
        // Вкладки
        TabBar(
          controller: _tabController,
          labelColor: Colors.teal,
          unselectedLabelColor: Colors.grey,
          indicatorColor: Colors.teal,
          tabs: const [
            Tab(text: 'Ближайшие'),
            Tab(text: 'График'),
          ],
        ),
        // Содержимое вкладок
        Expanded(
          child: TabBarView(
            controller: _tabController,
            children: [
              _buildUpcomingTab(),
              _buildScheduleTab(),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildUpcomingTab() {
    final payments = _nearestBySeries;
    if (payments.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 40),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.event_note, size: 60, color: Colors.grey.shade300),
              const SizedBox(height: 12),
              Text(
                'Нет запланированных платежей',
                style: TextStyle(color: Colors.grey.shade600),
              ),
            ],
          ),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: payments.map((p) => _buildPaymentCard(p)).toList(),
    );
  }

  Widget _buildScheduleTab() {
    // Группируем все платежи по seriesId (или по id для разовых)
    final seriesMap = <String, List<Payment>>{};
    for (final p in widget.payments) {
      final key = p.seriesId ?? p.id;
      seriesMap.putIfAbsent(key, () => []).add(p);
    }

    if (seriesMap.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 40),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.calendar_month, size: 60, color: Colors.grey.shade300),
              const SizedBox(height: 12),
              Text(
                'Нет графиков платежей',
                style: TextStyle(color: Colors.grey.shade600),
              ),
            ],
          ),
        ),
      );
    }

    // Сортируем серии по ближайшей дате
    final entries = seriesMap.entries.toList();
    entries.sort((a, b) {
      final aMin =
          a.value.map((p) => p.dueDate).reduce((x, y) => x.isBefore(y) ? x : y);
      final bMin =
          b.value.map((p) => p.dueDate).reduce((x, y) => x.isBefore(y) ? x : y);
      return aMin.compareTo(bMin);
    });

    return ListView(
      padding: const EdgeInsets.all(16),
      children: entries.map((entry) {
        final seriesPayments = entry.value;
        seriesPayments.sort((a, b) => a.dueDate.compareTo(b.dueDate));
        return _buildSeriesCard(entry.key, seriesPayments);
      }).toList(),
    );
  }

  Widget _buildSeriesCard(String seriesId, List<Payment> seriesPayments) {
    final first = seriesPayments.first;
    final accountName = _getAccountName(first.fromAccountId);
    final total = seriesPayments.length;
    final paid = seriesPayments.where((p) => p.status == 'paid').length;
    final pending = total - paid;

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: ExpansionTile(
        leading: const Icon(
          Icons.calendar_month,
          color: Colors.teal,
        ),
        title: Text(
          first.name,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        subtitle: Text(
          '$accountName • ${formatMoney(first.amount, _amountCurrency(first.isIncome ? first.toAccountId : first.fromAccountId))}\n'
          '${_frequencyLabel(first.frequency, first.interval)} • '
          'Оплачено: $paid из $total',
          style: const TextStyle(fontSize: 12),
        ),
        trailing: PopupMenuButton<String>(
          onSelected: (value) {
            if (value == 'edit_series') {
              _editSeries(seriesId, seriesPayments);
            } else if (value == 'delete_series') {
              _deleteSeries(seriesId, seriesPayments);
            }
          },
          itemBuilder: (context) => [
            const PopupMenuItem(
              value: 'edit_series',
              child: ListTile(
                leading: Icon(Icons.edit, color: Colors.blue),
                title: Text('Редактировать серию'),
                contentPadding: EdgeInsets.zero,
              ),
            ),
            const PopupMenuItem(
              value: 'delete_series',
              child: ListTile(
                leading: Icon(Icons.delete_forever, color: Colors.red),
                title: Text('Удалить серию'),
                contentPadding: EdgeInsets.zero,
              ),
            ),
          ],
        ),
        children: [
          ...seriesPayments.map((p) {
            final isPaid = p.status == 'paid';
            return ListTile(
              dense: true,
              onTap: () => _editSinglePayment(p),
              leading: Icon(
                isPaid ? Icons.check_circle : Icons.schedule,
                color: isPaid ? Colors.green : Colors.grey,
                size: 20,
              ),
              title: Text(
                '${p.dueDate.day.toString().padLeft(2, '0')}.${p.dueDate.month.toString().padLeft(2, '0')}.${p.dueDate.year}',
                style: TextStyle(
                  fontWeight: isPaid ? FontWeight.normal : FontWeight.w500,
                  color: isPaid ? Colors.grey : null,
                ),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _paymentAmountLabel(p),
                    style: TextStyle(
                      color: isPaid ? Colors.grey : Colors.teal,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (!isPaid)
                    IconButton(
                      icon: const Icon(Icons.payment,
                          size: 20, color: Colors.green),
                      tooltip: 'Оплатить',
                      onPressed: () => widget.onPayNow(p),
                    ),
                ],
              ),
            );
          }),
          if (pending > 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Text(
                'Ещё $pending платеж(ей) впереди',
                style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
              ),
            ),
        ],
      ),
    );
  }

  // ============ РЕДАКТИРОВАНИЕ / УДАЛЕНИЕ СЕРИИ ============

  Future<void> _deleteSeries(
      String seriesId, List<Payment> seriesPayments) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Удалить серию?'),
        content: Text(
          'Будет удалено ${seriesPayments.length} платеж(ей) серии "${seriesPayments.first.name}". '
          'Это действие нельзя отменить.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            child: const Text('Удалить', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      widget.onDeleteAll(seriesPayments);
    }
  }

  Future<void> _editSeries(
      String seriesId, List<Payment> seriesPayments) async {
    final first = seriesPayments.first;
    final pendingPayments =
        seriesPayments.where((p) => p.status != 'paid').toList();
    if (pendingPayments.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Все платежи серии уже оплачены')),
      );
      return;
    }

    final nameController = TextEditingController(text: first.name);
    final amountController =
        TextEditingController(text: first.amount.toStringAsFixed(2));
    String selectedFromAccountId = first.fromAccountId;
    String selectedToAccountId = first.toAccountId;
    String selectedCategory = first.category;
    String? selectedSubCategory = first.subCategory;
    final availableCategories =
        first.isIncome ? widget.incomeCategories : widget.expenseCategories;
    final categoryNames =
        availableCategories.map((c) => c.name).toSet().toList();
    if (!categoryNames.contains(selectedCategory)) {
      categoryNames.insert(0, selectedCategory);
    }
    String frequency = first.frequency;
    int interval = first.interval;
    int customInterval = first.interval;
    String customUnit = 'months';
    DateTime startDate = pendingPayments.first.dueDate;
    int count = pendingPayments.length;

    final result = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('Редактировать серию'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameController,
                  decoration: const InputDecoration(
                    labelText: 'Название',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: amountController,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: 'Сумма',
                    prefixText:
                        '${currencySymbol(_amountCurrency(first.isIncome ? first.toAccountId : first.fromAccountId))} ',
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: selectedFromAccountId,
                  decoration: const InputDecoration(
                    labelText: 'Счёт',
                    border: OutlineInputBorder(),
                  ),
                  items: widget.accounts
                      .map((a) => DropdownMenuItem(
                            value: a.id,
                            child: Text(a.name),
                          ))
                      .toList(),
                  onChanged: (v) => setState(() => selectedFromAccountId = v!),
                ),
                if (first.isIncome ||
                    first.fromAccountId != first.toAccountId) ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: selectedToAccountId,
                    decoration: const InputDecoration(
                      labelText: 'Счёт зачисления',
                      border: OutlineInputBorder(),
                    ),
                    items: widget.accounts
                        .map((a) => DropdownMenuItem(
                              value: a.id,
                              child: Text(a.name),
                            ))
                        .toList(),
                    onChanged: (v) => setState(() => selectedToAccountId = v!),
                  ),
                ],
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: selectedCategory,
                  decoration: const InputDecoration(
                    labelText: 'Категория',
                    border: OutlineInputBorder(),
                  ),
                  items: categoryNames
                      .map((name) => DropdownMenuItem(
                            value: name,
                            child: Text(name),
                          ))
                      .toList(),
                  onChanged: (v) {
                    setState(() {
                      selectedCategory = v!;
                      selectedSubCategory = null;
                    });
                  },
                ),
                Builder(
                  builder: (context) {
                    final subNames = (first.isIncome
                            ? widget.incomeSubCategories
                            : widget.expenseSubCategories)
                        .where((s) => s.parentName == selectedCategory)
                        .map((s) => s.name)
                        .toSet()
                        .toList();
                    if (subNames.isEmpty) {
                      return const SizedBox.shrink();
                    }
                    final validSub = subNames.contains(selectedSubCategory)
                        ? selectedSubCategory
                        : null;
                    return Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: DropdownButtonFormField<String>(
                        initialValue: validSub,
                        decoration: const InputDecoration(
                          labelText: 'Подкатегория',
                          border: OutlineInputBorder(),
                        ),
                        items: subNames
                            .map((name) => DropdownMenuItem(
                                  value: name,
                                  child: Text(name),
                                ))
                            .toList(),
                        onChanged: (v) =>
                            setState(() => selectedSubCategory = v),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: frequency,
                  decoration: const InputDecoration(
                    labelText: 'Периодичность',
                    border: OutlineInputBorder(),
                  ),
                  items: const [
                    DropdownMenuItem(value: 'once', child: Text('Разово')),
                    DropdownMenuItem(value: 'daily', child: Text('Ежедневно')),
                    DropdownMenuItem(
                        value: 'weekly', child: Text('Каждую неделю')),
                    DropdownMenuItem(
                        value: 'biweekly', child: Text('Раз в 2 недели')),
                    DropdownMenuItem(
                        value: 'monthly', child: Text('Каждый месяц')),
                    DropdownMenuItem(
                        value: 'yearly', child: Text('Каждый год')),
                    DropdownMenuItem(value: 'custom', child: Text('Другое…')),
                  ],
                  onChanged: (v) => setState(() => frequency = v!),
                ),
                if (frequency == 'custom') ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Каждые',
                            border: OutlineInputBorder(),
                          ),
                          onChanged: (v) => setState(
                              () => customInterval = int.tryParse(v) ?? 1),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: customUnit,
                          decoration: const InputDecoration(
                            labelText: 'Единица',
                            border: OutlineInputBorder(),
                          ),
                          items: const [
                            DropdownMenuItem(
                                value: 'days', child: Text('дней')),
                            DropdownMenuItem(
                                value: 'weeks', child: Text('недель')),
                            DropdownMenuItem(
                                value: 'months', child: Text('месяцев')),
                            DropdownMenuItem(
                                value: 'years', child: Text('лет')),
                          ],
                          onChanged: (v) => setState(() => customUnit = v!),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 12),
                if (frequency != 'once')
                  TextField(
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Интервал (1 = каждый период)',
                      border: OutlineInputBorder(),
                    ),
                    controller:
                        TextEditingController(text: interval.toString()),
                    onChanged: (v) => interval = int.tryParse(v) ?? 1,
                  ),
                const SizedBox(height: 12),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    '${frequency == 'once' ? 'Дата платежа' : 'Дата начала'}: '
                    '${startDate.day}.${startDate.month}.${startDate.year}',
                  ),
                  leading: const Icon(Icons.calendar_today),
                  onTap: () async {
                    final picked = await showDatePicker(
                      context: context,
                      initialDate: startDate,
                      firstDate: DateTime(2020),
                      lastDate: DateTime(2100),
                    );
                    if (picked != null) setState(() => startDate = picked);
                  },
                ),
                const SizedBox(height: 12),
                if (frequency != 'once')
                  TextField(
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Количество платежей',
                      border: OutlineInputBorder(),
                    ),
                    controller: TextEditingController(text: count.toString()),
                    onChanged: (v) => count = int.tryParse(v) ?? 12,
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Отмена'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Сохранить'),
            ),
          ],
        ),
      ),
    );

    if (result != true) return;

    final newName = nameController.text.trim();
    final newAmount = _parseAmount(amountController.text);
    if (newName.isEmpty || newAmount <= 0) return;

    // 1. Удаляем все pending-платежи
    widget.onDeleteAll(pendingPayments);

    // 2. Генерируем новые по новому шаблону
    final effectiveFrequency = frequency == 'custom'
        ? (customUnit == 'days'
            ? 'daily'
            : customUnit == 'weeks'
                ? 'weekly'
                : customUnit == 'months'
                    ? 'monthly'
                    : 'yearly')
        : frequency;
    final effectiveInterval = frequency == 'custom' ? customInterval : interval;
    final schedule = PaymentSchedule.fromPattern(
      startDate: startDate,
      frequency: effectiveFrequency,
      interval: effectiveInterval,
      count: count,
    );

    final newSeriesId = DateTime.now().millisecondsSinceEpoch.toString();
    // Сохраняем курс кросс-валютного перевода при пересоздании серии
    double? newToAmount;
    if (first.toAmount != null && first.amount > 0) {
      newToAmount = first.toAmount! * (newAmount / first.amount);
    }
    for (int i = 0; i < schedule.dates.length; i++) {
      widget.onAdd(Payment(
        id: '${newSeriesId}_$i',
        seriesId: effectiveFrequency == 'once' ? null : newSeriesId,
        name: newName,
        amount: newAmount,
        toAmount: newToAmount,
        isIncome: first.isIncome,
        category: selectedCategory,
        subCategory: selectedSubCategory,
        fromAccountId: selectedFromAccountId,
        toAccountId: selectedToAccountId,
        dueDate: schedule.dates[i],
        status: 'pending',
        frequency: effectiveFrequency,
        interval: effectiveInterval,
        iconPath: first.iconPath,
        color: first.color,
      ));
    }
  }

  Future<void> _editSinglePayment(Payment payment) async {
    final isPaid = payment.status == 'paid';

    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                '${payment.name} — ${payment.dueDate.day.toString().padLeft(2, '0')}.${payment.dueDate.month.toString().padLeft(2, '0')}.${payment.dueDate.year}',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            const Divider(height: 1),
            if (isPaid)
              ListTile(
                leading: const Icon(Icons.undo, color: Colors.orange),
                title: const Text('Отменить оплату'),
                onTap: () {
                  Navigator.pop(context, 'cancel_pay');
                },
              ),
            if (!isPaid)
              ListTile(
                leading: const Icon(Icons.payment, color: Colors.green),
                title: const Text('Оплатить сейчас'),
                onTap: () {
                  Navigator.pop(context, 'pay');
                },
              ),
            if (!isPaid)
              ListTile(
                leading: const Icon(Icons.edit_calendar, color: Colors.blue),
                title: const Text('Изменить дату'),
                onTap: () {
                  Navigator.pop(context, 'edit_date');
                },
              ),
            if (!isPaid)
              ListTile(
                leading: const Icon(Icons.edit, color: Colors.blue),
                title: const Text('Изменить сумму'),
                onTap: () {
                  Navigator.pop(context, 'edit_amount');
                },
              ),
            ListTile(
              leading: const Icon(Icons.delete, color: Colors.red),
              title: const Text('Удалить этот платёж'),
              onTap: () {
                Navigator.pop(context, 'delete');
              },
            ),
          ],
        ),
      ),
    );

    if (!mounted) return;
    if (action == null) return;

    if (action == 'pay') {
      widget.onPayNow(payment);
    } else if (action == 'cancel_pay') {
      widget.onCancelPayment(payment);
    } else if (action == 'delete') {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Удалить платёж?'),
          content: Text('${payment.name} от '
              '${payment.dueDate.day.toString().padLeft(2, '0')}.${payment.dueDate.month.toString().padLeft(2, '0')}.${payment.dueDate.year}'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Отмена'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(context, true),
              style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
              child:
                  const Text('Удалить', style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      );
      if (!mounted) return;
      if (confirmed == true) {
        widget.onDelete(payment);
      }
    } else if (action == 'edit_date') {
      final picked = await showDatePicker(
        context: context,
        initialDate: payment.dueDate,
        firstDate: DateTime(2020),
        lastDate: DateTime(2100),
      );
      if (!mounted) return;
      if (picked != null) {
        widget.onUpdate(payment, payment.copyWith(dueDate: picked));
      }
    } else if (action == 'edit_amount') {
      final controller = TextEditingController(
        text: payment.amount.toStringAsFixed(2),
      );
      final newAmount = await showDialog<double>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Изменить сумму'),
          content: TextField(
            controller: controller,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              prefixText:
                  '${currencySymbol(_amountCurrency(payment.isIncome ? payment.toAccountId : payment.fromAccountId))} ',
              border: const OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Отмена'),
            ),
            ElevatedButton(
              onPressed: () =>
                  Navigator.pop(context, _parseAmount(controller.text)),
              child: const Text('Сохранить'),
            ),
          ],
        ),
      );
      if (!mounted) return;
      if (newAmount != null && newAmount > 0) {
        // Для кросс-валютного перевода сумма зачисления масштабируется так же,
        // чтобы курс (отношение) остался прежним.
        double? scaledToAmount;
        if (payment.toAmount != null && payment.amount > 0) {
          scaledToAmount =
              payment.toAmount! * (newAmount / payment.amount);
        }
        widget.onUpdate(
          payment,
          payment.copyWith(amount: newAmount, toAmount: scaledToAmount),
        );
      }
    }
  }

  Widget _buildPaymentCard(Payment payment) {
    final nextDate = payment.dueDate;
    final isOverdue = _isOverdue(nextDate);
    final isSoon = _isSoon(nextDate);
    final isPaid = payment.status == 'paid';

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: _buildPaymentIcon(payment),
        title: Text(
          payment.name,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _paymentAmountLabel(payment),
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: payment.isIncome ? Colors.green : Colors.red,
              ),
            ),
            Row(
              children: [
                Icon(
                  Icons.calendar_today,
                  size: 14,
                  color: isOverdue
                      ? Colors.red
                      : (isSoon ? Colors.orange : Colors.blue),
                ),
                const SizedBox(width: 4),
                Text(
                  '${nextDate.day}.${nextDate.month}.${nextDate.year}',
                  style: TextStyle(
                    fontSize: 12,
                    color: isOverdue
                        ? Colors.red
                        : (isSoon ? Colors.orange : Colors.blue),
                    fontWeight: isOverdue ? FontWeight.bold : FontWeight.normal,
                  ),
                ),
                if (isOverdue) ...[
                  const SizedBox(width: 4),
                  const Text(
                    'ПРОСРОЧЕН!',
                    style: TextStyle(
                      fontSize: 10,
                      color: Colors.red,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ] else if (isSoon) ...[
                  const SizedBox(width: 4),
                  const Text(
                    'СКОРО',
                    style: TextStyle(
                      fontSize: 10,
                      color: Colors.orange,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 2),
            Row(
              children: [
                Icon(
                  payment.frequency == 'once' ? Icons.looks_one : Icons.repeat,
                  size: 14,
                  color: Colors.grey,
                ),
                const SizedBox(width: 4),
                Text(
                  _frequencyLabel(payment.frequency, payment.interval),
                  style: TextStyle(
                    fontSize: 11,
                    color: Colors.grey.shade600,
                  ),
                ),
              ],
            ),
          ],
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!isPaid)
              ElevatedButton(
                onPressed: () => _showPayConfirmation(payment),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.green,
                  foregroundColor: Colors.white,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                ),
                child: Text(payment.isIncome ? 'Зачислить' : 'Списать'),
              )
            else if (isPaid)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.grey.shade200,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  'Оплачено ✓',
                  style: TextStyle(fontSize: 10, color: Colors.grey.shade700),
                ),
              )
            else
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Text(
                  '⏳ Ожидание',
                  style: TextStyle(fontSize: 10, color: Colors.grey.shade600),
                ),
              ),
            const SizedBox(width: 4),
            IconButton(
              icon: const Icon(Icons.delete, size: 20, color: Colors.red),
              onPressed: () {
                showDialog(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: const Text('Удалить платёж?'),
                    content: Text(payment.name),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('Отмена'),
                      ),
                      ElevatedButton(
                        onPressed: () {
                          widget.onDelete(payment);
                          Navigator.pop(context);
                        },
                        child: const Text('Удалить',
                            style: TextStyle(color: Colors.red)),
                      ),
                    ],
                  ),
                );
              },
            ),
          ],
        ),
        onTap: () => _showEditDialog(payment),
      ),
    );
  }

  Widget _buildPaymentIcon(Payment payment) {
    // Логика:
    // - Доход: 1 иконка (счёт зачисления)
    // - Расход (услуга): 1 иконка (счёт списания)
    // - Перевод: 2 иконки (откуда → куда)

    final isTransfer = payment.fromAccountId != payment.toAccountId;

    // === ПЕРЕВОД: две иконки ===
    if (isTransfer) {
      return SizedBox(
        width: 90,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildSmallAccountIcon(payment.fromAccountId, size: 36),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Icon(
                Icons.arrow_forward,
                size: 14,
                color: Colors.blue.shade400,
              ),
            ),
            _buildSmallAccountIcon(payment.toAccountId, size: 36),
          ],
        ),
      );
    }

    // === ДОХОД: иконка счёта зачисления ===
    if (payment.isIncome) {
      return _buildSmallAccountIcon(payment.toAccountId, size: 45);
    }

    // === РАСХОД: иконка счёта списания ===
    return _buildSmallAccountIcon(payment.fromAccountId, size: 45);
  }

  Widget _buildSmallAccountIcon(String accountId, {double size = 40}) {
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

  void _showPayConfirmation(Payment payment) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(payment.isIncome ? 'Зачислить доход?' : 'Списать платёж?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(payment.name,
                style: const TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Text(
              'Сумма: ${_paymentAmountLabel(payment)}',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            Text(
              'Со счёта: ${_getAccountName(payment.fromAccountId)}',
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
            if (!payment.isIncome &&
                payment.toAccountId.isNotEmpty &&
                payment.fromAccountId != payment.toAccountId)
              Text(
                'На счёт: ${_getAccountName(payment.toAccountId)}',
                style: const TextStyle(fontSize: 12, color: Colors.grey),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Отмена'),
          ),
          ElevatedButton(
            onPressed: () {
              widget.onPayNow(payment);
              Navigator.pop(context);
            },
            style: ElevatedButton.styleFrom(backgroundColor: Colors.green),
            child: Text(payment.isIncome ? 'Зачислить' : 'Списать',
                style: const TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  // ============================================================
  // ДИАЛОГ ДОБАВЛЕНИЯ ПЛАТЕЖА
  // ============================================================

  void _showAddDialog() {
    final nameController = TextEditingController();
    final amountController = TextEditingController();
    final toAmountController = TextEditingController();

    String fromAccountId =
        widget.accounts.isNotEmpty ? widget.accounts.first.id : '';
    String? toAccountId =
        widget.accounts.isNotEmpty ? widget.accounts.first.id : null;
    bool isIncome = false;

    String? selectedCategory;
    String? selectedSubCategory;

    DateTime startDate = DateTime.now();

    String frequency = 'monthly';
    int interval = 1;
    int customInterval = 1;
    String customUnit = 'months';
    int dayOfWeek = startDate.weekday;
    int count = 12;
    final countController = TextEditingController(text: count.toString());

    String expenseType = 'service';

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('Новый платёж'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(
                      value: false,
                      label: Text('Расход'),
                      icon: Icon(Icons.arrow_upward),
                    ),
                    ButtonSegment(
                      value: true,
                      label: Text('Доход'),
                      icon: Icon(Icons.arrow_downward),
                    ),
                  ],
                  selected: {isIncome},
                  onSelectionChanged: (value) {
                    setState(() {
                      isIncome = value.first;
                      fromAccountId = widget.accounts.isNotEmpty
                          ? widget.accounts[0].id
                          : '';
                      toAccountId = widget.accounts.isNotEmpty
                          ? widget.accounts[0].id
                          : '';
                      expenseType = 'service';
                    });
                  },
                ),
                const SizedBox(height: 12),
                if (!isIncome)
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(
                        value: 'service',
                        label: Text('Оплата услуги'),
                        icon: Icon(Icons.receipt),
                      ),
                      ButtonSegment(
                        value: 'transfer',
                        label: Text('Перевод между счетами'),
                        icon: Icon(Icons.swap_horiz),
                      ),
                    ],
                    selected: {expenseType},
                    onSelectionChanged: (value) {
                      setState(() {
                        expenseType = value.first;
                        fromAccountId = widget.accounts.isNotEmpty
                            ? widget.accounts.first.id
                            : '';
                        toAccountId =
                            expenseType == 'transfer' ? null : fromAccountId;
                      });
                    },
                  ),
                if (!isIncome) const SizedBox(height: 12),
                TextField(
                  controller: nameController,
                  decoration: const InputDecoration(
                    labelText: 'Название',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: amountController,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: 'Сумма',
                    prefixText:
                        '${currencySymbol(_amountCurrency(isIncome ? (toAccountId ?? fromAccountId) : fromAccountId))} ',
                    border: const OutlineInputBorder(),
                  ),
                ),
                if (_isCrossCurrencyTransfer(
                    isIncome: isIncome,
                    expenseType: expenseType,
                    fromAccountId: fromAccountId,
                    toAccountId: toAccountId)) ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: toAmountController,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText:
                          'Сумма зачисления (${currencyName(_amountCurrency(toAccountId))})',
                      prefixText:
                          '${currencySymbol(_amountCurrency(toAccountId))} ',
                      helperText: 'Сколько придёт на счёт пополнения',
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                if (!isIncome)
                  DropdownButtonFormField(
                    initialValue: fromAccountId,
                    decoration:
                        const InputDecoration(labelText: 'Счёт списания'),
                    items: widget.accounts
                        .map((a) =>
                            DropdownMenuItem(value: a.id, child: Text(a.name)))
                        .toList(),
                    onChanged: (value) =>
                        setState(() => fromAccountId = value!),
                  ),
                if (!isIncome) const SizedBox(height: 12),
                if (isIncome || (!isIncome && expenseType == 'transfer'))
                  DropdownButtonFormField<String>(
                    initialValue: toAccountId,
                    decoration: InputDecoration(
                      labelText:
                          isIncome ? 'Счёт зачисления' : 'Счёт пополнения',
                    ),
                    items: widget.accounts
                        .map((a) =>
                            DropdownMenuItem(value: a.id, child: Text(a.name)))
                        .toList(),
                    onChanged: (value) => setState(() => toAccountId = value!),
                  ),
                if (isIncome || (!isIncome && expenseType == 'transfer'))
                  const SizedBox(height: 12),
                DropdownButtonFormField(
                  initialValue: selectedCategory,
                  decoration: const InputDecoration(labelText: 'Категория'),
                  items: (isIncome
                          ? widget.incomeCategories
                          : widget.expenseCategories)
                      .map((c) =>
                          DropdownMenuItem(value: c.name, child: Text(c.name)))
                      .toList(),
                  onChanged: (value) =>
                      setState(() => selectedCategory = value),
                ),
                const SizedBox(height: 12),
                if (selectedCategory != null) ...[
                  DropdownButtonFormField<String>(
                    initialValue: selectedSubCategory,
                    decoration: const InputDecoration(
                      labelText: 'Подкатегория',
                      border: OutlineInputBorder(),
                    ),
                    items: (isIncome
                            ? widget.incomeSubCategories
                            : widget.expenseSubCategories)
                        .where((s) => s.parentName == selectedCategory)
                        .map((s) => s.name)
                        .toSet()
                        .map((name) => DropdownMenuItem(
                              value: name,
                              child: Text(name),
                            ))
                        .toList(),
                    onChanged: (value) =>
                        setState(() => selectedSubCategory = value),
                  ),
                  const SizedBox(height: 12),
                ],
                DropdownButtonFormField(
                  initialValue: frequency,
                  decoration: const InputDecoration(labelText: 'Периодичность'),
                  items: const [
                    DropdownMenuItem(value: 'once', child: Text('Разово')),
                    DropdownMenuItem(value: 'daily', child: Text('Ежедневно')),
                    DropdownMenuItem(
                        value: 'weekly', child: Text('Еженедельно')),
                    DropdownMenuItem(
                        value: 'biweekly', child: Text('Раз в 2 недели')),
                    DropdownMenuItem(
                        value: 'monthly', child: Text('Ежемесячно')),
                    DropdownMenuItem(value: 'yearly', child: Text('Ежегодно')),
                    DropdownMenuItem(value: 'custom', child: Text('Другое…')),
                  ],
                  onChanged: (value) => setState(() => frequency = value!),
                ),
                if (frequency == 'weekly') ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField<int>(
                    initialValue: dayOfWeek,
                    decoration: const InputDecoration(
                      labelText: 'День недели',
                      border: OutlineInputBorder(),
                    ),
                    items: const [
                      DropdownMenuItem(value: 1, child: Text('Понедельник')),
                      DropdownMenuItem(value: 2, child: Text('Вторник')),
                      DropdownMenuItem(value: 3, child: Text('Среда')),
                      DropdownMenuItem(value: 4, child: Text('Четверг')),
                      DropdownMenuItem(value: 5, child: Text('Пятница')),
                      DropdownMenuItem(value: 6, child: Text('Суббота')),
                      DropdownMenuItem(value: 7, child: Text('Воскресенье')),
                    ],
                    onChanged: (v) => setState(() => dayOfWeek = v!),
                  ),
                ],
                if (frequency == 'custom') ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Каждые',
                            border: OutlineInputBorder(),
                          ),
                          onChanged: (v) => setState(
                              () => customInterval = int.tryParse(v) ?? 1),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: customUnit,
                          decoration: const InputDecoration(
                            labelText: 'Единица',
                            border: OutlineInputBorder(),
                          ),
                          items: const [
                            DropdownMenuItem(
                                value: 'days', child: Text('дней')),
                            DropdownMenuItem(
                                value: 'weeks', child: Text('недель')),
                            DropdownMenuItem(
                                value: 'months', child: Text('месяцев')),
                            DropdownMenuItem(
                                value: 'years', child: Text('лет')),
                          ],
                          onChanged: (v) => setState(() => customUnit = v!),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 12),
                ListTile(
                  title: Text(
                      '${frequency == 'once' ? 'Дата платежа' : 'Дата первого платежа'}: '
                      '${startDate.day}.${startDate.month}.${startDate.year}'),
                  leading: const Icon(Icons.calendar_today),
                  onTap: () async {
                    final date = await showDatePicker(
                      context: context,
                      initialDate: startDate,
                      firstDate: DateTime(2020),
                      lastDate: DateTime(2030),
                    );
                    if (date != null) {
                      setState(() {
                        startDate = date;
                        dayOfWeek = date.weekday;
                      });
                    }
                  },
                ),
                const SizedBox(height: 12),
                if (frequency != 'once')
                  TextField(
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Количество платежей',
                      border: OutlineInputBorder(),
                    ),
                    controller: countController,
                    onChanged: (v) =>
                        count = (int.tryParse(v) ?? 12).clamp(1, 360),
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
              onPressed: () {
                final name = nameController.text.trim();
                final amount = _parseAmount(amountController.text);
                if (name.isEmpty || amount <= 0 || selectedCategory == null) {
                  return;
                }
                final crossCurrency = _isCrossCurrencyTransfer(
                  isIncome: isIncome,
                  expenseType: expenseType,
                  fromAccountId: fromAccountId,
                  toAccountId: toAccountId,
                );
                final rawToAmount = _parseAmount(toAmountController.text);
                if (crossCurrency && rawToAmount <= 0) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Укажите сумму зачисления')),
                  );
                  return;
                }
                final double? toAmount = crossCurrency ? rawToAmount : null;
                if (!isIncome &&
                    expenseType == 'transfer' &&
                    fromAccountId == toAccountId) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                        content: Text('Выберите разные счета для перевода')),
                  );
                  return;
                }

                final effectiveFrequency = frequency == 'custom'
                    ? (customUnit == 'days'
                        ? 'daily'
                        : customUnit == 'weeks'
                            ? 'weekly'
                            : customUnit == 'months'
                                ? 'monthly'
                                : 'yearly')
                    : frequency;
                final effectiveInterval =
                    frequency == 'custom' ? customInterval : interval;
                final schedule = PaymentSchedule.fromPattern(
                  startDate: startDate,
                  frequency: effectiveFrequency,
                  interval: effectiveInterval,
                  dayOfWeek: frequency == 'weekly' ? dayOfWeek : null,
                  count: count,
                );

                String finalFromAccountId;
                String finalToAccountId;

                if (isIncome) {
                  finalFromAccountId = toAccountId!;
                  finalToAccountId = toAccountId!;
                } else if (expenseType == 'transfer') {
                  finalFromAccountId = fromAccountId;
                  finalToAccountId = toAccountId!;
                } else {
                  finalFromAccountId = fromAccountId;
                  finalToAccountId = fromAccountId;
                }

                // Генерируем серию платежей из всех дат графика
                final seriesId =
                    DateTime.now().millisecondsSinceEpoch.toString();
                for (int i = 0; i < schedule.dates.length; i++) {
                  final date = schedule.dates[i];
                  widget.onAdd(Payment(
                    id: '${seriesId}_$i',
                    seriesId: effectiveFrequency == 'once' ? null : seriesId,
                    name: name,
                    amount: amount,
                    toAmount: toAmount,
                    isIncome: isIncome,
                    category: selectedCategory!,
                    subCategory: selectedSubCategory,
                    fromAccountId: finalFromAccountId,
                    toAccountId: finalToAccountId,
                    dueDate: date,
                    status: 'pending',
                    frequency: effectiveFrequency,
                    interval: effectiveInterval,
                    iconPath: null,
                    color: null,
                  ));
                }

                Navigator.pop(context);
              },
              child: const Text('Сохранить'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _importFromJson() async {
    try {
      // 1. Выбор файла
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json'],
        withData: true,
      );
      if (result == null || result.files.isEmpty) return;

      final bytes = result.files.first.bytes;
      if (bytes == null) return;

      final content = utf8.decode(bytes);
      final List<dynamic> parsed = jsonDecode(content);

      // 2. Парсим в список (date, amount)
      final items = <Map<String, dynamic>>[];
      for (final item in parsed) {
        final date = DateTime.tryParse(item['date'] ?? '');
        final amount = (item['amount'] ?? 0).toDouble();
        if (date != null && amount > 0) {
          items.add({'date': date, 'amount': amount});
        }
      }
      if (items.isEmpty) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Файл не содержит корректных данных')),
        );
        return;
      }

      // 3. Диалог: название, счёт, категория, тип
      final nameController = TextEditingController(
        text: result.files.first.name.replaceAll('.json', ''),
      );
      String selectedFromAccountId =
          widget.accounts.isNotEmpty ? widget.accounts.first.id : '';
      String selectedToAccountId =
          widget.accounts.isNotEmpty ? widget.accounts.first.id : '';
      String selectedCategory = widget.expenseCategories.isNotEmpty
          ? widget.expenseCategories.first.name
          : 'Другое';
      String expenseType = 'service'; // service | transfer | income
      if (!mounted) return;

      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => StatefulBuilder(
          builder: (context, setState) => AlertDialog(
            title: const Text('Импорт платежей'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Найдено ${items.length} платежей',
                      style: TextStyle(color: Colors.grey.shade600)),
                  const SizedBox(height: 12),
                  TextField(
                    controller: nameController,
                    decoration: const InputDecoration(
                      labelText: 'Название серии',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: selectedFromAccountId,
                    decoration: const InputDecoration(
                      labelText: 'Счёт',
                      border: OutlineInputBorder(),
                    ),
                    items: widget.accounts
                        .map((a) => DropdownMenuItem(
                              value: a.id,
                              child: Text(a.name),
                            ))
                        .toList(),
                    onChanged: (v) =>
                        setState(() => selectedFromAccountId = v!),
                  ),
                  if (expenseType == 'transfer') ...[
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: selectedToAccountId,
                      decoration: const InputDecoration(
                        labelText: 'Счёт зачисления',
                        border: OutlineInputBorder(),
                      ),
                      items: widget.accounts
                          .map((a) => DropdownMenuItem(
                                value: a.id,
                                child: Text(a.name),
                              ))
                          .toList(),
                      onChanged: (v) =>
                          setState(() => selectedToAccountId = v!),
                    ),
                  ],
                  const SizedBox(height: 12),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'service', label: Text('Услуга')),
                      ButtonSegment(value: 'transfer', label: Text('Перевод')),
                      ButtonSegment(value: 'income', label: Text('Доход')),
                    ],
                    selected: {expenseType},
                    onSelectionChanged: (v) {
                      setState(() {
                        expenseType = v.first;
                        if (expenseType == 'transfer' &&
                            selectedToAccountId == selectedFromAccountId &&
                            widget.accounts.length > 1) {
                          selectedToAccountId = widget.accounts
                              .firstWhere((a) => a.id != selectedFromAccountId)
                              .id;
                        }
                      });
                    },
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: selectedCategory,
                    decoration: const InputDecoration(
                      labelText: 'Категория',
                      border: OutlineInputBorder(),
                    ),
                    items: (expenseType == 'income'
                            ? widget.incomeCategories
                            : widget.expenseCategories)
                        .map((c) => DropdownMenuItem(
                              value: c.name,
                              child: Text(c.name),
                            ))
                        .toList(),
                    onChanged: (v) => setState(() => selectedCategory = v!),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Отмена'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Импортировать'),
              ),
            ],
          ),
        ),
      );

      if (confirmed != true) return;

      final name = nameController.text.trim();
      if (name.isEmpty || selectedFromAccountId.isEmpty) return;
      if (expenseType == 'transfer' &&
          selectedFromAccountId == selectedToAccountId) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Выберите разные счета для перевода')),
        );
        return;
      }

      // 4. Проверка: есть ли уже серия с таким названием + счёт
      final existingSeries = <Payment>[];
      for (final p in widget.payments) {
        if (p.name == name && p.fromAccountId == selectedFromAccountId) {
          existingSeries.add(p);
        }
      }

      // 5. Если есть — спросить про замену
      if (existingSeries.isNotEmpty) {
        final pendingExisting =
            existingSeries.where((p) => p.status != 'paid').toList();
        if (!mounted) return;
        final replace = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Серия уже существует'),
            content: Text(
              'Серия "$name" уже есть (${existingSeries.length} платежей, '
              '${existingSeries.where((p) => p.status == 'paid').length} оплачено).\n\n'
              'Заменить ${pendingExisting.length} ожидающих платежей?',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Отмена'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Заменить'),
              ),
            ],
          ),
        );
        if (replace != true) return;

        // Удаляем только pending
        for (final p in pendingExisting) {
          widget.onDelete(p);
        }
      }

      // 6. Создаём новые платежи из файла
      final newSeriesId = DateTime.now().millisecondsSinceEpoch.toString();
      final isIncome = expenseType == 'income';
      final toAccountId = expenseType == 'transfer'
          ? selectedToAccountId
          : (expenseType == 'income' ? selectedFromAccountId : '');

      for (int i = 0; i < items.length; i++) {
        final item = items[i];
        widget.onAdd(Payment(
          id: '${newSeriesId}_$i',
          seriesId: newSeriesId,
          name: name,
          amount: item['amount'],
          isIncome: isIncome,
          category: selectedCategory,
          subCategory: null,
          fromAccountId: selectedFromAccountId,
          toAccountId: toAccountId,
          dueDate: item['date'],
          status: 'pending',
          frequency: 'monthly',
          interval: 1,
          iconPath: null,
          color: null,
        ));
      }

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Импортировано ${items.length} платежей')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Ошибка импорта: $e')),
      );
    }
  }

  // ============================================================
  // ДИАЛОГ РЕДАКТИРОВАНИЯ ПЛАТЕЖА
  // ============================================================

  void _showEditDialog(Payment payment) {
    final nameController = TextEditingController(text: payment.name);
    final amountController =
        TextEditingController(text: payment.amount.toString());
    final toAmountController = TextEditingController(
        text: payment.toAmount == null ? '' : payment.toAmount!.toString());

    String fromAccountId = payment.fromAccountId;
    String? toAccountId =
        payment.toAccountId.isNotEmpty ? payment.toAccountId : null;
    bool isIncome = payment.isIncome;
    String? selectedCategory = payment.category;
    String? selectedSubCategory = payment.subCategory;
    String frequency = payment.frequency;
    DateTime startDate = payment.dueDate;

    String expenseType = 'service';
    if (!isIncome && fromAccountId != toAccountId) {
      expenseType = 'transfer';
    }

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('Редактировать платёж'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(
                      value: false,
                      label: Text('Расход'),
                      icon: Icon(Icons.arrow_upward),
                    ),
                    ButtonSegment(
                      value: true,
                      label: Text('Доход'),
                      icon: Icon(Icons.arrow_downward),
                    ),
                  ],
                  selected: {isIncome},
                  onSelectionChanged: (value) {
                    setState(() {
                      isIncome = value.first;
                      fromAccountId = widget.accounts.isNotEmpty
                          ? widget.accounts[0].id
                          : '';
                      toAccountId = widget.accounts.isNotEmpty
                          ? widget.accounts[0].id
                          : '';
                      expenseType = 'service';
                    });
                  },
                ),
                const SizedBox(height: 12),
                if (!isIncome)
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(
                        value: 'service',
                        label: Text('Оплата услуги'),
                        icon: Icon(Icons.receipt),
                      ),
                      ButtonSegment(
                        value: 'transfer',
                        label: Text('Перевод между счетами'),
                        icon: Icon(Icons.swap_horiz),
                      ),
                    ],
                    selected: {expenseType},
                    onSelectionChanged: (value) {
                      setState(() {
                        expenseType = value.first;
                        fromAccountId = widget.accounts.isNotEmpty
                            ? widget.accounts.first.id
                            : '';
                        toAccountId =
                            expenseType == 'transfer' ? null : fromAccountId;
                      });
                    },
                  ),
                if (!isIncome) const SizedBox(height: 12),
                TextField(
                  controller: nameController,
                  decoration: const InputDecoration(
                    labelText: 'Название',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: amountController,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: 'Сумма',
                    prefixText:
                        '${currencySymbol(_amountCurrency(isIncome ? (toAccountId ?? fromAccountId) : fromAccountId))} ',
                    border: const OutlineInputBorder(),
                  ),
                ),
                if (_isCrossCurrencyTransfer(
                    isIncome: isIncome,
                    expenseType: expenseType,
                    fromAccountId: fromAccountId,
                    toAccountId: toAccountId)) ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: toAmountController,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText:
                          'Сумма зачисления (${currencyName(_amountCurrency(toAccountId))})',
                      prefixText:
                          '${currencySymbol(_amountCurrency(toAccountId))} ',
                      helperText: 'Сколько придёт на счёт пополнения',
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                if (!isIncome)
                  DropdownButtonFormField(
                    initialValue: fromAccountId,
                    decoration:
                        const InputDecoration(labelText: 'Счёт списания'),
                    items: widget.accounts
                        .map((a) =>
                            DropdownMenuItem(value: a.id, child: Text(a.name)))
                        .toList(),
                    onChanged: (value) =>
                        setState(() => fromAccountId = value!),
                  ),
                if (!isIncome) const SizedBox(height: 12),
                if (isIncome || (!isIncome && expenseType == 'transfer'))
                  DropdownButtonFormField<String>(
                    initialValue: toAccountId,
                    decoration: InputDecoration(
                      labelText:
                          isIncome ? 'Счёт зачисления' : 'Счёт пополнения',
                    ),
                    items: widget.accounts
                        .where((a) =>
                            isIncome ||
                            expenseType != 'transfer' ||
                            a.id != fromAccountId)
                        .map((a) =>
                            DropdownMenuItem(value: a.id, child: Text(a.name)))
                        .toList(),
                    onChanged: (value) => setState(() => toAccountId = value),
                  ),
                if (isIncome || (!isIncome && expenseType == 'transfer'))
                  const SizedBox(height: 12),
                DropdownButtonFormField(
                  initialValue: selectedCategory,
                  decoration: const InputDecoration(labelText: 'Категория'),
                  items: (isIncome
                          ? widget.incomeCategories
                          : widget.expenseCategories)
                      .map((c) =>
                          DropdownMenuItem(value: c.name, child: Text(c.name)))
                      .toList(),
                  onChanged: (value) =>
                      setState(() => selectedCategory = value),
                ),
                const SizedBox(height: 12),
                if (selectedCategory != null) ...[
                  DropdownButtonFormField<String>(
                    initialValue: selectedSubCategory,
                    decoration: const InputDecoration(
                      labelText: 'Подкатегория',
                      border: OutlineInputBorder(),
                    ),
                    items: (isIncome
                            ? widget.incomeSubCategories
                            : widget.expenseSubCategories)
                        .where((s) => s.parentName == selectedCategory)
                        .map((s) => s.name)
                        .toSet()
                        .map((name) => DropdownMenuItem(
                              value: name,
                              child: Text(name),
                            ))
                        .toList(),
                    onChanged: (value) =>
                        setState(() => selectedSubCategory = value),
                  ),
                  const SizedBox(height: 12),
                ],
                DropdownButtonFormField(
                  initialValue: frequency,
                  decoration: const InputDecoration(labelText: 'Периодичность'),
                  items: const [
                    DropdownMenuItem(value: 'once', child: Text('Разово')),
                    DropdownMenuItem(value: 'daily', child: Text('Ежедневно')),
                    DropdownMenuItem(
                        value: 'weekly', child: Text('Еженедельно')),
                    DropdownMenuItem(
                        value: 'biweekly', child: Text('Раз в 2 недели')),
                    DropdownMenuItem(
                        value: 'monthly', child: Text('Ежемесячно')),
                    DropdownMenuItem(value: 'yearly', child: Text('Ежегодно')),
                  ],
                  onChanged: (value) => setState(() => frequency = value!),
                ),
                const SizedBox(height: 12),
                ListTile(
                  title: Text(
                      '${frequency == 'once' ? 'Дата платежа' : 'Дата первого платежа'}: '
                      '${startDate.day}.${startDate.month}.${startDate.year}'),
                  leading: const Icon(Icons.calendar_today),
                  onTap: () async {
                    final date = await showDatePicker(
                      context: context,
                      initialDate: startDate,
                      firstDate: DateTime(2020),
                      lastDate: DateTime(2030),
                    );
                    if (date != null) setState(() => startDate = date);
                  },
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
              onPressed: () {
                final name = nameController.text.trim();
                final amount = _parseAmount(amountController.text);
                if (name.isEmpty || amount <= 0 || selectedCategory == null) {
                  return;
                }
                if ((isIncome || expenseType == 'transfer') &&
                    (toAccountId == null || toAccountId!.isEmpty)) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Выберите счёт пополнения')),
                  );
                  return;
                }
                if (!isIncome &&
                    expenseType == 'transfer' &&
                    fromAccountId == toAccountId) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                        content: Text('Выберите разные счета для перевода')),
                  );
                  return;
                }

                final crossCurrency = _isCrossCurrencyTransfer(
                  isIncome: isIncome,
                  expenseType: expenseType,
                  fromAccountId: fromAccountId,
                  toAccountId: toAccountId,
                );
                final rawToAmount = _parseAmount(toAmountController.text);
                if (crossCurrency && rawToAmount <= 0) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Укажите сумму зачисления')),
                  );
                  return;
                }
                final double? toAmount = crossCurrency ? rawToAmount : null;

                final newSchedule = PaymentSchedule.fromPattern(
                  startDate: startDate,
                  frequency: frequency,
                  interval: 1,
                  dayOfWeek: frequency == 'weekly' ? 1 : null,
                  count: 12,
                );

                String finalFromAccountId;
                String finalToAccountId;

                if (isIncome) {
                  finalFromAccountId = toAccountId!;
                  finalToAccountId = toAccountId!;
                } else if (expenseType == 'transfer') {
                  finalFromAccountId = fromAccountId;
                  finalToAccountId = toAccountId!;
                } else {
                  finalFromAccountId = fromAccountId;
                  finalToAccountId = fromAccountId;
                }

                widget.onUpdate(
                  payment,
                  payment.copyWith(
                    name: name,
                    amount: amount,
                    toAmount: toAmount,
                    clearToAmount: !crossCurrency,
                    isIncome: isIncome,
                    category: selectedCategory!,
                    subCategory: selectedSubCategory,
                    fromAccountId: finalFromAccountId,
                    toAccountId: finalToAccountId,
                    dueDate: newSchedule.nextDate ?? DateTime.now(),
                    status: 'pending',
                    frequency: frequency,
                    interval: 1,
                    iconPath: null,
                    color: null,
                  ),
                );

                Navigator.pop(context);
              },
              child: const Text('Сохранить'),
            ),
          ],
        ),
      ),
    );
  }
}
