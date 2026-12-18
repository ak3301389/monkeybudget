import 'dart:async';
import 'dart:convert';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart'
    show debugPrint, defaultTargetPlatform, kIsWeb, TargetPlatform;
import 'dart:io';
import '../config/feature_flags.dart';
import '../models.dart';
import '../utils/money.dart';
import '../services/bank_account_resolver.dart';
import '../services/storage_service.dart';
import '../services/backup_service.dart';
import '../services/scanner_service.dart';
import '../services/update_service.dart';
import '../services/notification_service.dart';
import '../services/push_listener_service.dart';
import '../services/sms_parser_service.dart';
import '../widgets/bank_icon.dart';
import '../widgets/update_dialog.dart';
import 'transactions_screen.dart';
import 'accounts_screen.dart';
import 'categories_screen.dart';
import 'payments_screen.dart';
import 'settings_screen.dart';
import 'stats_screen.dart';
import 'scanner_screen.dart';

class HomeScreen extends StatefulWidget {
  final StorageService storageService;
  final BackupService backupService;
  final VoidCallback? onThemeChanged;

  const HomeScreen({
    super.key,
    required this.storageService,
    required this.backupService,
    this.onThemeChanged,
  });

  @override
  _HomeScreenState createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  List<Account> accounts = [];
  List<Transaction> transactions = [];
  List<Category> expenseCategories = [];
  List<Category> incomeCategories = [];
  List<Category> transferCategories = [];
  List<SubCategory> transferSubCategories = [];
  List<SubCategory> expenseSubCategories = [];
  List<SubCategory> incomeSubCategories = [];
  List<Payment> payments = [];

  String currency = kDefaultCurrency;
  bool showNotifications = true;
  bool isDarkMode = false;
  int currentView = 0;
  bool _isPayNowBusy = false;
  Timer? _syncDebounceTimer;
  bool _isSaving = false;
  bool _saveAgain = false;
  bool _autoSyncBusy = false;

  /// Стиль кнопок «Из уведомлений» / «Из SMS» в диалоге операции.
  static final ButtonStyle _pickerButtonStyle = TextButton.styleFrom(
    padding: const EdgeInsets.symmetric(horizontal: 8),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  );

  /// Перехват push и SMS-парсинг есть только на Android.
  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Windows Desktop: камера (mobile_scanner) не поддерживается.
  bool get _isWindows =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  final List<Map<String, String>> accountColors = [
    {'name': 'Бирюзовый', 'hex': '#00897B'},
    {'name': 'Синий', 'hex': '#2196F3'},
    {'name': 'Зелёный', 'hex': '#4CAF50'},
    {'name': 'Оранжевый', 'hex': '#FF9800'},
    {'name': 'Фиолетовый', 'hex': '#9C27B0'},
    {'name': 'Красный', 'hex': '#F44336'},
    {'name': 'Розовый', 'hex': '#E91E63'},
    {'name': 'Коричневый', 'hex': '#795548'},
    {'name': 'Индиго', 'hex': '#3F51B5'},
    {'name': 'Голубой', 'hex': '#03A9F4'},
    {'name': 'Лаймовый', 'hex': '#CDDC39'},
    {'name': 'Янтарный', 'hex': '#FFC107'},
    {'name': 'Глубокий оранжевый', 'hex': '#FF5722'},
    {'name': 'Тёмно-фиолетовый', 'hex': '#673AB7'},
    {'name': 'Серо-голубой', 'hex': '#607D8B'},
    {'name': 'Изумрудный', 'hex': '#009688'},
  ];

  final List<Map<String, dynamic>> accountIcons = [
    {'name': 'wallet', 'icon': Icons.account_balance_wallet},
    {'name': 'cash', 'icon': Icons.money},
    {'name': 'card', 'icon': Icons.credit_card},
    {'name': 'bank', 'icon': Icons.account_balance},
    {'name': 'piggy', 'icon': Icons.savings},
    {'name': 'phone', 'icon': Icons.phone_android},
    {'name': 'home', 'icon': Icons.home},
    {'name': 'car', 'icon': Icons.directions_car},
    {'name': 'food', 'icon': Icons.restaurant},
    {'name': 'shopping', 'icon': Icons.shopping_cart},
    {'name': 'travel', 'icon': Icons.flight},
    {'name': 'health', 'icon': Icons.local_hospital},
  ];

  final List<Map<String, dynamic>> categoryIcons = [
    {'name': 'shopping', 'icon': Icons.shopping_cart},
    {'name': 'food', 'icon': Icons.restaurant},
    {'name': 'transport', 'icon': Icons.directions_bus},
    {'name': 'home', 'icon': Icons.home},
    {'name': 'fun', 'icon': Icons.movie},
    {'name': 'health', 'icon': Icons.local_hospital},
    {'name': 'clothes', 'icon': Icons.checkroom},
    {'name': 'phone', 'icon': Icons.phone},
    {'name': 'work', 'icon': Icons.work},
    {'name': 'money', 'icon': Icons.attach_money},
    {'name': 'gift', 'icon': Icons.card_giftcard},
    {'name': 'education', 'icon': Icons.school},
    {'name': 'pets', 'icon': Icons.pets},
    {'name': 'sport', 'icon': Icons.fitness_center},
    {'name': 'travel', 'icon': Icons.flight},
    {'name': 'car', 'icon': Icons.directions_car},
    {'name': 'fuel', 'icon': Icons.local_gas_station},
    {'name': 'bus', 'icon': Icons.directions_bus_filled},
    {'name': 'train', 'icon': Icons.train},
    {'name': 'flight', 'icon': Icons.airplanemode_active},
    {'name': 'hotel', 'icon': Icons.hotel},
    {'name': 'restaurant', 'icon': Icons.fastfood},
    {'name': 'coffee', 'icon': Icons.coffee},
    {'name': 'beer', 'icon': Icons.local_bar},
    {'name': 'wine', 'icon': Icons.wine_bar},
    {'name': 'cake', 'icon': Icons.cake},
    {'name': 'icecream', 'icon': Icons.icecream},
    {'name': 'groceries', 'icon': Icons.local_grocery_store},
    {'name': 'market', 'icon': Icons.storefront},
    {'name': 'pharmacy', 'icon': Icons.local_pharmacy},
    {'name': 'doctor', 'icon': Icons.medical_services},
    {'name': 'hospital', 'icon': Icons.local_hospital},
    {'name': 'medicine', 'icon': Icons.medication},
    {'name': 'fitness', 'icon': Icons.sports_gymnastics},
    {'name': 'gym', 'icon': Icons.sports_martial_arts},
    {'name': 'swimming', 'icon': Icons.pool},
    {'name': 'bike', 'icon': Icons.directions_bike},
    {'name': 'run', 'icon': Icons.directions_run},
    {'name': 'game', 'icon': Icons.sports_esports},
    {'name': 'football', 'icon': Icons.sports_soccer},
    {'name': 'basketball', 'icon': Icons.sports_basketball},
    {'name': 'tennis', 'icon': Icons.sports_tennis},
    {'name': 'music', 'icon': Icons.music_note},
    {'name': 'concert', 'icon': Icons.queue_music},
    {'name': 'theater', 'icon': Icons.theater_comedy},
    {'name': 'book', 'icon': Icons.menu_book},
    {'name': 'library', 'icon': Icons.local_library},
    {'name': 'school', 'icon': Icons.school},
    {'name': 'computer', 'icon': Icons.computer},
    {'name': 'laptop', 'icon': Icons.laptop},
    {'name': 'keyboard', 'icon': Icons.keyboard},
    {'name': 'mouse', 'icon': Icons.mouse},
    {'name': 'headphones', 'icon': Icons.headphones},
    {'name': 'camera', 'icon': Icons.camera_alt},
    {'name': 'tv', 'icon': Icons.tv},
    {'name': 'movie', 'icon': Icons.local_movies},
    {'name': 'baby', 'icon': Icons.child_care},
    {'name': 'child', 'icon': Icons.child_friendly},
    {'name': 'elderly', 'icon': Icons.elderly},
    {'name': 'family', 'icon': Icons.family_restroom},
    {'name': 'man', 'icon': Icons.man},
    {'name': 'woman', 'icon': Icons.woman},
    {'name': 'cut', 'icon': Icons.content_cut},
    {'name': 'beauty', 'icon': Icons.face_retouching_natural},
    {'name': 'spa', 'icon': Icons.spa},
    {'name': 'nail', 'icon': Icons.back_hand},
    {'name': 'tools', 'icon': Icons.handyman},
    {'name': 'repair', 'icon': Icons.build},
    {'name': 'paint', 'icon': Icons.format_paint},
    {'name': 'garden', 'icon': Icons.yard},
    {'name': 'plant', 'icon': Icons.local_florist},
    {'name': 'light', 'icon': Icons.lightbulb},
    {'name': 'water', 'icon': Icons.water_drop},
    {'name': 'electric', 'icon': Icons.bolt},
    {'name': 'gas', 'icon': Icons.local_fire_department},
    {'name': 'wifi', 'icon': Icons.wifi},
    {'name': 'internet', 'icon': Icons.language},
    {'name': 'cloud', 'icon': Icons.cloud},
    {'name': 'security', 'icon': Icons.security},
    {'name': 'key', 'icon': Icons.key},
    {'name': 'lock', 'icon': Icons.lock},
    {'name': 'bank', 'icon': Icons.account_balance},
    {'name': 'card', 'icon': Icons.credit_card},
    {'name': 'cash', 'icon': Icons.payments},
    {'name': 'wallet', 'icon': Icons.wallet},
    {'name': 'invest', 'icon': Icons.trending_up},
    {'name': 'savings', 'icon': Icons.savings},
    {'name': 'charity', 'icon': Icons.volunteer_activism},
    {'name': 'donation', 'icon': Icons.favorite},
    {'name': 'tax', 'icon': Icons.receipt_long},
    {'name': 'insurance', 'icon': Icons.shield},
    {'name': 'loan', 'icon': Icons.account_balance_wallet},
    {'name': 'mortgage', 'icon': Icons.house},
    {'name': 'rent', 'icon': Icons.apartment},
    {'name': 'furniture', 'icon': Icons.chair},
    {'name': 'kitchen', 'icon': Icons.kitchen},
    {'name': 'bath', 'icon': Icons.bathtub},
    {'name': 'bed', 'icon': Icons.bed},
    {'name': 'washer', 'icon': Icons.local_laundry_service},
    {'name': 'clean', 'icon': Icons.cleaning_services},
    {'name': 'pets_food', 'icon': Icons.pets},
    {'name': 'vet', 'icon': Icons.vaccines},
    {'name': 'grooming', 'icon': Icons.spa},
    {'name': 'subscription', 'icon': Icons.subscriptions},
    {'name': 'news', 'icon': Icons.newspaper},
    {'name': 'magazine', 'icon': Icons.menu_book},
    {'name': 'streaming', 'icon': Icons.play_circle},
    {'name': 'music_stream', 'icon': Icons.library_music},
    {'name': 'app', 'icon': Icons.apps},
    {'name': 'software', 'icon': Icons.terminal},
    {'name': 'domain', 'icon': Icons.public},
    {'name': 'server', 'icon': Icons.dns},
    {'name': 'storage', 'icon': Icons.storage},
    {'name': 'print', 'icon': Icons.print},
    {'name': 'shipping', 'icon': Icons.local_shipping},
    {'name': 'package', 'icon': Icons.inventory},
    {'name': 'mail', 'icon': Icons.mail},
    {'name': 'chat', 'icon': Icons.chat},
    {'name': 'call', 'icon': Icons.call},
    {'name': 'sms', 'icon': Icons.sms},
    {'name': 'other', 'icon': Icons.category},
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadData();
    _autoSync();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkUpdates();
      _checkPaymentNotifications();
      _checkPushListenerAccess();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _syncDebounceTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Возврат в приложение — подтягиваем правки со второго устройства.
    if (state == AppLifecycleState.resumed && mounted) {
      _autoSync();
    }
  }

  Future<void> _checkUpdates() async {
    // Обновления проверяем на Android (APK) и Windows (EXE).
    // В вебе обновления не проверяем — там приложение обновляется перезагрузкой.
    if (kIsWeb || (!Platform.isAndroid && !Platform.isWindows)) return;
    try {
      final update = await UpdateService.checkForUpdate();
      if (update != null && mounted) {
        showDialog(
          context: context,
          builder: (context) => UpdateDialog(
            version: update['version'],
            buildNumber: update['build'],
            url: update['url'],
            apkUrl: update['apkUrl'],
            notes: update['notes'],
          ),
        );
      }
    } catch (e) {
      print('❌ Ошибка проверки обновлений: $e');
    }
  }

  Future<void> _checkPaymentNotifications() async {
    try {
      final notificationService = NotificationService();
      await notificationService.init();
      await notificationService.checkPayments(payments, accounts: accounts);
    } catch (e) {
      print('❌ Ошибка уведомлений о платежах: $e');
    }
  }

  /// Напоминает переподключить доступ к уведомлениям после обновления APK.
  ///
  /// Xiaomi/HyperOS после установки новой версии оставляет разрешение
  /// «выданным», но службу `BankNotificationListenerService` замораживает:
  /// push банков перестают приходить. Проверка — только Android и только при
  /// включённом перехвате: [PushListenerService.shouldPromptListenerRebind]
  /// сравнивает `buildNumber` с сохранённым и смотрит фактическую привязку.
  Future<void> _checkPushListenerAccess() async {
    final service = PushListenerService.instance;
    if (!service.isSupported) return;
    try {
      // Даём отработать стартовым проверкам (обновление, напоминания о
      // платежах) и нативному requestRebind, чтобы диалоги не наложились.
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      if (!mounted) return;
      if (!await service.shouldPromptListenerRebind()) return;
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Перехват уведомлений'),
          content: const Text(
              'После обновления приложения Android может приостановить перехват '
              'уведомлений. Перейдите в настройки и переподключите разрешение '
              'для "Бухгалтерии".'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Позже'),
            ),
            TextButton(
              onPressed: () {
                Navigator.pop(dialogContext);
                service.openNotificationAccessSettings();
              },
              child: const Text('Открыть настройки'),
            ),
          ],
        ),
      );
    } catch (e) {
      debugPrint('❌ Ошибка проверки доступа к уведомлениям: $e');
    }
  }

  Future<void> _autoSync() async {
    if (_autoSyncBusy) return;
    _autoSyncBusy = true;
    try {
      try {
        await FirebaseAuth.instance
            .authStateChanges()
            .first
            .timeout(const Duration(seconds: 3));
      } catch (_) {}

      if (!mounted) return;

      final hasUnsynced =
          widget.storageService.getString('has_unsynced_changes') == 'true';

      if (hasUnsynced) {
        // Сначала выгружаем локальные правки. Если выгрузка не удалась —
        // облако не читаем, чтобы не затереть несохранённые изменения.
        bool ok = false;
        try {
          ok = await widget.backupService.saveToFirebase();
        } catch (e) {
          debugPrint('❌ Ошибка сохранения в Firebase: $e');
        }
        if (ok) {
          widget.storageService.setString('has_unsynced_changes', 'false');
        } else {
          debugPrint(
              'Auto-sync: выгрузка не удалась, восстановление из облака пропущено');
        }
      } else {
        // Невыгруженных правок нет — можно забрать облачную копию
        // (restoreFromFirebase сам проверит, что облако новее).
        final restored = await widget.backupService.restoreFromFirebase();
        if (restored && mounted) {
          _loadData();
        }
      }

      if (mounted) {
        _checkUpcomingPayments();
      }
    } finally {
      _autoSyncBusy = false;
    }
  }

  void _checkUpcomingPayments() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final tomorrow = today.add(const Duration(days: 1));

    final upcoming = payments.where((p) {
      if (p.status != 'pending') return false;
      final date = DateTime(p.dueDate.year, p.dueDate.month, p.dueDate.day);
      return date == today || date == tomorrow;
    }).toList();

    if (upcoming.isEmpty) return;

    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('💰 Предстоящие платежи'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: upcoming.map((p) {
              final nextDate = p.dueDate;
              final isToday =
                  DateTime(nextDate.year, nextDate.month, nextDate.day) ==
                      today;
              final type = p.isIncome ? 'Доход' : 'Платёж';
              return ListTile(
                leading: Icon(
                  p.isIncome ? Icons.arrow_downward : Icons.arrow_upward,
                  color: p.isIncome ? Colors.green : Colors.red,
                ),
                title: Text(p.name),
                subtitle: Text('${isToday ? 'Сегодня' : 'Завтра'} • $type'),
                trailing: Text(
                  formatMoney(p.amount, getPaymentCurrency(p, accounts)),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              );
            }).toList(),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('ОК')),
          ],
        );
      },
    );
  }

  void _loadData() {
    bool isFreshStart = false;

    setState(() {
      accounts = widget.storageService.loadAccounts();
      accounts.sort((a, b) => a.order.compareTo(b.order));
      transactions = widget.storageService.loadTransactions();
      transactions.sort((a, b) => b.date.compareTo(a.date));
      expenseCategories = widget.storageService.loadExpenseCategories();
      incomeCategories = widget.storageService.loadIncomeCategories();
      expenseSubCategories = widget.storageService.loadExpenseSubCategories();
      incomeSubCategories = widget.storageService.loadIncomeSubCategories();
      payments = widget.storageService.loadPayments();
      currency = normalizeCurrency(widget.storageService.getCurrency());
      showNotifications = widget.storageService.getShowNotifications();
      isDarkMode = widget.storageService.getIsDarkMode();

      isFreshStart = accounts.isEmpty && transactions.isEmpty;

      if (accounts.isEmpty) {
        accounts = [
          Account(
              id: '1',
              name: 'Наличные',
              type: 'cash',
              balance: 0,
              color: '#4CAF50',
              icon: 'cash',
              currency: currency),
          Account(
              id: '2',
              name: 'Дебетовая карта',
              type: 'debit',
              balance: 0,
              bank: 'Сбербанк',
              color: '#2196F3',
              icon: 'card',
              currency: currency),
        ];
        widget.storageService.saveAccounts(accounts);
      }

      if (expenseCategories.isEmpty) {
        expenseCategories = [
          Category('Продукты', 'shopping', '#FF5722'),
          Category('Транспорт', 'transport', '#2196F3'),
          Category('Кафе', 'restaurant', '#FF9800'),
          Category('Жильё', 'home', '#9C27B0'),
        ];
        widget.storageService.saveExpenseCategories(expenseCategories);
      }

      if (incomeCategories.isEmpty) {
        incomeCategories = [
          Category('Зарплата', 'work', '#4CAF50'),
          Category('Подработка', 'timer', '#8BC34A'),
        ];
        widget.storageService.saveIncomeCategories(incomeCategories);
      }
      final transferCategoriesJson =
          widget.storageService.getString('transfer_categories');
      if (transferCategoriesJson != null) {
        transferCategories = (jsonDecode(transferCategoriesJson) as List)
            .map((c) => Category.fromJson(c))
            .toList();
      } else {
        transferCategories = [
          Category('Перевод на карту', 'card', '#2196F3'),
          Category('Перевод на счёт', 'bank', '#4CAF50'),
          Category('Погашение кредита', 'money', '#FF9800'),
        ];
        widget.storageService.setString('transfer_categories',
            jsonEncode(transferCategories.map((c) => c.toJson()).toList()));
      }
    });

    final transferSubsJson =
        widget.storageService.getString('transfer_subcategories');
    if (transferSubsJson != null) {
      transferSubCategories = (jsonDecode(transferSubsJson) as List)
          .map((s) => SubCategory.fromJson(s))
          .toList();
    }
    if (isFreshStart) {
      _checkLocalBackups();
    }
  }

  Future<void> _checkLocalBackups() async {
    try {
      final directory = Directory('/storage/emulated/0/Download');
      if (!directory.existsSync()) return;

      final files = directory
          .listSync()
          .where((f) =>
              f is File &&
              f.path.contains('backup_') &&
              f.path.endsWith('.json'))
          .toList()
          .cast<File>();

      if (files.isEmpty) return;

      files.sort((a, b) => b.path.compareTo(a.path));

      // Сохраняем messenger до открытия диалога: после Navigator.pop
      // контекст диалога уже недействителен.
      final messenger = ScaffoldMessenger.of(context);

      showDialog(
        context: context,
        builder: (context) {
          return AlertDialog(
            title: const Text('Найдена резервная копия'),
            content: Text(
                'Восстановить данные из файла?\n\n${files.first.path.split('/').last}'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Нет'),
              ),
              ElevatedButton(
                onPressed: () async {
                  Navigator.pop(context);
                  final success = await widget.backupService
                      .restoreFromFile(files.first.path);
                  if (success) {
                    _loadData();
                    messenger.showSnackBar(
                      const SnackBar(content: Text('✅ Данные восстановлены!')),
                    );
                  }
                },
                child: const Text('Да'),
              ),
            ],
          );
        },
      );
    } catch (e) {
      debugPrint('Backup check error: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('💰 Домашняя бухгалтерия'),
        actions: [
          IconButton(
            icon: Icon(isDarkMode ? Icons.light_mode : Icons.dark_mode),
            tooltip: isDarkMode ? 'Светлая тема' : 'Тёмная тема',
            onPressed: () {
              setState(() {
                isDarkMode = !isDarkMode;
                widget.storageService.setIsDarkMode(isDarkMode);
              });
              widget.onThemeChanged?.call();
            },
          ),
          IconButton(
            icon: const Icon(Icons.pie_chart),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => StatsScreen(
                    transactions: transactions,
                    accounts: accounts,
                    currency: currency,
                  ),
                ),
              );
            },
          ),
        ],
      ),
      body: Container(
        decoration: BoxDecoration(
          gradient: isDarkMode
              ? const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Color(0xFF1A1A1A),
                    Color(0xFF0F0F0F),
                  ],
                )
              : LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Colors.teal.shade100,
                    Colors.blue.shade100,
                    Colors.purple.shade100,
                  ],
                ),
        ),
        child: Stack(
          children: [
            if (!isDarkMode) ...[
              Positioned(
                top: -80,
                left: -80,
                child: Container(
                  width: 220,
                  height: 220,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.teal.withValues(alpha: 0.5),
                  ),
                ),
              ),
              Positioned(
                top: 200,
                right: -100,
                child: Container(
                  width: 260,
                  height: 260,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.purple.withValues(alpha: 0.4),
                  ),
                ),
              ),
              Positioned(
                bottom: -100,
                left: -60,
                child: Container(
                  width: 240,
                  height: 240,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.blue.withValues(alpha: 0.5),
                  ),
                ),
              ),
            ],
            currentView == 0
                ? TransactionsScreen(
                    transactions: transactions,
                    accounts: accounts,
                    expenseCategories: expenseCategories,
                    incomeCategories: incomeCategories,
                    expenseSubCategories: expenseSubCategories,
                    incomeSubCategories: incomeSubCategories,
                    currency: currency,
                    storageService: widget.storageService,
                    onAddTransaction: _addTransaction,
                    onUpdateTransaction: _updateTransaction,
                    onDeleteTransaction: _deleteTransaction,
                    onAddIncomeCategory: _addIncomeCategory,
                    onAddExpenseCategory: _addExpenseCategory,
                    onAddIncome: () => _showIncomeExpenseDialog(true),
                    onAddExpense: () => _showIncomeExpenseDialog(false),
                    onAddTransfer: _showTransferDialog,
                    onScanReceipt: _showScannerDialog,
                    onPickReceiptQr: _pickReceiptQr,
                    receiptRequisitesText: _receiptRequisitesText,
                  )
                : currentView == 1
                    ? AccountsScreen(
                        accounts: accounts,
                        currency: currency,
                        onAddAccount: _addAccount,
                        onDeleteAccount: _deleteAccount,
                        onUpdateAccount: _updateAccount,
                        onEditAccount: _showEditAccountDialog,
                        onReorderAccounts: _reorderAccounts,
                        accountColors: accountColors,
                        accountIcons: accountIcons,
                      )
                    : currentView == 2
                        ? PaymentsScreen(
                            payments: payments,
                            accounts: accounts,
                            expenseCategories: expenseCategories,
                            incomeCategories: incomeCategories,
                            incomeSubCategories: incomeSubCategories,
                            expenseSubCategories: expenseSubCategories,
                            currency: currency,
                            onAdd: _addPayment,
                            onUpdate: _updatePayment,
                            onDelete: _deletePayment,
                            onDeleteAll: _deletePayments,
                            onPayNow: _onPayNow,
                            onCancelPayment: _cancelPayment,
                          )
                        : currentView == 3
                            ? CategoriesScreen(
                                expenseCategories: expenseCategories,
                                incomeCategories: incomeCategories,
                                transferCategories: transferCategories,
                                transferSubCategories: transferSubCategories,
                                expenseSubCategories: expenseSubCategories,
                                incomeSubCategories: incomeSubCategories,
                                onAddExpenseCategory: _addExpenseCategory,
                                onAddIncomeCategory: _addIncomeCategory,
                                onUpdateExpenseCategory: _updateExpenseCategory,
                                onUpdateIncomeCategory: _updateIncomeCategory,
                                onDeleteExpenseCategory: _deleteExpenseCategory,
                                onDeleteIncomeCategory: _deleteIncomeCategory,
                                onAddTransferCategory: _addTransferCategory,
                                onDeleteTransferCategory:
                                    _deleteTransferCategory,
                                onAddTransferSubCategory:
                                    _addTransferSubCategory,
                                onDeleteTransferSubCategory:
                                    _deleteTransferSubCategory,
                                onAddExpenseSubCategory: _addExpenseSubCategory,
                                onAddIncomeSubCategory: _addIncomeSubCategory,
                                onDeleteExpenseSubCategory:
                                    _deleteExpenseSubCategory,
                                onDeleteIncomeSubCategory:
                                    _deleteIncomeSubCategory,
                                categoryIcons: categoryIcons,
                              )
                            : SettingsScreen(
                                storageService: widget.storageService,
                                backupService: widget.backupService,
                                currency: currency,
                                showNotifications: showNotifications,
                                onCurrencyChanged: _changeCurrency,
                                onNotificationsChanged: _changeNotifications,
                                onClearAll: _clearAll,
                              ),
          ],
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: currentView < 5 ? currentView : 0,
        onDestinationSelected: (index) {
          setState(() {
            currentView = index;
          });
        },
        destinations: const [
          NavigationDestination(icon: Icon(Icons.receipt), label: 'Операции'),
          NavigationDestination(
              icon: Icon(Icons.account_balance_wallet), label: 'Счета'),
          NavigationDestination(icon: Icon(Icons.repeat), label: 'Платежи'),
          NavigationDestination(icon: Icon(Icons.category), label: 'Категории'),
          NavigationDestination(icon: Icon(Icons.settings), label: 'Настройки'),
        ],
      ),
      floatingActionButton: currentView == 1
          ? FloatingActionButton.extended(
              onPressed: () {
                _showAddAccountDialog();
              },
              icon: const Icon(Icons.add),
              label: const Text('Счёт'),
            )
          : null,
    );
  }

  void _showIncomeExpenseDialog(bool isIncome) {
    final amountController = TextEditingController();
    final noteController = TextEditingController();
    if (accounts.isEmpty) return;
    final lastId = widget.storageService.loadLastAccountId();
    String selectedAccountId =
        accounts.any((a) => a.id == lastId) ? lastId! : accounts.first.id;
    String? selectedCategory = widget.storageService.loadLastCategory();
    String? selectedSubCategory;
    DateTime selectedDate = DateTime.now();

    // Кандидаты в счета для выбранного банка (чипсы под полем счёта).
    List<AccountOption> pushCandidates = const [];
    String? pushPackage;

    // Прикреплённый чек и признак загрузки списка товаров из API.
    ReceiptData? attachedReceipt;
    bool receiptBusy = false;
    // Исходное имя продавца из чека (для запоминания автозамены).
    String rawReceiptStore = '';
    // Текст заметки, подставленный из push (считаем его «сырым»).
    String pushNoteText = '';

    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setState) {
            Future<void> attachReceipt() async {
              if (receiptBusy) return;
              setState(() => receiptBusy = true);
              ReceiptData? data;
              try {
                data = await _pickReceiptQr(context);
              } finally {
                if (context.mounted) setState(() => receiptBusy = false);
              }
              if (data == null || !context.mounted) return;
              final receiptData = data;
              final noteText = noteController.text.trim();
              final rawStore = receiptData.storeName?.trim() ?? '';
              setState(() {
                attachedReceipt = receiptData;
                rawReceiptStore = rawStore;
                if (amountController.text.trim().isEmpty &&
                    receiptData.amount > 0) {
                  amountController.text =
                      _formatAmountForInput(receiptData.amount);
                }
                if (rawStore.isNotEmpty &&
                    (noteText.isEmpty || noteText == pushNoteText)) {
                  noteController.text = widget.storageService
                      .resolveMerchantAlias(rawStore);
                }
              });
            }

            return AlertDialog(
              title: Text(isIncome ? 'Добавить доход' : 'Добавить расход'),
              content: SingleChildScrollView(
                padding: EdgeInsets.only(
                    bottom: MediaQuery.of(context).viewInsets.bottom),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField(
                      initialValue: selectedAccountId,
                      decoration: const InputDecoration(labelText: 'Счёт'),
                      items: accounts.map((account) {
                        return DropdownMenuItem(
                            value: account.id, child: Text(account.name));
                      }).toList(),
                      onChanged: (value) {
                        setState(() {
                          selectedAccountId = value!;
                        });
                      },
                    ),
                    if (pushCandidates.length > 1)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: pushCandidates
                              .map(
                                (option) => ChoiceChip(
                                  label: Text(option.name),
                                  selected: selectedAccountId == option.id,
                                  onSelected: (_) async {
                                    setState(() {
                                      selectedAccountId = option.id;
                                    });
                                    final pkg = pushPackage;
                                    if (pkg != null) {
                                      await BankAccountResolver.instance
                                          .remember(pkg, option.id);
                                    }
                                  },
                                ),
                              )
                              .toList(),
                        ),
                      ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: amountController,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      onTap: () {
                        _hideKeyboard();
                        Future.delayed(const Duration(milliseconds: 50), () {
                          SystemChannels.textInput
                              .invokeMethod('TextInput.show');
                        });
                      },
                      decoration: InputDecoration(
                        labelText: 'Сумма (например: 100+50+25)',
                        prefixText:
                            '${currencySymbol(getAccountCurrency(selectedAccountId, accounts))} ',
                        border: const OutlineInputBorder(),
                        suffixIcon: IconButton(
                          icon: const Icon(Icons.calculate),
                          onPressed: () => _showCalculator(amountController),
                        ),
                      ),
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: Wrap(
                        spacing: 4,
                        children: [
                          if (_isAndroid)
                            TextButton.icon(
                              onPressed: () => _pickFromPush(
                                dialogContext: context,
                                accountCurrency: getAccountCurrency(
                                    selectedAccountId, accounts),
                                onPicked: (picked) {
                                  setState(() {
                                    amountController.text =
                                        _formatAmountForInput(
                                            picked.event.amount);
                                    // В заметку подставляем ПОЛНЫЙ текст
                                    // уведомления (raw), а не обрезанный
                                    // парсером note (он режется до 100 симв.).
                                    noteController.text =
                                        picked.event.raw.isNotEmpty
                                            ? picked.event.raw
                                            : picked.event.note;
                                    pushNoteText = noteController.text;
                                    selectedDate = picked.event.date;
                                    pushCandidates = picked.resolved.candidates;
                                    pushPackage = picked.event.packageName;
                                    final resolvedId =
                                        picked.resolved.accountId;
                                    if (resolvedId != null &&
                                        accounts
                                            .any((a) => a.id == resolvedId)) {
                                      selectedAccountId = resolvedId;
                                    }
                                  });
                                },
                              ),
                              icon: const Icon(Icons.notifications_outlined,
                                  size: 18),
                              label: const Text('Из уведомлений'),
                              style: _pickerButtonStyle,
                            ),
                          // SMS-путь скрыт флагом kSmsEnabled, код сохранён.
                          if (kSmsEnabled && _isAndroid)
                            TextButton.icon(
                              onPressed: () => _pickFromSms(
                                dialogContext: context,
                                accountCurrency: getAccountCurrency(
                                    selectedAccountId, accounts),
                                onPicked: (parsed) {
                                  setState(() {
                                    amountController.text =
                                        _formatAmountForInput(parsed.amount);
                                    noteController.text = parsed.note;
                                    selectedDate = parsed.date;
                                  });
                                },
                              ),
                              icon: const Icon(Icons.sms_outlined, size: 18),
                              label: const Text('Из SMS'),
                              style: _pickerButtonStyle,
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 4),
                    OutlinedButton.icon(
                      onPressed: receiptBusy ? null : attachReceipt,
                      icon: receiptBusy
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.receipt_long, size: 18),
                      label: Text(
                        receiptBusy
                            ? 'Загрузка чека…'
                            : (attachedReceipt == null
                                ? 'Прикрепить чек (QR)'
                                : 'Заменить чек (QR)'),
                      ),
                    ),
                    if (attachedReceipt != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Container(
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
                                    if ((attachedReceipt!.storeName ?? '')
                                        .trim()
                                        .isNotEmpty)
                                      Text(
                                        attachedReceipt!.storeName!.trim(),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    Text(
                                      attachedReceipt!.hasItems
                                          ? 'Позиций: ${attachedReceipt!.items.length}'
                                          : _receiptRequisitesText(
                                              attachedReceipt!),
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: Colors.grey.shade700,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.close, size: 18),
                                tooltip: 'Открепить',
                                onPressed: () =>
                                    setState(() => attachedReceipt = null),
                              ),
                            ],
                          ),
                        ),
                      ),
                    const SizedBox(height: 8),
                    Autocomplete<String>(
                      initialValue:
                          TextEditingValue(text: selectedCategory ?? ''),
                      optionsBuilder: (textEditingValue) {
                        if (textEditingValue.text.isEmpty) {
                          return const Iterable<String>.empty();
                        }
                        final categories =
                            isIncome ? incomeCategories : expenseCategories;
                        return categories.map((c) => c.name).where((name) =>
                            name
                                .toLowerCase()
                                .contains(textEditingValue.text.toLowerCase()));
                      },
                      onSelected: (value) {
                        setState(() {
                          selectedCategory = value;
                          selectedSubCategory = null;
                        });
                      },
                      fieldViewBuilder:
                          (context, controller, focusNode, onSubmitted) {
                        return TextField(
                          controller: controller,
                          focusNode: focusNode,
                          keyboardType: TextInputType.text,
                          onTap: () {
                            _hideKeyboard();
                            Future.delayed(const Duration(milliseconds: 50),
                                () {
                              SystemChannels.textInput
                                  .invokeMethod('TextInput.show');
                            });
                          },
                          decoration: const InputDecoration(
                            labelText: 'Категория',
                            border: OutlineInputBorder(),
                          ),
                          onChanged: (value) {
                            selectedCategory = value;
                          },
                          onSubmitted: (value) {
                            if (value.isNotEmpty) {
                              final categories = isIncome
                                  ? incomeCategories
                                  : expenseCategories;
                              final exists =
                                  categories.any((c) => c.name == value);
                              if (!exists) {
                                setState(() {
                                  if (isIncome) {
                                    incomeCategories.add(
                                        Category(value, 'work', '#4CAF50'));
                                    widget.storageService
                                        .saveIncomeCategories(incomeCategories);
                                  } else {
                                    expenseCategories.add(
                                        Category(value, 'category', '#607D8B'));
                                    widget.storageService.saveExpenseCategories(
                                        expenseCategories);
                                  }
                                });
                              }
                              selectedCategory = value;
                            }
                          },
                        );
                      },
                    ),
                    if (selectedCategory != null)
                      Autocomplete<String>(
                        optionsBuilder: (textEditingValue) {
                          final subs = (isIncome
                                  ? incomeSubCategories
                                  : expenseSubCategories)
                              .where((s) => s.parentName == selectedCategory)
                              .map((s) => s.name);
                          if (textEditingValue.text.isEmpty) return subs;
                          return subs.where((name) => name
                              .toLowerCase()
                              .contains(textEditingValue.text.toLowerCase()));
                        },
                        onSelected: (value) {
                          setState(() {
                            selectedSubCategory = value;
                          });
                        },
                        fieldViewBuilder:
                            (context, controller, focusNode, onSubmitted) {
                          return TextField(
                            controller: controller,
                            focusNode: focusNode,
                            keyboardType: TextInputType.text,
                            onTap: () {
                              _hideKeyboard();
                              Future.delayed(const Duration(milliseconds: 50),
                                  () {
                                SystemChannels.textInput
                                    .invokeMethod('TextInput.show');
                              });
                            },
                            decoration: const InputDecoration(
                              labelText: 'Подкатегория',
                              border: OutlineInputBorder(),
                            ),
                            onChanged: (value) {
                              selectedSubCategory = value;
                            },
                            onSubmitted: (value) {
                              if (value.isNotEmpty &&
                                  selectedCategory != null) {
                                final subs = isIncome
                                    ? incomeSubCategories
                                    : expenseSubCategories;
                                final exists = subs.any((s) =>
                                    s.name == value &&
                                    s.parentName == selectedCategory);
                                if (!exists) {
                                  setState(() {
                                    if (isIncome) {
                                      incomeSubCategories.add(SubCategory(value,
                                          selectedCategory!, Icons.work));
                                      widget.storageService
                                          .saveIncomeSubCategories(
                                              incomeSubCategories);
                                    } else {
                                      expenseSubCategories.add(SubCategory(
                                          value,
                                          selectedCategory!,
                                          Icons.category));
                                      widget.storageService
                                          .saveExpenseSubCategories(
                                              expenseSubCategories);
                                    }
                                  });
                                }
                                selectedSubCategory = value;
                              }
                            },
                          );
                        },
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
                        if (date != null) {
                          setState(() {
                            selectedDate = date;
                          });
                        }
                      },
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: noteController,
                      keyboardType: TextInputType.text,
                      onTap: () {
                        _hideKeyboard();
                        Future.delayed(const Duration(milliseconds: 50), () {
                          SystemChannels.textInput
                              .invokeMethod('TextInput.show');
                        });
                      },
                      decoration: const InputDecoration(
                        labelText: 'Заметка',
                        border: OutlineInputBorder(),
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
                    final categories =
                        isIncome ? incomeCategories : expenseCategories;
                    final categoryExists =
                        categories.any((c) => c.name == selectedCategory);
                    if (!categoryExists &&
                        selectedCategory != null &&
                        selectedCategory!.isNotEmpty) {
                      setState(() {
                        if (isIncome) {
                          incomeCategories.add(
                              Category(selectedCategory!, 'work', '#4CAF50'));
                          widget.storageService
                              .saveIncomeCategories(incomeCategories);
                        } else {
                          expenseCategories.add(Category(
                              selectedCategory!, 'category', '#607D8B'));
                          widget.storageService
                              .saveExpenseCategories(expenseCategories);
                        }
                      });
                    }
                    if (selectedSubCategory != null &&
                        selectedSubCategory!.isNotEmpty &&
                        selectedCategory != null &&
                        selectedCategory!.isNotEmpty) {
                      final subs =
                          isIncome ? incomeSubCategories : expenseSubCategories;
                      final exists = subs.any((s) =>
                          s.name == selectedSubCategory &&
                          s.parentName == selectedCategory);
                      if (!exists) {
                        setState(() {
                          if (isIncome) {
                            incomeSubCategories.add(SubCategory(
                              selectedSubCategory!,
                              selectedCategory!,
                              Icons.work,
                            ));
                            widget.storageService
                                .saveIncomeSubCategories(incomeSubCategories);
                          } else {
                            expenseSubCategories.add(SubCategory(
                              selectedSubCategory!,
                              selectedCategory!,
                              Icons.category,
                            ));
                            widget.storageService
                                .saveExpenseSubCategories(expenseSubCategories);
                          }
                        });
                      }
                    }
                    _addTransaction(Transaction(
                      id: DateTime.now().toString(),
                      amount: amount,
                      category: selectedCategory!,
                      subCategory: selectedSubCategory,
                      isIncome: isIncome,
                      note: noteController.text.trim(),
                      date: selectedDate,
                      accountId: selectedAccountId,
                      currency: getAccountCurrency(selectedAccountId, accounts),
                      receipt: attachedReceipt,
                    ));
                    widget.storageService.saveLastAccountId(selectedAccountId);
                    widget.storageService.saveLastCategory(selectedCategory!);
                    Navigator.pop(context);

                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('✅ Операция добавлена')),
                    );
                  },
                  child: const Text('Сохранить'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showScannerDialog() {
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Сканер чека'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Выберите способ:'),
              const SizedBox(height: 16),
              // На Windows камера недоступна — оставляем только вставку QR.
              if (!_isWindows) ...[
                ElevatedButton.icon(
                  icon: const Icon(Icons.qr_code_scanner),
                  label: const Text('Сканировать камерой'),
                  onPressed: () {
                    Navigator.pop(context);
                    _scanWithCamera();
                  },
                ),
                const SizedBox(height: 8),
              ],
              ElevatedButton.icon(
                icon: const Icon(Icons.paste),
                label: const Text('Вставить QR-код'),
                onPressed: () {
                  Navigator.pop(context);
                  _pasteQrCode();
                },
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Закрыть')),
          ],
        );
      },
    );
  }

  void _scanWithCamera() async {
    // Windows Desktop: камера не поддерживается — ввод текста QR.
    if (_isWindows) {
      _pasteQrCode();
      return;
    }

    final result = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (context) => const ScannerScreen(),
      ),
    );

    if (result != null && mounted) {
      final scannerService = ScannerService();
      final parsed = await scannerService.parseReceipt(result);
      if (parsed != null && mounted) {
        _showScannedReceipt(parsed);
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Не удалось распознать чек')),
        );
      }
    }
  }

  void _pasteQrCode() {
    final qrController = TextEditingController();
    // Сохраняем messenger до открытия диалога: после Navigator.pop
    // контекст диалога уже недействителен.
    final messenger = ScaffoldMessenger.of(context);

    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('QR-код чека'),
          content: TextField(
            controller: qrController,
            decoration: const InputDecoration(
              labelText: 'Вставьте QR-код',
              border: OutlineInputBorder(),
            ),
            maxLines: 3,
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Отмена')),
            ElevatedButton(
              onPressed: () async {
                final qrData = qrController.text.trim();
                if (qrData.isEmpty) return;

                final scannerService = ScannerService();
                final result = await scannerService.parseReceipt(qrData);

                if (!context.mounted) return;
                Navigator.pop(context);

                if (result != null) {
                  _showScannedReceipt(result);
                } else {
                  messenger.showSnackBar(
                    const SnackBar(content: Text('Не удалось распознать чек')),
                  );
                }
              },
              child: const Text('Распознать'),
            ),
          ],
        );
      },
    );
  }

  void _showScannedReceipt(ReceiptData data) {
    if (accounts.isEmpty || expenseCategories.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Сначала создайте хотя бы один счёт и категорию')),
      );
      return;
    }

    final amountController = TextEditingController(
        text: data.amount > 0 ? _formatAmountForInput(data.amount) : '');
    // Исходное имя продавца из чека и его автозамена из словаря.
    final rawReceiptStore = data.storeName?.trim() ?? '';
    final resolvedStore =
        widget.storageService.resolveMerchantAlias(rawReceiptStore);
    String selectedAccount = accounts.first.id;
    String selectedCategory = expenseCategories.first.name;

    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setState) {
            return AlertDialog(
              title: const Text('Чек распознан'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: amountController,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Сумма'),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: selectedCategory,
                    decoration: const InputDecoration(labelText: 'Категория'),
                    items: expenseCategories.map((c) {
                      return DropdownMenuItem(
                          value: c.name, child: Text(c.name));
                    }).toList(),
                    onChanged: (value) {
                      setState(() => selectedCategory = value!);
                    },
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: selectedAccount,
                    decoration: const InputDecoration(labelText: 'Счёт'),
                    items: accounts.map((a) {
                      return DropdownMenuItem(value: a.id, child: Text(a.name));
                    }).toList(),
                    onChanged: (value) {
                      setState(() => selectedAccount = value!);
                    },
                  ),
                ],
              ),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Отмена')),
                ElevatedButton(
                  onPressed: () async {
                    final amount = _parseAmount(amountController.text);
                    if (amount <= 0) return;
                    final finalNote =
                        resolvedStore.isNotEmpty ? resolvedStore : 'Из чека';
                    if (rawReceiptStore.isNotEmpty &&
                        finalNote.trim().isNotEmpty &&
                        finalNote.trim().toLowerCase() !=
                            rawReceiptStore.toLowerCase()) {
                      await widget.storageService
                          .saveMerchantAlias(rawReceiptStore, finalNote.trim());
                      if (!context.mounted) return;
                    }

                    _addTransaction(Transaction(
                      id: DateTime.now().toString(),
                      amount: amount,
                      category: selectedCategory,
                      isIncome: false,
                      note: finalNote,
                      date: data.dateTime ?? DateTime.now(),
                      accountId: selectedAccount,
                      receipt: data,
                    ));

                    Navigator.pop(context);
                  },
                  child: const Text('Сохранить'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showTransferDialog() {
    if (accounts.length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Для перевода нужно минимум два счёта')),
      );
      return;
    }

    final amountController = TextEditingController();
    final toAmountController = TextEditingController();
    String fromAccountId = accounts.first.id;
    String toAccountId = accounts.elementAt(1).id;
    DateTime selectedDate = DateTime.now();
    String? selectedCategory;
    String? selectedSubCategory;

    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setState) {
            final fromCurrency = getAccountCurrency(fromAccountId, accounts);
            final toCurrency = getAccountCurrency(toAccountId, accounts);
            final isCrossCurrency = fromCurrency != toCurrency;
            return AlertDialog(
              title: const Text('Перевод между счетами'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField(
                      key: ValueKey('transfer_from_$fromAccountId'),
                      initialValue: fromAccountId,
                      decoration: const InputDecoration(labelText: 'Со счёта'),
                      items: accounts.map((account) {
                        return DropdownMenuItem(
                            value: account.id, child: Text(account.name));
                      }).toList(),
                      onChanged: (value) {
                        setState(() {
                          fromAccountId = value!;
                          if (toAccountId == fromAccountId) {
                            toAccountId = accounts
                                .firstWhere((a) => a.id != fromAccountId)
                                .id;
                          }
                        });
                      },
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField(
                      key: ValueKey('transfer_to_$toAccountId'),
                      initialValue: toAccountId,
                      decoration: const InputDecoration(labelText: 'На счёт'),
                      items: accounts
                          .where((a) => a.id != fromAccountId)
                          .map((account) {
                        return DropdownMenuItem(
                            value: account.id, child: Text(account.name));
                      }).toList(),
                      onChanged: (value) {
                        setState(() {
                          toAccountId = value!;
                        });
                      },
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: amountController,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(
                        labelText: 'Сумма',
                        prefixText: '${currencySymbol(fromCurrency)} ',
                        border: const OutlineInputBorder(),
                      ),
                    ),
                    if (_isAndroid)
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          onPressed: () => _pickFromPush(
                            dialogContext: context,
                            accountCurrency:
                                getAccountCurrency(fromAccountId, accounts),
                            isTransfer: true,
                            onPicked: (picked) {
                              setState(() {
                                amountController.text =
                                    _formatAmountForInput(picked.event.amount);
                                selectedDate = picked.event.date;
                                // Отправитель — счёт банка из уведомления,
                                // получателя выбирает пользователь.
                                final resolvedId = picked.resolved.accountId;
                                if (resolvedId != null &&
                                    accounts.any((a) => a.id == resolvedId)) {
                                  fromAccountId = resolvedId;
                                  if (toAccountId == fromAccountId) {
                                    toAccountId = accounts
                                        .firstWhere(
                                            (a) => a.id != fromAccountId,
                                            orElse: () => accounts.first)
                                        .id;
                                  }
                                }
                              });
                            },
                          ),
                          icon: const Icon(Icons.notifications_outlined,
                              size: 18),
                          label: const Text('Из уведомлений'),
                          style: _pickerButtonStyle,
                        ),
                      ),
                    const SizedBox(height: 12),
                    if (isCrossCurrency) ...[
                      TextField(
                        controller: toAmountController,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        decoration: InputDecoration(
                          labelText:
                              'Сумма зачисления (${currencyName(toCurrency)})',
                          prefixText: '${currencySymbol(toCurrency)} ',
                          helperText:
                              'Сколько придёт на счёт в ${currencyName(toCurrency).toLowerCase()}',
                          border: const OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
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
                        if (date != null) {
                          setState(() => selectedDate = date);
                        }
                      },
                    ),
                    const SizedBox(height: 12),
                    Autocomplete<String>(
                      optionsBuilder: (textEditingValue) {
                        if (textEditingValue.text.isEmpty) {
                          return transferCategories.map((c) => c.name);
                        }
                        return transferCategories.map((c) => c.name).where(
                            (name) => name
                                .toLowerCase()
                                .contains(textEditingValue.text.toLowerCase()));
                      },
                      onSelected: (value) {
                        setState(() {
                          selectedCategory = value;
                        });
                      },
                      fieldViewBuilder:
                          (context, controller, focusNode, onSubmitted) {
                        return TextField(
                          controller: controller,
                          focusNode: focusNode,
                          keyboardType: TextInputType.text,
                          onTap: () {
                            _hideKeyboard();
                            Future.delayed(const Duration(milliseconds: 50),
                                () {
                              SystemChannels.textInput
                                  .invokeMethod('TextInput.show');
                            });
                          },
                          decoration: const InputDecoration(
                            labelText: 'Категория',
                            border: OutlineInputBorder(),
                          ),
                          onChanged: (value) {
                            selectedCategory = value;
                          },
                          onSubmitted: (value) {
                            if (value.isNotEmpty) {
                              final exists = transferCategories
                                  .any((c) => c.name == value);
                              if (!exists) {
                                setState(() {
                                  transferCategories
                                      .add(Category(value, 'swap', '#2196F3'));
                                });
                              }
                              selectedCategory = value;
                            }
                          },
                        );
                      },
                    ),
                    const SizedBox(height: 12),
                    Autocomplete<String>(
                      optionsBuilder: (textEditingValue) {
                        final subs = transferSubCategories
                            .where((s) => s.parentName == selectedCategory)
                            .map((s) => s.name);
                        if (textEditingValue.text.isEmpty) return subs;
                        return subs.where((name) => name
                            .toLowerCase()
                            .contains(textEditingValue.text.toLowerCase()));
                      },
                      onSelected: (value) {
                        setState(() {
                          selectedSubCategory = value;
                        });
                      },
                      fieldViewBuilder:
                          (context, controller, focusNode, onSubmitted) {
                        return TextField(
                          controller: controller,
                          focusNode: focusNode,
                          keyboardType: TextInputType.text,
                          onTap: () {
                            _hideKeyboard();
                            Future.delayed(const Duration(milliseconds: 50),
                                () {
                              SystemChannels.textInput
                                  .invokeMethod('TextInput.show');
                            });
                          },
                          decoration: const InputDecoration(
                            labelText: 'Подкатегория',
                            border: OutlineInputBorder(),
                          ),
                          onChanged: (value) {
                            selectedSubCategory = value;
                          },
                          onSubmitted: (value) {
                            if (value.isNotEmpty && selectedCategory != null) {
                              final exists = transferSubCategories.any((s) =>
                                  s.name == value &&
                                  s.parentName == selectedCategory);
                              if (!exists) {
                                setState(() {
                                  transferSubCategories.add(SubCategory(value,
                                      selectedCategory!, Icons.swap_horiz));
                                });
                              }
                              selectedSubCategory = value;
                            }
                          },
                        );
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
                    final amount = _parseAmount(amountController.text);
                    if (amount <= 0 || fromAccountId == toAccountId) return;

                    if (selectedCategory != null &&
                        selectedCategory!.isNotEmpty) {
                      final exists = transferCategories
                          .any((c) => c.name == selectedCategory);
                      if (!exists) {
                        setState(() {
                          transferCategories.add(
                              Category(selectedCategory!, 'swap', '#2196F3'));
                        });
                      }
                    }

                    if (selectedSubCategory != null &&
                        selectedSubCategory!.isNotEmpty &&
                        selectedCategory != null) {
                      final exists = transferSubCategories.any((s) =>
                          s.name == selectedSubCategory &&
                          s.parentName == selectedCategory);
                      if (!exists) {
                        setState(() {
                          transferSubCategories.add(SubCategory(
                              selectedSubCategory!,
                              selectedCategory!,
                              Icons.swap_horiz));
                        });
                      }
                    }

                    final parsedToAmount =
                        _parseAmount(toAmountController.text);

                    _addTransaction(Transaction(
                      id: DateTime.now().toString(),
                      amount: amount,
                      category: selectedCategory ?? 'Перевод',
                      subCategory: selectedSubCategory,
                      isIncome: false,
                      note: '',
                      date: selectedDate,
                      accountId: fromAccountId,
                      toAccountId: toAccountId,
                      currency: fromCurrency,
                      toAmount: isCrossCurrency && parsedToAmount > 0
                          ? parsedToAmount
                          : null,
                    ));

                    Navigator.pop(context);
                  },
                  child: const Text('Перевести'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showAddAccountDialog() {
    final nameController = TextEditingController();
    final balanceController = TextEditingController();
    final bankController = TextEditingController();
    final creditLimitController = TextEditingController();
    String accountType = 'cash';
    String selectedColor = '#4CAF50';
    String selectedIcon = 'wallet';
    String? selectedIconPath;
    String selectedCurrency = normalizeCurrency(currency);

    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setState) {
            return AlertDialog(
              title: const Text('Добавить счёт'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SegmentedButton(
                      segments: const [
                        ButtonSegment(
                            value: 'cash',
                            label: Text('Наличные'),
                            icon: Icon(Icons.money)),
                        ButtonSegment(
                            value: 'debit',
                            label: Text('Дебетовая'),
                            icon: Icon(Icons.credit_card)),
                        ButtonSegment(
                            value: 'credit',
                            label: Text('Кредитная'),
                            icon: Icon(Icons.credit_score)),
                      ],
                      selected: {accountType},
                      onSelectionChanged: (value) {
                        setState(() {
                          accountType = value.first;
                        });
                      },
                    ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'Валюта счёта: ${currencyName(selectedCurrency)}',
                        style:
                            const TextStyle(fontSize: 12, color: Colors.grey),
                      ),
                    ),
                    const SizedBox(height: 6),
                    SegmentedButton<String>(
                      segments: supportedCurrencies
                          .map((code) => ButtonSegment<String>(
                                value: code,
                                label: Text('${currencySymbol(code)} $code'),
                              ))
                          .toList(),
                      selected: {selectedCurrency},
                      onSelectionChanged: (value) {
                        setState(() {
                          selectedCurrency = value.first;
                        });
                      },
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      controller: nameController,
                      decoration: const InputDecoration(
                          labelText: 'Название', border: OutlineInputBorder()),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: balanceController,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: 'Баланс',
                        prefixText: '${currencySymbol(selectedCurrency)} ',
                        border: const OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: bankController,
                      decoration: const InputDecoration(
                        labelText: 'Банк',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    if (accountType == 'credit') ...[
                      const SizedBox(height: 12),
                      TextField(
                        controller: creditLimitController,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: 'Кредитный лимит',
                          prefixText: '${currencySymbol(selectedCurrency)} ',
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    const Text('Цвет:',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                    Wrap(
                      spacing: 8,
                      children: accountColors.map((color) {
                        return InkWell(
                          onTap: () {
                            setState(() {
                              selectedColor = color['hex']!;
                            });
                          },
                          child: Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: _getColorFromHex(color['hex']!),
                              shape: BoxShape.circle,
                              border: selectedColor == color['hex']
                                  ? Border.all(color: Colors.black, width: 3)
                                  : null,
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 16),
                    const Text('Иконка:',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    const Text('Material:',
                        style: TextStyle(fontSize: 12, color: Colors.grey)),
                    Wrap(
                      spacing: 8,
                      children: accountIcons.map((iconData) {
                        final isSelected = selectedIconPath == null &&
                            selectedIcon == iconData['name'];
                        return InkWell(
                          onTap: () {
                            setState(() {
                              selectedIcon = iconData['name'] as String;
                              selectedIconPath = null;
                            });
                          },
                          child: Container(
                            width: 50,
                            height: 50,
                            decoration: BoxDecoration(
                              color: isSelected
                                  ? Colors.teal.shade100
                                  : Colors.grey.shade100,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(
                              iconData['icon'] as IconData,
                              color: isSelected ? Colors.teal : Colors.grey,
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 16),
                    const Text('Банки:',
                        style: TextStyle(fontSize: 12, color: Colors.grey)),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: bankIcons.map((bank) {
                        final path = bank['path']!;
                        final isSelected = selectedIconPath == path;
                        return InkWell(
                          onTap: () {
                            setState(() {
                              selectedIconPath = path;
                            });
                          },
                          child: Container(
                            width: 50,
                            height: 50,
                            padding: const EdgeInsets.all(6),
                            decoration: BoxDecoration(
                              color: isSelected
                                  ? Colors.teal.shade100
                                  : Colors.grey.shade100,
                              borderRadius: BorderRadius.circular(10),
                              border: isSelected
                                  ? Border.all(color: Colors.teal, width: 2)
                                  : null,
                            ),
                            child: Image.asset(path, fit: BoxFit.contain),
                          ),
                        );
                      }).toList(),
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
                    final balance = _parseAmount(balanceController.text);
                    final bank = bankController.text.trim();
                    final creditLimit =
                        _parseAmount(creditLimitController.text);
                    if (name.isEmpty) return;

                    _addAccount(Account(
                      id: DateTime.now().toString(),
                      name: name,
                      type: accountType,
                      balance: balance,
                      bank: bank,
                      creditLimit: creditLimit,
                      color: selectedColor,
                      icon: selectedIcon,
                      iconPath: selectedIconPath,
                      currency: selectedCurrency,
                    ));
                    Navigator.pop(context);
                  },
                  child: const Text('Сохранить'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showEditAccountDialog(Account account) {
    final nameController = TextEditingController(text: account.name);
    final balanceController =
        TextEditingController(text: account.balance.toStringAsFixed(2));
    final bankController = TextEditingController(text: account.bank);
    final creditLimitController =
        TextEditingController(text: account.creditLimit.toStringAsFixed(2));

    String accountType = account.type;
    String selectedColor = account.color;
    String selectedIcon = account.icon;
    String? selectedIconPath = account.iconPath;
    String selectedCurrency = normalizeCurrency(account.currency);

    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setState) {
            return AlertDialog(
              title: const Text('Редактировать счёт'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SegmentedButton(
                      segments: const [
                        ButtonSegment(
                            value: 'cash',
                            label: Text('Наличные'),
                            icon: Icon(Icons.money)),
                        ButtonSegment(
                            value: 'debit',
                            label: Text('Дебетовая'),
                            icon: Icon(Icons.credit_card)),
                        ButtonSegment(
                            value: 'credit',
                            label: Text('Кредитная'),
                            icon: Icon(Icons.credit_score)),
                      ],
                      selected: {accountType},
                      onSelectionChanged: (value) {
                        setState(() {
                          accountType = value.first;
                        });
                      },
                    ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'Валюта счёта: ${currencyName(selectedCurrency)}',
                        style:
                            const TextStyle(fontSize: 12, color: Colors.grey),
                      ),
                    ),
                    const SizedBox(height: 6),
                    SegmentedButton<String>(
                      segments: supportedCurrencies
                          .map((code) => ButtonSegment<String>(
                                value: code,
                                label: Text('${currencySymbol(code)} $code'),
                              ))
                          .toList(),
                      selected: {selectedCurrency},
                      onSelectionChanged: (value) {
                        setState(() {
                          selectedCurrency = value.first;
                        });
                      },
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      controller: nameController,
                      decoration: const InputDecoration(
                          labelText: 'Название', border: OutlineInputBorder()),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: balanceController,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: 'Баланс',
                        prefixText: '${currencySymbol(selectedCurrency)} ',
                        border: const OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: bankController,
                      decoration: const InputDecoration(
                        labelText: 'Банк',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    if (accountType == 'credit') ...[
                      const SizedBox(height: 12),
                      TextField(
                        controller: creditLimitController,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: 'Кредитный лимит',
                          prefixText: '${currencySymbol(selectedCurrency)} ',
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    const Text('Цвет:',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                    Wrap(
                      spacing: 8,
                      children: accountColors.map((color) {
                        return InkWell(
                          onTap: () {
                            setState(() {
                              selectedColor = color['hex']!;
                            });
                          },
                          child: Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: _getColorFromHex(color['hex']!),
                              shape: BoxShape.circle,
                              border: selectedColor == color['hex']
                                  ? Border.all(color: Colors.black, width: 3)
                                  : null,
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 16),
                    const Text('Иконка:',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    const Text('Material:',
                        style: TextStyle(fontSize: 12, color: Colors.grey)),
                    Wrap(
                      spacing: 8,
                      children: accountIcons.map((iconData) {
                        final isSelected = selectedIconPath == null &&
                            selectedIcon == iconData['name'];
                        return InkWell(
                          onTap: () {
                            setState(() {
                              selectedIcon = iconData['name'] as String;
                              selectedIconPath = null;
                            });
                          },
                          child: Container(
                            width: 50,
                            height: 50,
                            decoration: BoxDecoration(
                              color: isSelected
                                  ? Colors.teal.shade100
                                  : Colors.grey.shade100,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(
                              iconData['icon'] as IconData,
                              color: isSelected ? Colors.teal : Colors.grey,
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 16),
                    const Text('Банки:',
                        style: TextStyle(fontSize: 12, color: Colors.grey)),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: bankIcons.map((bank) {
                        final path = bank['path']!;
                        final isSelected = selectedIconPath == path;
                        return InkWell(
                          onTap: () {
                            setState(() {
                              selectedIconPath = path;
                            });
                          },
                          child: Container(
                            width: 50,
                            height: 50,
                            padding: const EdgeInsets.all(6),
                            decoration: BoxDecoration(
                              color: isSelected
                                  ? Colors.teal.shade100
                                  : Colors.grey.shade100,
                              borderRadius: BorderRadius.circular(10),
                              border: isSelected
                                  ? Border.all(color: Colors.teal, width: 2)
                                  : null,
                            ),
                            child: Image.asset(path, fit: BoxFit.contain),
                          ),
                        );
                      }).toList(),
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
                    final balance = _parseAmount(balanceController.text);
                    final bank = bankController.text.trim();
                    final creditLimit =
                        _parseAmount(creditLimitController.text);
                    if (name.isEmpty) return;

                    final updatedAccount = Account(
                      id: account.id,
                      name: name,
                      type: accountType,
                      balance: balance,
                      bank: bank,
                      creditLimit: creditLimit,
                      color: selectedColor,
                      icon: selectedIcon,
                      iconPath: selectedIconPath,
                      order: account.order,
                      currency: selectedCurrency,
                    );

                    _updateAccount(account, updatedAccount);
                    Navigator.pop(context);
                  },
                  child: const Text('Сохранить'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  // Транзакции
  void _addTransaction(Transaction t) {
    setState(() {
      transactions.add(t);
      transactions.sort((a, b) => b.date.compareTo(a.date));

      if (t.isTransfer) {
        _updateAccountBalance(t.accountId, -t.amount);
        _updateAccountBalance(t.toAccountId!, t.effectiveToAmount);
      } else {
        _updateAccountBalance(t.accountId, t.isIncome ? t.amount : -t.amount);
      }

      widget.storageService.saveTransactions(transactions);
      widget.storageService.saveAccounts(accounts);
    });
    _saveToFirebase();
  }

  void _updateTransaction(Transaction oldT, Transaction newT) {
    setState(() {
      // 1. Отменить старую операцию
      if (oldT.isTransfer) {
        _updateAccountBalance(oldT.accountId, oldT.amount);
        if (oldT.toAccountId != null) {
          _updateAccountBalance(oldT.toAccountId!, -oldT.effectiveToAmount);
        }
      } else {
        _updateAccountBalance(
            oldT.accountId, oldT.isIncome ? -oldT.amount : oldT.amount);
      }

      // 2. Применить новую операцию
      if (newT.isTransfer) {
        _updateAccountBalance(newT.accountId, -newT.amount);
        if (newT.toAccountId != null) {
          _updateAccountBalance(newT.toAccountId!, newT.effectiveToAmount);
        }
      } else {
        _updateAccountBalance(
            newT.accountId, newT.isIncome ? newT.amount : -newT.amount);
      }

      // 3. Заменить запись в списке
      int index = transactions.indexWhere((t) => t.id == oldT.id);
      if (index != -1) {
        transactions[index] = newT;
      }

      widget.storageService.saveTransactions(transactions);
      widget.storageService.saveAccounts(accounts);
    });
    _saveToFirebase();
  }

  void _deleteTransaction(Transaction t) {
    setState(() {
      transactions.removeWhere((x) => x.id == t.id);

      if (t.isTransfer) {
        _updateAccountBalance(t.accountId, t.amount);
        if (t.toAccountId != null) {
          _updateAccountBalance(t.toAccountId!, -t.effectiveToAmount);
        }
      } else {
        _updateAccountBalance(t.accountId, t.isIncome ? -t.amount : t.amount);
      }

      widget.storageService.saveTransactions(transactions);
      widget.storageService.saveAccounts(accounts);
    });
    _saveToFirebase();
  }

  // Счета
  void _addAccount(Account a) {
    setState(() {
      accounts.add(a);
      widget.storageService.saveAccounts(accounts);
    });
    _saveToFirebase();
  }

  void _updateAccount(Account oldA, Account newA) {
    setState(() {
      int index = accounts.indexWhere((a) => a.id == oldA.id);
      if (index != -1) {
        accounts[index] = newA;
      }
      widget.storageService.saveAccounts(accounts);
    });
    _saveToFirebase();
  }

  void _reorderAccounts(List<Account> reordered) {
    setState(() {
      accounts = reordered;
      widget.storageService.saveAccounts(accounts);
    });
    _saveToFirebase();
  }

  void _deleteAccount(Account a) {
    setState(() {
      accounts.removeWhere((x) => x.id == a.id);
      transactions
          .removeWhere((t) => t.accountId == a.id || t.toAccountId == a.id);
      widget.storageService.saveAccounts(accounts);
      widget.storageService.saveTransactions(transactions);
    });
    _saveToFirebase();
  }

  void _updateAccountBalance(String accountId, double delta) {
    int index = accounts.indexWhere((a) => a.id == accountId);
    if (index != -1) {
      accounts[index] =
          accounts[index].copyWith(balance: accounts[index].balance + delta);
    }
  }

  // Категории
  void _addExpenseCategory(Category c) {
    setState(() {
      expenseCategories.add(c);
      widget.storageService.saveExpenseCategories(expenseCategories);
    });
    _saveToFirebase();
  }

  void _updateExpenseCategory(Category oldC, Category newC) {
    setState(() {
      final index = expenseCategories.indexWhere((c) => c.name == oldC.name);
      if (index != -1) {
        expenseCategories[index] = newC;
      }
      widget.storageService.saveExpenseCategories(expenseCategories);
    });
    _saveToFirebase();
  }

  void _updateIncomeCategory(Category oldC, Category newC) {
    setState(() {
      final index = incomeCategories.indexWhere((c) => c.name == oldC.name);
      if (index != -1) {
        incomeCategories[index] = newC;
      }
      widget.storageService.saveIncomeCategories(incomeCategories);
    });
    _saveToFirebase();
  }

  void _addIncomeCategory(Category c) {
    setState(() {
      incomeCategories.add(c);
      widget.storageService.saveIncomeCategories(incomeCategories);
    });
    _saveToFirebase();
  }

  void _deleteExpenseCategory(Category c) {
    setState(() {
      expenseCategories.removeWhere((x) => x.name == c.name);
      widget.storageService.saveExpenseCategories(expenseCategories);
    });
    _saveToFirebase();
  }

  void _deleteIncomeCategory(Category c) {
    setState(() {
      incomeCategories.removeWhere((x) => x.name == c.name);
      widget.storageService.saveIncomeCategories(incomeCategories);
    });
    _saveToFirebase();
  }

  void _addTransferCategory(Category c) {
    setState(() {
      transferCategories.add(c);
      widget.storageService.setString('transfer_categories',
          jsonEncode(transferCategories.map((c) => c.toJson()).toList()));
    });
    _saveToFirebase();
  }

  void _deleteTransferCategory(Category c) {
    setState(() {
      transferCategories.removeWhere((x) => x.name == c.name);
      widget.storageService.setString('transfer_categories',
          jsonEncode(transferCategories.map((c) => c.toJson()).toList()));
    });
    _saveToFirebase();
  }

  void _addTransferSubCategory(SubCategory s) {
    setState(() {
      transferSubCategories.add(s);
    });
    widget.storageService.setString(
      'transfer_subcategories',
      jsonEncode(transferSubCategories.map((e) => e.toJson()).toList()),
    );
    _saveToFirebase();
  }

  void _deleteTransferSubCategory(SubCategory s) {
    setState(() {
      transferSubCategories
          .removeWhere((x) => x.name == s.name && x.parentName == s.parentName);
    });
    widget.storageService.setString(
      'transfer_subcategories',
      jsonEncode(transferSubCategories.map((e) => e.toJson()).toList()),
    );
    _saveToFirebase();
  }

  void _addExpenseSubCategory(SubCategory s) {
    setState(() {
      expenseSubCategories.add(s);
      widget.storageService.saveExpenseSubCategories(expenseSubCategories);
    });
  }

  void _addIncomeSubCategory(SubCategory s) {
    setState(() {
      incomeSubCategories.add(s);
      widget.storageService.saveIncomeSubCategories(incomeSubCategories);
    });
  }

  void _deleteExpenseSubCategory(SubCategory s) {
    setState(() {
      expenseSubCategories
          .removeWhere((x) => x.name == s.name && x.parentName == s.parentName);
      widget.storageService.saveExpenseSubCategories(expenseSubCategories);
    });
  }

  void _deleteIncomeSubCategory(SubCategory s) {
    setState(() {
      incomeSubCategories
          .removeWhere((x) => x.name == s.name && x.parentName == s.parentName);
      widget.storageService.saveIncomeSubCategories(incomeSubCategories);
    });
  }

  void _addPayment(Payment p) {
    setState(() {
      payments.add(p);
      widget.storageService.savePayments(payments);
    });
    _saveToFirebase();
  }

  void _updatePayment(Payment oldP, Payment newP) {
    setState(() {
      int index = payments.indexWhere((p) => p.id == oldP.id);
      if (index != -1) {
        payments[index] = newP;
      }
      widget.storageService.savePayments(payments);
    });
    _saveToFirebase();
  }

  void _rollbackPaidPayment(Payment payment) {
    if (payment.status != 'paid') return;

    if (payment.isIncome) {
      final toIndex = accounts.indexWhere((a) => a.id == payment.toAccountId);
      if (toIndex != -1) {
        accounts[toIndex] = accounts[toIndex].copyWith(
          balance: accounts[toIndex].balance - payment.effectiveToAmount,
        );
      }
    } else {
      final isTransfer = payment.toAccountId.isNotEmpty &&
          payment.fromAccountId != payment.toAccountId;

      if (isTransfer) {
        final fromIndex =
            accounts.indexWhere((a) => a.id == payment.fromAccountId);
        if (fromIndex != -1) {
          accounts[fromIndex] = accounts[fromIndex].copyWith(
            balance: accounts[fromIndex].balance + payment.amount,
          );
        }
        final toIndex = accounts.indexWhere((a) => a.id == payment.toAccountId);
        if (toIndex != -1) {
          accounts[toIndex] = accounts[toIndex].copyWith(
            balance: accounts[toIndex].balance - payment.effectiveToAmount,
          );
        }
      } else {
        final fromIndex =
            accounts.indexWhere((a) => a.id == payment.fromAccountId);
        if (fromIndex != -1) {
          accounts[fromIndex] = accounts[fromIndex].copyWith(
            balance: accounts[fromIndex].balance + payment.amount,
          );
        }
      }
    }

    if (payment.transactionId != null) {
      transactions.removeWhere((t) => t.id == payment.transactionId);
    } else if (payment.paidAt != null) {
      final paidDate = payment.paidAt!;
      final targetAccountId =
          payment.isIncome ? payment.toAccountId : payment.fromAccountId;
      final index = transactions.indexWhere((t) {
        final dateDiff = t.date.difference(paidDate).inMinutes.abs();
        return (t.amount == payment.amount ||
                t.amount == payment.effectiveToAmount) &&
            t.accountId == targetAccountId &&
            t.note.startsWith(payment.name) &&
            dateDiff <= 5;
      });
      if (index != -1) {
        transactions.removeAt(index);
      }
    }
  }

  void _deletePayment(Payment p) {
    setState(() {
      if (p.status == 'paid') {
        _rollbackPaidPayment(p);
        widget.storageService.saveAccounts(accounts);
        widget.storageService.saveTransactions(transactions);
      }
      payments.removeWhere((x) => x.id == p.id);
      widget.storageService.savePayments(payments);
    });
    _saveToFirebase();
  }

  void _deletePayments(List<Payment> list) {
    final ids = list.map((p) => p.id).toSet();
    setState(() {
      bool hadPaid = false;
      for (final p in list) {
        if (p.status == 'paid') {
          _rollbackPaidPayment(p);
          hadPaid = true;
        }
      }
      if (hadPaid) {
        widget.storageService.saveAccounts(accounts);
        widget.storageService.saveTransactions(transactions);
      }
      payments.removeWhere((x) => ids.contains(x.id));
      widget.storageService.savePayments(payments);
    });
    _saveToFirebase();
  }

  void _onPayNow(Payment payment) {
    // ⭐ Защита от двойного нажатия
    if (_isPayNowBusy) return;
    final stored = payments.firstWhere(
      (p) => p.id == payment.id,
      orElse: () => payment,
    );
    if (payment.status == 'paid' || stored.status == 'paid') return;

    _isPayNowBusy = true;
    try {
      _processPaymentNow(payment);
    } finally {
      _isPayNowBusy = false;
    }
  }

  void _processPaymentNow(Payment payment) {
    // ⭐ ДОХОД: только зачисление
    if (payment.isIncome) {
      final toAccount = accounts.firstWhere(
        (a) => a.id == payment.toAccountId,
        orElse: () => throw Exception('Счёт зачисления не найден'),
      );

      final transactionId = DateTime.now().millisecondsSinceEpoch.toString();

      final updatedTo = toAccount.copyWith(
        balance: toAccount.balance + payment.effectiveToAmount,
      );

      final updatedPayment = payment.copyWith(
        status: 'paid',
        paidAt: DateTime.now(),
        transactionId: transactionId,
      );

      final transaction = Transaction(
        id: transactionId,
        amount: payment.effectiveToAmount,
        category: payment.category,
        isIncome: true,
        note: '${payment.name} (автоматическое зачисление)',
        date: DateTime.now(),
        accountId: payment.toAccountId,
        toAccountId: null,
        currency: toAccount.currency,
      );

      setState(() {
        final paymentIndex = payments.indexWhere((p) => p.id == payment.id);
        if (paymentIndex != -1) {
          payments[paymentIndex] = updatedPayment;
        }

        final toIndex = accounts.indexWhere((a) => a.id == toAccount.id);
        if (toIndex != -1) {
          accounts[toIndex] = updatedTo;
        }

        transactions.insert(0, transaction);

        widget.storageService.savePayments(payments);
        widget.storageService.saveAccounts(accounts);
        widget.storageService.saveTransactions(transactions);
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Доход "${payment.name}" успешно зачислен!'),
          backgroundColor: Colors.green,
        ),
      );
      _saveToFirebase();
      _checkPaymentNotifications();
      return;
    }

    final isTransfer = payment.toAccountId.isNotEmpty &&
        payment.fromAccountId != payment.toAccountId;

    if (isTransfer) {
      // ⭐ ПЕРЕВОД: списываем с одного, зачисляем на другой
      final fromAccount = accounts.firstWhere(
        (a) => a.id == payment.fromAccountId,
        orElse: () => throw Exception('Счёт списания не найден'),
      );
      final toAccount = accounts.firstWhere(
        (a) => a.id == payment.toAccountId,
        orElse: () => throw Exception('Счёт пополнения не найден'),
      );

      if (fromAccount.balance < payment.amount) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content:
                Text('Недостаточно средств на счету "${fromAccount.name}"'),
            backgroundColor: Colors.red,
          ),
        );
        return;
      }

      final transactionId = DateTime.now().millisecondsSinceEpoch.toString();

      final updatedFrom = fromAccount.copyWith(
        balance: fromAccount.balance - payment.amount,
      );
      final updatedTo = toAccount.copyWith(
        balance: toAccount.balance + payment.effectiveToAmount,
      );

      final updatedPayment = payment.copyWith(
        status: 'paid',
        paidAt: DateTime.now(),
        transactionId: transactionId,
      );

      final transaction = Transaction(
        id: transactionId,
        amount: payment.amount,
        category: payment.category,
        isIncome: false,
        note: '${payment.name} (перевод)',
        date: DateTime.now(),
        accountId: payment.fromAccountId,
        toAccountId: payment.toAccountId,
        currency: fromAccount.currency,
        toAmount: payment.toAmount,
      );

      setState(() {
        final paymentIndex = payments.indexWhere((p) => p.id == payment.id);
        if (paymentIndex != -1) {
          payments[paymentIndex] = updatedPayment;
        }

        final fromIndex = accounts.indexWhere((a) => a.id == fromAccount.id);
        if (fromIndex != -1) {
          accounts[fromIndex] = updatedFrom;
        }
        final toIndex = accounts.indexWhere((a) => a.id == toAccount.id);
        if (toIndex != -1) {
          accounts[toIndex] = updatedTo;
        }

        transactions.insert(0, transaction);

        widget.storageService.savePayments(payments);
        widget.storageService.saveAccounts(accounts);
        widget.storageService.saveTransactions(transactions);
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Перевод "${payment.name}" выполнен!'),
          backgroundColor: Colors.green,
        ),
      );
      _saveToFirebase();
      _checkPaymentNotifications();
      return;
    }

    // ⭐ УСЛУГА (обычный расход): просто списываем
    final fromAccount = accounts.firstWhere(
      (a) => a.id == payment.fromAccountId,
      orElse: () => throw Exception('Счёт списания не найден'),
    );

    if (fromAccount.balance < payment.amount) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Недостаточно средств на счету "${fromAccount.name}"'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    final transactionId = DateTime.now().millisecondsSinceEpoch.toString();

    final updatedFrom = fromAccount.copyWith(
      balance: fromAccount.balance - payment.amount,
    );

    final updatedPayment = payment.copyWith(
      status: 'paid',
      paidAt: DateTime.now(),
      transactionId: transactionId,
    );

    final transaction = Transaction(
      id: transactionId,
      amount: payment.amount,
      category: payment.category,
      isIncome: false,
      note: '${payment.name} (автоматическое списание)',
      date: DateTime.now(),
      accountId: payment.fromAccountId,
      toAccountId: null,
      currency: fromAccount.currency,
    );

    setState(() {
      final paymentIndex = payments.indexWhere((p) => p.id == payment.id);
      if (paymentIndex != -1) {
        payments[paymentIndex] = updatedPayment;
      }

      final fromIndex = accounts.indexWhere((a) => a.id == fromAccount.id);
      if (fromIndex != -1) {
        accounts[fromIndex] = updatedFrom;
      }

      transactions.insert(0, transaction);

      widget.storageService.savePayments(payments);
      widget.storageService.saveAccounts(accounts);
      widget.storageService.saveTransactions(transactions);
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Платёж "${payment.name}" успешно списан!'),
        backgroundColor: Colors.green,
      ),
    );
    _saveToFirebase();
    _checkPaymentNotifications();
  }

  void _cancelPayment(Payment payment) {
    if (payment.status != 'paid') return;

    setState(() {
      _rollbackPaidPayment(payment);

      final paymentIndex = payments.indexWhere((p) => p.id == payment.id);
      if (paymentIndex != -1) {
        payments[paymentIndex] = payment.copyWith(
          status: 'pending',
          paidAt: null,
        );
      }

      widget.storageService.savePayments(payments);
      widget.storageService.saveAccounts(accounts);
      widget.storageService.saveTransactions(transactions);
    });

    _saveToFirebase();

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Оплата "${payment.name}" отменена'),
        backgroundColor: Colors.orange,
      ),
    );
  }

  // ⭐ СОХРАНЕНИЕ В FIREBASE
  // Debounce ~600 мс: серия правок даёт одну выгрузку, без гонки delay-ов.
  void _saveToFirebase() {
    widget.storageService.setString('has_unsynced_changes', 'true');
    _syncDebounceTimer?.cancel();
    _syncDebounceTimer =
        Timer(const Duration(milliseconds: 600), _runFirebaseSave);
  }

  Future<void> _runFirebaseSave() async {
    if (_isSaving) {
      // Во время сохранения пришли новые правки — повторим после завершения.
      _saveAgain = true;
      return;
    }
    _isSaving = true;
    bool ok = false;
    try {
      ok = await widget.backupService.saveToFirebase();
    } catch (e) {
      debugPrint('❌ Ошибка сохранения в Firebase: $e');
    } finally {
      _isSaving = false;
    }

    // Флаг снимаем только при успешной выгрузке и если новых правок нет.
    if (ok && !_saveAgain) {
      widget.storageService.setString('has_unsynced_changes', 'false');
    }

    if (_saveAgain) {
      _saveAgain = false;
      _syncDebounceTimer?.cancel();
      _syncDebounceTimer =
          Timer(const Duration(milliseconds: 600), _runFirebaseSave);
    }
  }

  // Настройки
  void _changeCurrency(String c) {
    final code = normalizeCurrency(c);
    setState(() {
      currency = code;
      widget.storageService.setCurrency(code);
    });
  }

  void _changeNotifications(bool value) {
    setState(() {
      showNotifications = value;
      widget.storageService.setShowNotifications(value);
    });
  }

  void _clearAll() {
    setState(() {
      accounts = [
        Account(
            id: '1',
            name: 'Наличные',
            type: 'cash',
            balance: 0,
            color: '#4CAF50',
            icon: 'cash',
            currency: currency),
      ];
      transactions = [];
      payments = [];
      widget.storageService.clearAll();
      widget.storageService.saveAccounts(accounts);
    });
    _saveToFirebase();
  }

  void _showCalculator(TextEditingController controller) {
    showDialog(
      context: context,
      builder: (context) {
        final calcController = TextEditingController();
        String result = '';

        return StatefulBuilder(
          builder: (context, setState) {
            return AlertDialog(
              title: const Text('Калькулятор'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: calcController,
                    autofocus: true,
                    keyboardType: TextInputType.text,
                    onChanged: (val) {
                      setState(() {
                        final s = _calculateSum(val);
                        result = s == s.roundToDouble()
                            ? s.toInt().toString()
                            : s.toString();
                      });
                    },
                    decoration: const InputDecoration(
                      hintText: 'Например: 100+50+25',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text('Результат: $result',
                      style: const TextStyle(
                          fontSize: 18, fontWeight: FontWeight.bold)),
                ],
              ),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Отмена')),
                ElevatedButton(
                  onPressed: () {
                    final sum = _calculateSum(calcController.text);
                    controller.text = sum.toString();
                    Navigator.pop(context);
                  },
                  child: const Text('Вставить'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  double _calculateSum(String input) {
    try {
      final parts = input.split('+');
      double sum = 0;
      for (var part in parts) {
        sum += double.tryParse(part.trim().replaceAll(',', '.')) ?? 0;
      }
      return sum;
    } catch (e) {
      return double.tryParse(input) ?? 0;
    }
  }

  /// Выбор способа прикрепления чека и разбор QR (камера / вставка текста).
  Future<ReceiptData?> _pickReceiptQr(BuildContext dialogContext) async {
    // Windows Desktop: mobile_scanner не поддерживает платформу, поэтому
    // камеру не предлагаем — сразу открываем ввод текста QR.
    if (_isWindows) {
      final qrText = await _askQrText(dialogContext);
      if (qrText == null || qrText.trim().isEmpty) return null;
      return ScannerService().parseReceipt(qrText.trim());
    }

    final method = await showDialog<String>(
      context: dialogContext,
      builder: (choiceContext) => AlertDialog(
        title: const Text('Прикрепить чек'),
        content: const Text(
            'Отсканируйте QR-код с чека камерой или вставьте его текст. '
            'Список товаров загружается при заданном токене API в настройках.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(choiceContext),
            child: const Text('Отмена'),
          ),
          TextButton.icon(
            onPressed: () => Navigator.pop(choiceContext, 'text'),
            icon: const Icon(Icons.paste, size: 18),
            label: const Text('Вставить текст'),
          ),
          ElevatedButton.icon(
            onPressed: () => Navigator.pop(choiceContext, 'camera'),
            icon: const Icon(Icons.qr_code_scanner, size: 18),
            label: const Text('Камера'),
          ),
        ],
      ),
    );
    if (method == null) return null;

    String? qr;
    if (method == 'camera') {
      if (!mounted) return null;
      qr = await Navigator.push<String>(
        context,
        MaterialPageRoute(builder: (routeContext) => const ScannerScreen()),
      );
    } else {
      if (!dialogContext.mounted) return null;
      qr = await _askQrText(dialogContext);
    }
    if (qr == null || qr.trim().isEmpty) return null;
    return ScannerService().parseReceipt(qr.trim());
  }

  Future<String?> _askQrText(BuildContext dialogContext) async {
    final controller = TextEditingController();
    final result = await showDialog<String>(
      context: dialogContext,
      builder: (inputContext) => AlertDialog(
        title: const Text('QR-код чека'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: 3,
          decoration: const InputDecoration(
            labelText: 'Текст QR',
            hintText: 't=20240115T1830&s=1250.50&fn=...&i=...&fp=...&n=1',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(inputContext),
            child: const Text('Отмена'),
          ),
          ElevatedButton(
            onPressed: () {
              final text = controller.text.trim();
              Navigator.pop(inputContext, text.isEmpty ? null : text);
            },
            child: const Text('Прикрепить'),
          ),
        ],
      ),
    );
    controller.dispose();
    return result;
  }

  /// Реквизиты чека одной строкой (когда позиции не загружены).
  String _receiptRequisitesText(ReceiptData receipt) {
    final parts = <String>[];
    if ((receipt.fn ?? '').isNotEmpty) parts.add('ФН ${receipt.fn}');
    if ((receipt.fd ?? '').isNotEmpty) parts.add('ФД ${receipt.fd}');
    if (parts.isEmpty) return 'Реквизиты чека';
    return parts.join(' · ');
  }

  /// Открывает список распознанных SMS и подставляет выбранную операцию.
  Future<void> _pickFromSms({
    required BuildContext dialogContext,
    required String accountCurrency,
    required ValueChanged<ParsedSms> onPicked,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    final service = SmsParserService();

    final granted = await service.ensurePermissions();
    if (!granted) {
      messenger.showSnackBar(const SnackBar(
        content: Text('Нет доступа к SMS — разрешите чтение в настройках'),
      ));
      return;
    }

    final items = await service.query(limit: 50);
    if (items.isEmpty) {
      messenger.showSnackBar(const SnackBar(
        content: Text('SMS с суммой операции не найдены'),
      ));
      return;
    }
    if (!mounted || !dialogContext.mounted) return;

    final picked = await showModalBottomSheet<ParsedSms>(
      context: dialogContext,
      isScrollControlled: true,
      builder: (sheetContext) => _SmsPickerSheet(
        items: items,
        currency: accountCurrency,
      ),
    );
    if (picked == null) return;
    onPicked(picked);
  }

  /// Открывает список перехваченных push-уведомлений и подставляет операцию.
  ///
  /// [isTransfer] — выбор из push для диалога перевода: направление операции
  /// (isIncome) не применяется, счёт банка становится отправителем только при
  /// списании. Счёт-получатель диалог перевода оставляет пользователю.
  Future<void> _pickFromPush({
    required BuildContext dialogContext,
    required String accountCurrency,
    required ValueChanged<PickedPush> onPicked,
    bool isTransfer = false,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    final service = PushListenerService.instance;

    if (!service.isSupported) {
      messenger.showSnackBar(const SnackBar(
        content: Text('Перехват уведомлений доступен только на Android'),
      ));
      return;
    }

    // Забираем буфер, накопленный нативным слушателем: пользователь мог
    // открыть диалог сразу после прихода уведомления.
    await service.drainNativeRawPushes();

    final items = await service.load();
    if (items.isEmpty) {
      messenger.showSnackBar(const SnackBar(
        content: Text(
            'Перехваченных уведомлений нет — включите перехват в Настройках'),
      ));
      return;
    }
    if (!mounted || !dialogContext.mounted) return;

    final picked = await showModalBottomSheet<PushEvent>(
      context: dialogContext,
      isScrollControlled: true,
      builder: (sheetContext) => _PushPickerSheet(
        items: items,
        currency: accountCurrency,
      ),
    );
    if (picked == null) return;

    final resolved =
        await BankAccountResolver.instance.resolve(picked.packageName);
    // Перевод: push о зачислении — счёт банка получатель, а не отправитель,
    // поэтому отправителя не подставляем (пользователь выберет вручную).
    final String? accountId =
        (isTransfer && picked.isIncome) ? null : resolved.accountId;
    onPicked(PickedPush(
      event: picked,
      resolved: ResolvedAccount(
        accountId: accountId,
        alternatives: resolved.alternatives,
        candidates: resolved.candidates,
      ),
    ));
  }

  /// Сумма для поля ввода: без лишних нулей (1250 вместо 1250.0).
  String _formatAmountForInput(double value) {
    return value == value.roundToDouble()
        ? value.toInt().toString()
        : value.toString();
  }

  void _hideKeyboard() {
    SystemChannels.textInput.invokeMethod('TextInput.hide');
  }

  double _parseAmount(String text) {
    return _calculateSum(text);
  }

  Color _getColorFromHex(String hexColor) {
    hexColor = hexColor.replaceAll('#', '');
    return Color(int.parse('FF$hexColor', radix: 16));
  }
}

/// Выбранная операция из push + подобранный счёт.
class PickedPush {
  /// Операция из уведомления.
  final PushEvent event;

  /// Подобранный счёт и альтернативы.
  final ResolvedAccount resolved;

  const PickedPush({required this.event, required this.resolved});
}

/// Список операций, распознанных из push-уведомлений банков.
class _PushPickerSheet extends StatelessWidget {
  final List<PushEvent> items;
  final String currency;

  const _PushPickerSheet({required this.items, required this.currency});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.75,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Операции из уведомлений',
                      style:
                          TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: items.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (context, index) {
                  final item = items[index];
                  final color = item.isIncome ? Colors.green : Colors.red;
                  return ListTile(
                    // У банка, добавленного вручную, локальной иконки может
                    // не быть — BankIcon подтянет родную иконку приложения
                    // по packageName (или покажет Icons.account_balance).
                    leading: BankIcon(
                      iconPath: item.iconPath,
                      packageName: item.packageName,
                    ),
                    title: Text(
                      '${item.isIncome ? '+' : '-'}'
                      '${formatMoney(item.amount, currency)}',
                      style:
                          TextStyle(color: color, fontWeight: FontWeight.bold),
                    ),
                    subtitle: Text(
                      '${item.bankName} · '
                      '${item.raw.isNotEmpty ? item.raw : item.note}',
                      maxLines: 5,
                      overflow: TextOverflow.ellipsis,
                      softWrap: true,
                    ),
                    trailing: Text(
                      '${item.date.day}.${item.date.month}.${item.date.year}',
                      style: const TextStyle(fontSize: 12),
                    ),
                    onTap: () => Navigator.pop(context, item),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Список SMS, из которых удалось распознать операцию.
class _SmsPickerSheet extends StatelessWidget {
  final List<ParsedSms> items;
  final String currency;

  const _SmsPickerSheet({required this.items, required this.currency});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.75,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 8, 8),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Операции из SMS',
                      style:
                          TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: items.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (context, index) {
                  final item = items[index];
                  final color = item.isIncome ? Colors.green : Colors.red;
                  return ListTile(
                    leading: Icon(
                      item.isIncome ? Icons.south_west : Icons.north_east,
                      color: color,
                    ),
                    title: Text(
                      '${item.isIncome ? '+' : '-'}'
                      '${formatMoney(item.amount, currency)}',
                      style:
                          TextStyle(color: color, fontWeight: FontWeight.bold),
                    ),
                    subtitle: Text(
                      item.note,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: Text(
                      '${item.date.day}.${item.date.month}.${item.date.year}',
                      style: const TextStyle(fontSize: 12),
                    ),
                    onTap: () => Navigator.pop(context, item),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
