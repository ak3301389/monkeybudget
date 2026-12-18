import 'dart:convert';
import 'package:flutter/foundation.dart'
    show debugPrint, defaultTargetPlatform, kIsWeb, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_selector/file_selector.dart';
import 'package:file_picker/file_picker.dart';
import '../models.dart';
import '../services/backup_service.dart';
import '../services/bank_account_resolver.dart';
import '../services/bank_registry_service.dart';
import '../services/push_listener_service.dart';
import '../services/scanner_service.dart';
import '../services/storage_service.dart';
import '../services/update_service.dart';
import '../utils/money.dart';
import '../widgets/bank_icon.dart';
import '../widgets/update_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:local_auth/local_auth.dart';
import 'package:local_auth_android/local_auth_android.dart';

class SettingsScreen extends StatefulWidget {
  final StorageService storageService;
  final BackupService backupService;
  final String currency;
  final bool showNotifications;
  final Function(String) onCurrencyChanged;
  final Function(bool) onNotificationsChanged;
  final Function() onClearAll;

  const SettingsScreen({
    super.key,
    required this.storageService,
    required this.backupService,
    required this.currency,
    required this.showNotifications,
    required this.onCurrencyChanged,
    required this.onNotificationsChanged,
    required this.onClearAll,
  });

  @override
  _SettingsScreenState createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen>
    with WidgetsBindingObserver {
  bool _isBusy = false;

  /// Флаг проверки обновлений из пункта «Проверить обновления».
  bool _updateChecking = false;

  String _version = '';
  String? _userEmail;

  /// Перехват push-уведомлений банков.
  bool _pushEnabled = false;
  bool _pushPermission = false;
  bool _pushBusy = false;
  int _pushCount = 0;
  int _debugCount = 0;
  Set<String> _enabledBanks = {};

  /// Банки для перехвата из реестра (prefs['user_banks']).
  List<BankConfig> _banks = const [];

  /// Токен API проверки чеков (prefs['receipt_api_token']).
  String _receiptToken = '';

  /// Защита входа: PIN-код (prefs['pin_code']) и биометрия
  /// (prefs['biometric_enabled']).
  bool _pinSet = false;
  bool _biometricEnabled = false;

  /// Блокировка повторного нажатия на переключатель биометрии,
  /// пока идёт системный запрос отпечатка/лица.
  bool _biometricBusy = false;

  /// Плагин локальной аутентификации (отпечаток/лицо).
  final LocalAuthentication _localAuth = LocalAuthentication();

  PushListenerService get _push => PushListenerService.instance;

  /// Перехват push, банки и биометрия доступны только на Android.
  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  void initState() {
    super.initState();
    _isBusy = false;
    WidgetsBinding.instance.addObserver(this);
    _loadVersion();
    _checkAuth();
    _loadPushState();
    _loadSecurityState();
    _loadReceiptToken();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Возврат из системных настроек доступа к уведомлениям.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    _refreshPushAfterSettings();
  }

  /// Обновляет статус доступа и запускает слушатель, если он включён.
  Future<void> _refreshPushAfterSettings() async {
    if (!mounted) return;
    await _loadPushState();
    if (!_pushEnabled || !_pushPermission) return;
    await _push.listen();
  }

  /// Читает состояние перехвата уведомлений из prefs.
  Future<void> _loadPushState() async {
    // Перехват push есть только на Android — на других платформах секция
    // скрыта, состояние не читаем.
    if (!_isAndroid) return;
    final enabled = await _push.isListeningEnabled();
    final permission = await _push.hasPermission();
    final banks = await _push.enabledBanks();
    final registry = await BankRegistryService.instance.load();
    final events = await _push.load();
    final debugEntries = await _push.loadDebug();
    if (!mounted) return;
    setState(() {
      _pushEnabled = enabled;
      _pushPermission = permission;
      _enabledBanks = banks;
      _banks = registry;
      _pushCount = events.length;
      _debugCount = debugEntries.length;
    });
  }

  /// Включает/выключает слушатель уведомлений.
  Future<void> _togglePushListener(bool value) async {
    final messenger = ScaffoldMessenger.of(context);
    if (kIsWeb || !_push.isSupported) {
      messenger.showSnackBar(const SnackBar(
        content: Text('Перехват уведомлений доступен только на Android'),
      ));
      return;
    }
    setState(() => _pushBusy = true);
    if (value) {
      if (!await _push.hasPermission()) {
        await _push.ensurePermission();
        messenger.showSnackBar(const SnackBar(
          content:
              Text('Разрешите «Бухгалтерии» доступ к уведомлениям и вернитесь'),
        ));
        if (!mounted) return;
        setState(() => _pushBusy = false);
        await _loadPushState();
        return;
      }
      await _push.listen();
    } else {
      await _push.stop();
    }
    if (!mounted) return;
    setState(() => _pushBusy = false);
    await _loadPushState();
  }

  /// Открывает системные настройки доступа к уведомлениям.
  Future<void> _openNotificationAccess() async {
    final messenger = ScaffoldMessenger.of(context);
    final granted = await _push.ensurePermission();
    if (!granted) {
      messenger.showSnackBar(const SnackBar(
        content: Text(
            'Включите «Бухгалтерия» в списке приложений с доступом к уведомлениям'),
      ));
    }
    if (!mounted) return;
    await _loadPushState();
  }

  /// Переключает перехват по конкретному банку.
  Future<void> _toggleBank(String packageName, bool value) async {
    await _push.setBankEnabled(packageName, value);
    if (!mounted) return;
    setState(() {
      _enabledBanks = value
          ? {..._enabledBanks, packageName}
          : _enabledBanks.where((pkg) => pkg != packageName).toSet();
    });
  }

  /// Банк из реестра по packageName (null — пакет не настроен).
  BankConfig? _bankByPackage(String packageName) {
    for (final bank in _banks) {
      if (bank.packageName == packageName) return bank;
    }
    return null;
  }

  /// Показывает список перехваченных уведомлений.
  Future<void> _showPushEvents() async {
    var events = await _push.load();
    if (!mounted) return;
    if (events.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Перехваченных уведомлений пока нет'),
      ));
      return;
    }

    final currency = widget.currency;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(sheetContext).size.height * 0.8,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Накопленные уведомления (${events.length})',
                          style: const TextStyle(
                              fontSize: 16, fontWeight: FontWeight.bold),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () async {
                          await _push.clear();
                          if (!sheetContext.mounted) return;
                          Navigator.pop(sheetContext);
                          setSheetState(() => events = []);
                        },
                        icon: const Icon(Icons.delete_outline, size: 18),
                        label: const Text('Очистить'),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: events.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (context, index) {
                      final event = events[index];
                      final color = event.isIncome ? Colors.green : Colors.red;
                      return ListTile(
                        leading: BankIcon(
                          iconPath: event.iconPath,
                          packageName: event.packageName,
                        ),
                        title: Text(
                          '${event.isIncome ? '+' : '-'}'
                          '${formatMoney(event.amount, currency)}',
                          style: TextStyle(
                              color: color, fontWeight: FontWeight.bold),
                        ),
                        subtitle: Text(
                          '${event.bankName} · '
                          '${event.raw.isNotEmpty ? event.raw : event.note}',
                          maxLines: 5,
                          overflow: TextOverflow.ellipsis,
                          softWrap: true,
                        ),
                        trailing: Text(
                          '${event.date.day}.${event.date.month}'
                          '.${event.date.year}',
                          style: const TextStyle(fontSize: 12),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (!mounted) return;
    await _loadPushState();
  }

  /// Показывает отладочный журнал ВСЕХ входящих push (включая отброшенные).
  Future<void> _showPushDebug() async {
    var entries = await _push.loadDebug();
    if (!mounted) return;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(sheetContext).size.height * 0.85,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Диагностика push (${entries.length})',
                          style: const TextStyle(
                              fontSize: 16, fontWeight: FontWeight.bold),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: entries.isEmpty
                            ? null
                            : () async {
                                await _push.clearDebug();
                                if (!sheetContext.mounted) return;
                                setSheetState(() => entries = []);
                              },
                        icon: const Icon(Icons.delete_outline, size: 18),
                        label: const Text('Очистить'),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Ожидаемые пакеты: '
                        '${_banks.isEmpty ? '—' : _banks.map((b) => b.packageName).join(', ')}',
                        style:
                            const TextStyle(fontSize: 11, color: Colors.grey),
                      ),
                      Text(
                        'Игнорируются: '
                        '${PushListenerService.kIgnoredPackages.join(', ')}',
                        style:
                            const TextStyle(fontSize: 11, color: Colors.grey),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Flexible(
                  child: entries.isEmpty
                      ? const Padding(
                          padding: EdgeInsets.all(24),
                          child: Text(
                            'Записей нет.\nВключите перехват push и дождитесь '
                            'уведомления от банка.',
                            textAlign: TextAlign.center,
                          ),
                        )
                      : ListView.separated(
                          shrinkWrap: true,
                          itemCount: entries.length,
                          separatorBuilder: (_, __) => const Divider(height: 1),
                          itemBuilder: (context, index) => _debugTile(
                            entries[index],
                            onAddToBanks: () async {
                              final added = await _showBankDialog(
                                presetPackage: entries[index].packageName,
                              );
                              if (!added || !sheetContext.mounted) return;
                              setSheetState(() {});
                            },
                          ),
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (!mounted) return;
    await _loadPushState();
  }

  /// Элемент списка диагностики: пакет, поля уведомления, статус разбора.
  ///
  /// [onAddToBanks] — кнопка «В банки» для пакетов, которых нет в реестре:
  /// открывает диалог добавления банка с подставленным packageName.
  Widget _debugTile(PushDebugEntry entry, {VoidCallback? onAddToBanks}) {
    final bank = _bankByPackage(entry.packageName);
    final passed = entry.passedFilter;
    final error = entry.parseError ?? '';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  bank != null
                      ? 'Банк: ${bank.bankName}'
                      : 'Банк не в списке перехвата',
                  softWrap: true,
                  style: TextStyle(
                    fontSize: 11,
                    color: bank != null ? Colors.green : Colors.orange,
                  ),
                ),
              ),
              Text(
                _debugTime(entry.timestamp),
                style: const TextStyle(fontSize: 11, color: Colors.grey),
              ),
            ],
          ),
          const SizedBox(height: 2),
          _debugField('packageName', entry.packageName),
          _debugField('title', entry.title),
          _debugField('text', entry.text),
          _debugField('bigText', entry.bigText),
          Text(
            'passedFilter: ${passed ? 'да' : 'нет'}',
            maxLines: 5,
            overflow: TextOverflow.ellipsis,
            softWrap: true,
            style: TextStyle(
              fontSize: 12,
              color: passed ? Colors.green : Colors.red,
            ),
          ),
          if (error.isNotEmpty)
            Text(
              'parseError: $error',
              maxLines: 5,
              overflow: TextOverflow.ellipsis,
              softWrap: true,
              style: const TextStyle(fontSize: 12, color: Colors.orange),
            ),
          if (bank == null && onAddToBanks != null)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: onAddToBanks,
                icon: const Icon(Icons.add_circle_outline, size: 16),
                label: const Text('В банки'),
              ),
            ),
        ],
      ),
    );
  }

  /// Поле уведомления в диагностике: полный текст с переносом строк
  /// (до 5 строк), чтобы было видно, что именно поймано.
  Widget _debugField(String label, String value) {
    return Text(
      '$label: ${value.trim().isEmpty ? '—' : value}',
      maxLines: 5,
      overflow: TextOverflow.ellipsis,
      softWrap: true,
      style: const TextStyle(fontSize: 12),
    );
  }

  /// Время записи диагностики: «08.12 23:25».
  String _debugTime(DateTime date) {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${two(date.day)}.${two(date.month)} '
        '${two(date.hour)}:${two(date.minute)}';
  }

  /// Карточка банка: название, packageName, счета, переключатель и удаление.
  Widget _bankTile(BankConfig bank) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: BankIcon(
              iconPath: bank.iconPath,
              packageName: bank.packageName,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: InkWell(
              onTap: () => _showBankDialog(initial: bank),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    bank.bankName.isEmpty ? bank.packageName : bank.bankName,
                    style: const TextStyle(
                        fontSize: 15, fontWeight: FontWeight.bold),
                  ),
                  Text(
                    bank.packageName,
                    style: const TextStyle(fontSize: 11, color: Colors.grey),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Счета: ${bank.accountNames.isEmpty ? '—' : bank.accountNames.join(', ')}',
                    style: const TextStyle(fontSize: 12),
                  ),
                  Text(
                    'По умолчанию: ${bank.defaultAccountName}',
                    style: const TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                ],
              ),
            ),
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Switch(
                value: _enabledBanks.contains(bank.packageName),
                onChanged: (value) => _toggleBank(bank.packageName, value),
              ),
              IconButton(
                tooltip: 'Удалить банк',
                icon: const Icon(Icons.delete_outline),
                onPressed: () => _confirmDeleteBank(bank),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Диалог добавления/редактирования банка.
  ///
  /// [presetPackage] — packageName из диагностики push (подставляется в поле).
  /// Возвращает true, если банк сохранён.
  Future<bool> _showBankDialog({
    BankConfig? initial,
    String? presetPackage,
  }) async {
    final isEdit = initial != null;
    final packageController = TextEditingController(
        text: initial?.packageName ?? presetPackage ?? '');
    final nameController = TextEditingController(text: initial?.bankName ?? '');

    // Счета: из настроек банка или одна пустая строка для нового банка.
    final accounts = <TextEditingController>[
      for (final name in (initial != null && initial.accountNames.isNotEmpty)
          ? initial.accountNames
          : const [''])
        TextEditingController(text: name),
    ];
    // Все созданные контроллеры — удалённые строки тоже нужно освобождать.
    final controllers = <TextEditingController>[...accounts];

    var defaultIndex = initial?.defaultIndex ?? 0;
    var errorText = '';

    bool? saved;
    try {
      saved = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, setDialogState) {
            // Счета с непустым названием — по ним строится выбор по умолчанию.
            final named = <int>[
              for (var i = 0; i < accounts.length; i++)
                if (accounts[i].text.trim().isNotEmpty) i,
            ];
            if (named.isNotEmpty && !named.contains(defaultIndex)) {
              defaultIndex = named.first;
            }

            Future<void> submit() async {
              final packageName = packageController.text.trim();
              final bankName = nameController.text.trim();
              final names = <String>[
                for (final controller in accounts)
                  if (controller.text.trim().isNotEmpty) controller.text.trim(),
              ];
              if (packageName.isEmpty) {
                setDialogState(
                    () => errorText = 'Укажите packageName приложения банка');
                return;
              }
              if (names.isEmpty) {
                setDialogState(() => errorText = 'Добавьте хотя бы один счёт');
                return;
              }
              final selected = named.indexOf(defaultIndex);
              final config = BankConfig(
                packageName: packageName,
                bankName: bankName.isEmpty ? packageName : bankName,
                accountNames: names,
                defaultIndex: selected < 0 ? 0 : selected,
                iconPath: (initial?.iconPath.isNotEmpty ?? false)
                    ? initial!.iconPath
                    : BankRegistryService.iconFor(packageName),
              );
              await BankRegistryService.instance.add(config);
              // При смене packageName старую запись убираем вместе с
              // привязкой «банк → счёт», иначе останется дубль.
              if (initial != null && initial.packageName != packageName) {
                await BankRegistryService.instance.remove(initial.packageName);
                await _push.setBankEnabled(initial.packageName, false);
                await BankAccountResolver.instance.forget(initial.packageName);
              }
              // Банк из UI сразу участвует в перехвате.
              await _push.setBankEnabled(packageName, true);
              _push.invalidateBanks();
              if (!dialogContext.mounted) return;
              Navigator.pop(dialogContext, true);
            }

            return AlertDialog(
              title: Text(isEdit ? 'Изменить банк' : 'Добавить банк'),
              content: SizedBox(
                width: double.maxFinite,
                child: SingleChildScrollView(
                  padding: EdgeInsets.only(
                      bottom: MediaQuery.of(dialogContext).viewInsets.bottom),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        controller: packageController,
                        onChanged: (_) => setDialogState(() => errorText = ''),
                        decoration: const InputDecoration(
                          labelText: 'packageName',
                          hintText: 'ru.sberbankmobile',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: nameController,
                        decoration: const InputDecoration(
                          labelText: 'Название банка',
                          hintText: 'Сбербанк',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 16),
                      const Text('Счета',
                          style: TextStyle(fontWeight: FontWeight.bold)),
                      for (var i = 0; i < accounts.length; i++)
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: accounts[i],
                                onChanged: (_) =>
                                    setDialogState(() => errorText = ''),
                                decoration: InputDecoration(
                                  isDense: true,
                                  labelText: 'Счёт ${i + 1}',
                                  hintText: 'Сбер К',
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Удалить счёт',
                              icon: const Icon(Icons.remove_circle_outline),
                              onPressed: accounts.length <= 1
                                  ? null
                                  : () => setDialogState(() {
                                        accounts.removeAt(i);
                                        if (defaultIndex >= accounts.length) {
                                          defaultIndex = accounts.length - 1;
                                        }
                                      }),
                            ),
                          ],
                        ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: () => setDialogState(() {
                            final controller = TextEditingController();
                            accounts.add(controller);
                            controllers.add(controller);
                          }),
                          icon: const Icon(Icons.add, size: 18),
                          label: const Text('Добавить счёт'),
                        ),
                      ),
                      const SizedBox(height: 8),
                      const Text('Счёт по умолчанию',
                          style: TextStyle(fontWeight: FontWeight.bold)),
                      if (named.isEmpty)
                        const Padding(
                          padding: EdgeInsets.only(top: 4),
                          child: Text(
                            'Введите хотя бы один счёт',
                            style: TextStyle(fontSize: 12, color: Colors.grey),
                          ),
                        )
                      else
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            for (final index in named)
                              ChoiceChip(
                                label: Text(accounts[index].text.trim()),
                                selected: defaultIndex == index,
                                onSelected: (_) =>
                                    setDialogState(() => defaultIndex = index),
                              ),
                          ],
                        ),
                      if (errorText.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                            errorText,
                            style: const TextStyle(
                                fontSize: 12, color: Colors.red),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext, false),
                  child: const Text('Отмена'),
                ),
                ElevatedButton(
                  onPressed: submit,
                  child: const Text('Сохранить'),
                ),
              ],
            );
          },
        ),
      );
    } finally {
      for (final controller in controllers) {
        controller.dispose();
      }
      packageController.dispose();
      nameController.dispose();
    }

    if (saved != true) return false;
    await _loadPushState();
    if (!mounted) return true;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(isEdit ? '✅ Банк обновлён' : '✅ Банк добавлен'),
      ),
    );
    return true;
  }

  /// Удаление банка из реестра с подтверждением.
  Future<void> _confirmDeleteBank(BankConfig bank) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Удалить банк?'),
        content: Text(
          '${bank.bankName.isEmpty ? bank.packageName : bank.bankName} '
          '(${bank.packageName}) больше не будет перехватываться. '
          'Уже накопленные уведомления останутся.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Отмена'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Удалить', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await BankRegistryService.instance.remove(bank.packageName);
    await _push.setBankEnabled(bank.packageName, false);
    _push.invalidateBanks();
    if (!mounted) return;
    await _loadPushState();
  }

  Future<void> _checkAuth() async {
    final user = FirebaseAuth.instance.currentUser;
    print('🔍 SettingsScreen _checkAuth: user = ${user?.email ?? "null"}');
    if (!mounted) return;
    setState(() {
      _userEmail = user?.email;
    });
  }

  Future<void> _loadVersion() async {
    final info = await PackageInfo.fromPlatform();
    setState(() {
      _version = '${info.version}.${info.buildNumber}';
    });
  }

  /// Короткое уведомление внизу экрана (с проверкой mounted).
  void _showAuthSnack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  /// Понятное сообщение об ошибке FirebaseAuth на русском.
  String _authErrorText(FirebaseAuthException e) {
    switch (e.code) {
      case 'wrong-password':
      case 'invalid-credential':
        return '❌ Неверный пароль';
      case 'user-not-found':
        return '❌ Пользователь с таким Email не найден';
      case 'email-already-in-use':
        return '❌ Этот Email уже зарегистрирован';
      case 'weak-password':
        return '❌ Слишком слабый пароль (минимум 6 символов)';
      case 'invalid-email':
        return '❌ Неверный формат Email';
      case 'too-many-requests':
        return '❌ Слишком много попыток входа. Попробуйте позже';
      case 'network-request-failed':
        return '❌ Нет соединения с интернетом';
      case 'timeout':
        return '⏱️ Превышено время ожидания. Проверьте интернет';
      case 'operation-not-allowed':
        return '❌ Вход по Email не включён в Firebase Console';
      default:
        return '❌ Ошибка авторизации: ${e.message ?? e.code}';
    }
  }

  /// Вход по Email и паролю (одинаково работает на Android и Web).
  Future<void> _signInWithEmail(
    String email,
    String pass, {
    void Function(String msg)? onError,
  }) async {
    void reportError(String msg) {
      if (onError != null) {
        onError(msg);
      } else {
        _showAuthSnack(msg);
      }
    }

    if (email.isEmpty || pass.isEmpty) {
      reportError('⚠️ Введите Email и пароль');
      return;
    }
    setState(() => _isBusy = true);
    try {
      final cred = await FirebaseAuth.instance
          .signInWithEmailAndPassword(email: email, password: pass)
          .timeout(
            const Duration(seconds: 15),
            onTimeout: () => throw FirebaseAuthException(code: 'timeout'),
          );
      if (!mounted) return;

      setState(() {
        _userEmail = cred.user?.email;
      });

      // Закрываем диалог входа.
      Navigator.of(context).pop();
      _showAuthSnack('✅ Вы вошли как ${_userEmail ?? 'пользователь'}');

      // Сразу подтягиваем данные из облака, чтобы после входа на другом
      // устройстве подтянулись сохранённые операции.
      try {
        await _restoreFromFirebase().timeout(const Duration(seconds: 20));
      } catch (e) {
        debugPrint('❌ Ошибка загрузки из облака: $e');
        _showAuthSnack('⚠️ Данные из облака не загружены');
      }
    } on FirebaseAuthException catch (e) {
      debugPrint('❌ Ошибка входа по Email: ${e.code}');
      reportError(_authErrorText(e));
    } catch (e) {
      debugPrint('❌ Ошибка входа по Email: $e');
      reportError('❌ Ошибка входа: $e');
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  /// Регистрация по Email и паролю + выгрузка текущей базы в облако.
  Future<void> _createAccountWithEmail(
    String email,
    String pass, {
    void Function(String msg)? onError,
  }) async {
    void reportError(String msg) {
      if (onError != null) {
        onError(msg);
      } else {
        _showAuthSnack(msg);
      }
    }

    if (email.isEmpty || pass.isEmpty) {
      reportError('⚠️ Введите Email и пароль');
      return;
    }
    setState(() => _isBusy = true);
    try {
      final cred = await FirebaseAuth.instance
          .createUserWithEmailAndPassword(email: email, password: pass)
          .timeout(
            const Duration(seconds: 15),
            onTimeout: () => throw FirebaseAuthException(code: 'timeout'),
          );
      if (!mounted) return;

      setState(() {
        _userEmail = cred.user?.email;
      });

      // Закрываем диалог.
      Navigator.of(context).pop();
      _showAuthSnack('✅ Аккаунт создан: ${_userEmail ?? email}');

      // Сразу выгружаем локальную базу в облако под новым аккаунтом.
      try {
        final saved = await widget.backupService
            .saveToFirebase()
            .timeout(const Duration(seconds: 20));
        _showAuthSnack(saved
            ? '✅ Данные выгружены в облако'
            : '⚠️ Не удалось выгрузить данные в облако');
      } catch (e) {
        debugPrint('❌ Ошибка выгрузки в Firebase: $e');
        _showAuthSnack('⚠️ Данные не выгружены: $e');
      }
    } on FirebaseAuthException catch (e) {
      debugPrint('❌ Ошибка регистрации по Email: ${e.code}');
      reportError(_authErrorText(e));
    } catch (e) {
      debugPrint('❌ Ошибка регистрации по Email: $e');
      reportError('❌ Ошибка регистрации: $e');
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  /// Отправка письма для сброса пароля на указанный Email.
  Future<void> _sendPasswordResetEmail(String email) async {
    if (email.isEmpty) {
      _showAuthSnack('⚠️ Введите Email');
      return;
    }
    setState(() => _isBusy = true);
    try {
      await FirebaseAuth.instance.sendPasswordResetEmail(email: email);
      _showAuthSnack('✅ Письмо для сброса пароля отправлено на $email');
    } on FirebaseAuthException catch (e) {
      debugPrint('❌ Ошибка сброса пароля: ${e.code}');
      _showAuthSnack(_authErrorText(e));
    } catch (e) {
      debugPrint('❌ Ошибка сброса пароля: $e');
      _showAuthSnack('❌ Ошибка отправки письма: $e');
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  /// Диалог входа/регистрации по Email и паролю (Android + Web).
  Future<void> _showEmailAuthDialog() async {
    final emailCtrl = TextEditingController();
    final passCtrl = TextEditingController();
    bool obscure = true;
    bool busy = false;
    String? dialogError;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            Future<void> run(
              Future<void> Function(String, String,
                      {void Function(String msg)? onError})
                  op,
            ) async {
              if (busy) return;
              setDialogState(() {
                busy = true;
                dialogError = null;
              });
              await op(
                emailCtrl.text.trim(),
                passCtrl.text,
                onError: (msg) {
                  if (!dialogContext.mounted) return;
                  setDialogState(() {
                    dialogError = msg;
                    busy = false;
                  });
                },
              );
              if (dialogContext.mounted) setDialogState(() => busy = false);
            }

            return AlertDialog(
              title: const Text('Вход по Email'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: emailCtrl,
                    keyboardType: TextInputType.emailAddress,
                    enabled: !busy,
                    decoration: const InputDecoration(
                      labelText: 'Email',
                      prefixIcon: Icon(Icons.email),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: passCtrl,
                    obscureText: obscure,
                    enabled: !busy,
                    decoration: InputDecoration(
                      labelText: 'Пароль',
                      prefixIcon: const Icon(Icons.lock),
                      suffixIcon: IconButton(
                        icon: Icon(obscure
                            ? Icons.visibility
                            : Icons.visibility_off),
                        tooltip:
                            obscure ? 'Показать пароль' : 'Скрыть пароль',
                        onPressed: () =>
                            setDialogState(() => obscure = !obscure),
                      ),
                    ),
                  ),
                  if (dialogError != null) ...[
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        dialogError!,
                        style: const TextStyle(
                          color: Colors.red,
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: busy
                          ? null
                          : () => _sendPasswordResetEmail(
                              emailCtrl.text.trim()),
                      child: const Text('Забыли пароль?'),
                    ),
                  ),
                ],
              ),
              actions: [
                if (busy)
                  const Padding(
                    padding: EdgeInsets.all(8),
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                OutlinedButton(
                  onPressed: busy ? null : () => run(_createAccountWithEmail),
                  child: const Text('Создать аккаунт'),
                ),
                ElevatedButton(
                  onPressed: busy ? null : () => run(_signInWithEmail),
                  child: const Text('Войти'),
                ),
              ],
            );
          },
        );
      },
    );

    emailCtrl.dispose();
    passCtrl.dispose();
  }

  Future<void> _signOut() async {
    try {
      await FirebaseAuth.instance.signOut();
      if (!mounted) return;

      setState(() {
        _userEmail = null;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Вы вышли из аккаунта')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('❌ Ошибка выхода: $e')),
      );
    }
  }

  /// Диалог со списком автозамен названий магазинов из QR-чеков.
  Future<void> _showMerchantAliases() async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (builderContext, setDialogState) {
            final aliases = widget.storageService.getMerchantAliases();
            final entries = aliases.entries.toList()
              ..sort((a, b) => a.key.compareTo(b.key));
            return AlertDialog(
              title: const Text('Автозамены магазинов'),
              content: SizedBox(
                width: double.maxFinite,
                child: entries.isEmpty
                    ? const Text(
                        'Правил пока нет: измените название из чека '
                        'при сохранении операции.',
                      )
                    : ListView(
                        shrinkWrap: true,
                        children: [
                          for (final entry in entries)
                            ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                '${entry.key} → ${entry.value}',
                                style: const TextStyle(fontSize: 13),
                              ),
                              trailing: IconButton(
                                icon: const Icon(Icons.delete_outline,
                                    size: 20),
                                tooltip: 'Удалить',
                                onPressed: () async {
                                  await widget.storageService
                                      .removeMerchantAlias(entry.key);
                                  if (!mounted) return;
                                  setState(() {});
                                  setDialogState(() {});
                                },
                              ),
                            ),
                        ],
                      ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('Закрыть'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('Настройки',
            style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
        const SizedBox(height: 16),
        Card(
          child: _userEmail != null
              ? ListTile(
                  leading: const Icon(Icons.account_circle),
                  title: Text(_userEmail!),
                  subtitle: const Text('Вход выполнен'),
                  trailing: IconButton(
                    icon: const Icon(Icons.logout),
                    tooltip: 'Выйти',
                    onPressed: _signOut,
                  ),
                )
              : ListTile(
                  leading: const Icon(Icons.account_circle),
                  title: const Text('Войти по Email'),
                  subtitle: const Text('Не выполнен вход'),
                  trailing: const Icon(Icons.login),
                  onTap: _showEmailAuthDialog,
                ),
        ),
        const SizedBox(height: 16),
        // Основные настройки — уведомления и валюта — в сворачиваемой карточке.
        Card(
          clipBehavior: Clip.antiAlias,
          child: ExpansionTile(
            shape: const Border(),
            collapsedShape: const Border(),
            leading: const Icon(Icons.tune),
            title: const Text('Основные'),
            subtitle: const Text('Уведомления и валюта по умолчанию'),
            initiallyExpanded: true,
            children: [
              const Divider(height: 1),
              SwitchListTile(
                secondary: const Icon(Icons.notifications),
                title: const Text('Уведомления'),
                subtitle: const Text('Напоминать о платежах'),
                value: widget.showNotifications,
                onChanged: widget.onNotificationsChanged,
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.currency_exchange),
                title: const Text('Валюта по умолчанию'),
                subtitle: Text(
                  '${currencyName(widget.currency)} '
                  '(${currencySymbol(widget.currency)}) — для новых счетов',
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<String>(
                    segments: supportedCurrencies
                        .map((code) => ButtonSegment<String>(
                              value: code,
                              label: Text(
                                '${currencyName(code)} ${currencySymbol(code)}',
                              ),
                            ))
                        .toList(),
                    selected: {normalizeCurrency(widget.currency)},
                    onSelectionChanged: (value) =>
                        widget.onCurrencyChanged(value.first),
                  ),
                ),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.store_mall_directory_outlined),
                title: const Text('Автозамены магазинов'),
                subtitle: Text(
                  'Правил: ${widget.storageService.getMerchantAliases().length}',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: _showMerchantAliases,
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        // Перехват push-уведомлений работает только на Android, поэтому в Web
        // и на Windows вся секция автопарсинга и банков скрыта.
        if (_isAndroid) ...[
          Card(
            clipBehavior: Clip.antiAlias,
            child: ExpansionTile(
              shape: const Border(),
              collapsedShape: const Border(),
              leading: const Icon(Icons.notifications_active),
              title: const Text('Автопарсинг уведомлений и банки'),
              subtitle: Text('Активных банков: ${_enabledBanks.length}'),
              initiallyExpanded: false,
              children: [
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.notifications_active),
                  title: const Text('Перехват push'),
                  subtitle: const Text(
                      'Читать уведомления банков и подставлять операцию'),
                  value: _pushEnabled,
                  onChanged: _pushBusy ? null : _togglePushListener,
                ),
                const Divider(height: 1),
                ListTile(
                  leading: Icon(
                    _pushPermission ? Icons.check_circle : Icons.lock_outline,
                    color: _pushPermission ? Colors.green : Colors.orange,
                  ),
                  title: const Text('Доступ к уведомлениям'),
                  subtitle: Text(
                    _pushPermission
                        ? 'Разрешён'
                        : 'Не разрешён — нажмите, чтобы открыть настройки',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _openNotificationAccess,
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.inbox),
                  title: Text('Накопленные уведомления ($_pushCount)'),
                  subtitle: const Text('Разобранные операции из push'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _showPushEvents,
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.bug_report),
                  title: Text('Диагностика push ($_debugCount)'),
                  subtitle: const Text(
                      'Все входящие push: packageName, текст, причина отбрасывания'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _showPushDebug,
                ),
                const Divider(height: 1),
                const ListTile(
                  leading: Icon(Icons.account_balance),
                  title: Text('Банки для перехвата'),
                  subtitle: Text(
                      'Приложения, уведомления которых превращаем в операции'),
                ),
                const Divider(height: 1),
                if (_banks.isEmpty)
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 12, 16, 12),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'Список пуст — добавьте банк',
                        style: TextStyle(fontSize: 12, color: Colors.grey),
                      ),
                    ),
                  ),
                for (final bank in _banks) ...[
                  _bankTile(bank),
                  const Divider(height: 1),
                ],
                ListTile(
                  leading: const Icon(Icons.add),
                  title: const Text('Добавить банк'),
                  subtitle:
                      const Text('packageName приложения банка и его счета'),
                  onTap: () => _showBankDialog(),
                ),
                const Divider(height: 1),
                _receiptTokenTile(),
              ],
            ),
          ),
        ],
        // На не-Android токен доступен отдельной карточкой: на Android он
        // уже внутри секции «Автопарсинг уведомлений и банки».
        if (!_isAndroid) ...[
          const SizedBox(height: 16),
          Card(
            clipBehavior: Clip.antiAlias,
            child: _receiptTokenTile(),
          ),
        ],
        const SizedBox(height: 16),
        // Облако, файлы и защита входа — одна сворачиваемая секция.
        Card(
          clipBehavior: Clip.antiAlias,
          child: ExpansionTile(
            shape: const Border(),
            collapsedShape: const Border(),
            leading: const Icon(Icons.cloud_outlined),
            title: const Text('Облако и резервные копии'),
            subtitle: const Text('Firebase, файлы, PIN-код и биометрия'),
            initiallyExpanded: false,
            children: [
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.cloud_upload),
                title: const Text('Сохранить в Firebase'),
                subtitle: const Text('Экспорт в облако'),
                onTap: _isBusy ? null : () => _saveToFirebase(),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.cloud_download),
                title: const Text('Восстановить из Firebase'),
                subtitle: const Text('Импорт из облака'),
                onTap: _isBusy ? null : () => _restoreFromFirebase(),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.key),
                title: const Text('Ввести код синхронизации'),
                subtitle: const Text('Подключиться к существующим данным'),
                onTap: _enterSyncCode,
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.pin),
                title: const Text('PIN-код'),
                subtitle: Text(_pinSet
                    ? 'Задан — запрашивается при запуске'
                    : 'Защита входа'),
                trailing: _pinSet
                    ? IconButton(
                        icon:
                            const Icon(Icons.delete_outline, color: Colors.red),
                        tooltip: 'Удалить PIN-код',
                        onPressed: _confirmRemovePin,
                      )
                    : null,
                onTap: _setPin,
              ),
              // Биометрия — только на Android (local_auth) и только
              // при заданном PIN (он остаётся резервным входом).
              if (_isAndroid && _pinSet) ...[
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.fingerprint),
                  title: const Text('Вход по биометрии'),
                  subtitle: const Text('Отпечаток или лицо вместо PIN-кода'),
                  value: _biometricEnabled,
                  onChanged: _biometricBusy ? null : _toggleBiometric,
                ),
              ],
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.save),
                title: const Text('Сохранить в файл'),
                subtitle: const Text('Экспорт данных'),
                onTap: _isBusy ? null : () => _saveToPhone(),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.folder_open),
                title: const Text('Восстановить из файла'),
                subtitle: const Text('Выбрать файл бэкапа'),
                onTap: _isBusy ? null : () => _restoreFromFile(),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        // Компактный нижний блок: о приложении, история версий, очистка.
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.info),
                title: const Text('О приложении'),
                subtitle: Text('Версия $_version'),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.history),
                title: const Text('История версий'),
                onTap: _showVersionHistory,
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.system_update_rounded),
                title: const Text('Проверить обновления'),
                trailing: _updateChecking
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : null,
                onTap: _updateChecking ? null : _checkUpdates,
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.delete_forever, color: Colors.red),
                title: const Text('Очистить все данные',
                    style: TextStyle(color: Colors.red)),
                onTap: () => _confirmClearAll(),
              ),
            ],
          ),
        ),
        if (_isBusy)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: CircularProgressIndicator()),
          ),
      ],
    );
  }

  /// Пункт «Токен API проверки чеков»: на Android — внутри секции
  /// автопарсинга, на остальных платформах — отдельной карточкой.
  Widget _receiptTokenTile() {
    return ListTile(
      leading: const Icon(Icons.receipt_long),
      title: const Text('Токен API проверки чеков'),
      subtitle: Text(
        _receiptToken.isEmpty
            ? 'Не задан — из QR только сумма и реквизиты (ФН/ФД/ФП)'
            : 'Задан — по QR загружается список товаров (proverkacheka.com)',
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: _editReceiptToken,
    );
  }

  Future<void> _saveToPhone() async {
    setState(() => _isBusy = true);
    try {
      final path = await widget.backupService.saveToPhone();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(path == null
              ? 'Сохранение отменено'
              : '✅ Сохранено: $path'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('❌ Ошибка: $e')),
      );
    }
    setState(() => _isBusy = false);
  }

  Future<void> _restoreFromFile() async {
    try {
      // Web: путь к файлу (XFile.path) недоступен — читаем байты напрямую.
      if (kIsWeb) {
        final result = await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: ['json'],
          withData: true,
        );
        if (result == null || result.files.isEmpty) return;

        final bytes = result.files.first.bytes;
        if (bytes == null) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('❌ Не удалось прочитать файл')),
          );
          return;
        }

        setState(() => _isBusy = true);
        final content = utf8.decode(bytes, allowMalformed: true);
        final success = await widget.backupService.restoreFromJsonData(content);
        if (!mounted) return;
        setState(() => _isBusy = false);

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(success
                  ? '✅ Данные восстановлены! Перезапустите приложение.'
                  : '❌ Ошибка восстановления')),
        );
        return;
      }

      const XTypeGroup typeGroup = XTypeGroup(
        label: 'JSON',
        extensions: ['json'],
      );

      final XFile? file = await openFile(acceptedTypeGroups: [typeGroup]);

      if (file != null) {
        setState(() => _isBusy = true);
        final success = await widget.backupService.restoreFromFile(file.path);
        if (!mounted) return;
        setState(() => _isBusy = false);

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(success
                  ? '✅ Данные восстановлены! Перезапустите приложение.'
                  : '❌ Ошибка восстановления')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isBusy = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('❌ Ошибка: $e')),
      );
    }
  }

  Future<void> _saveToFirebase() async {
    setState(() => _isBusy = true);
    try {
      final success = await widget.backupService.saveToFirebase();
      if (!mounted) return;

      if (success) {
        final code = await widget.backupService.getSyncCode();
        if (!mounted) return;

        if (code != null) {
          showDialog(
            context: context,
            builder: (context) {
              return AlertDialog(
                title: const Text('✅ Данные сохранены'),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('Ваш код синхронизации:'),
                    const SizedBox(height: 8),
                    Text(
                      code,
                      style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 2),
                    ),
                    const SizedBox(height: 8),
                    const Text('Введите этот код на другом устройстве',
                        style: TextStyle(fontSize: 12, color: Colors.grey)),
                  ],
                ),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('OK')),
                ],
              );
            },
          );
        }
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('❌ Ошибка загрузки')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('❌ Ошибка: $e')),
      );
    }
    setState(() => _isBusy = false);
  }

  /// Токен API проверки чеков (список товаров по QR ФНС).
  Future<void> _loadReceiptToken() async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString(ScannerService.apiTokenKey) ?? '';
    if (!mounted) return;
    setState(() => _receiptToken = token);
  }

  /// Ввод/очистка токена proverkacheka.com.
  Future<void> _editReceiptToken() async {
    final controller = TextEditingController(text: _receiptToken);
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Токен API проверки чеков'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Токен с proverkacheka.com (личный кабинет). С ним по QR '
                'чека загружается список товаров. Без токена сохраняются '
                'только сумма и реквизиты (ФН/ФД/ФП).',
                style: TextStyle(fontSize: 12, color: Colors.grey),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Токен',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
          actions: [
            if (_receiptToken.isNotEmpty)
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, ''),
                child: const Text('Очистить'),
              ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Отмена'),
            ),
            ElevatedButton(
              onPressed: () =>
                  Navigator.pop(dialogContext, controller.text.trim()),
              child: const Text('Сохранить'),
            ),
          ],
        );
      },
    );
    controller.dispose();
    if (result == null) return;

    final prefs = await SharedPreferences.getInstance();
    if (result.isEmpty) {
      await prefs.remove(ScannerService.apiTokenKey);
    } else {
      await prefs.setString(ScannerService.apiTokenKey, result);
    }
    if (!mounted) return;
    setState(() => _receiptToken = result);
  }

  /// Читает PIN-код и флаг биометрии из prefs.
  Future<void> _loadSecurityState() async {
    final prefs = await SharedPreferences.getInstance();
    final pin = prefs.getString('pin_code') ?? '';
    final biometric = prefs.getBool('biometric_enabled') ?? false;
    if (!mounted) return;
    setState(() {
      _pinSet = pin.isNotEmpty;
      // Без PIN биометрия бессмысленна: PIN — резервный способ входа.
      _biometricEnabled = pin.isNotEmpty && biometric;
    });
  }

  /// Включает/выключает вход по биометрии.
  ///
  /// Включение требует успешного тестового подтверждения, иначе флаг
  /// сохранился бы и на устройстве без настроенного отпечатка вход с заставки
  /// каждый раз падал бы в PIN-диалог.
  Future<void> _toggleBiometric(bool value) async {
    // Биометрия (local_auth) доступна только на Android.
    if (!_isAndroid) return;
    // Повторное нажатие во время системного запроса игнорируем: иначе плагин
    // падает с ошибкой authInProgress.
    if (_biometricBusy) return;

    final messenger = ScaffoldMessenger.of(context);
    final prefs = await SharedPreferences.getInstance();

    if (!value) {
      await prefs.setBool('biometric_enabled', false);
      if (!mounted) return;
      setState(() => _biometricEnabled = false);
      return;
    }

    setState(() => _biometricBusy = true);
    try {
      final available = await _localAuth.getAvailableBiometrics();
      if (available.isEmpty) {
        messenger.showSnackBar(const SnackBar(
          content: Text('Биометрия не настроена в системе'),
        ));
        return;
      }
      // Сбрасываем возможное зависшее состояние (authInProgress) от прошлой
      // попытки: иначе authenticate() сразу вернёт ошибку.
      try {
        await _localAuth.stopAuthentication();
      } catch (_) {
        // Игнорируем: нечего останавливать или плагин недоступен.
      }
      final confirmed = await _localAuth.authenticate(
        localizedReason: 'Приложите палец',
        biometricOnly: true,
        persistAcrossBackgrounding: true,
        authMessages: const <AuthMessages>[
          AndroidAuthMessages(
            signInTitle: 'Вход',
            signInHint: '',
            cancelButton: 'Отмена',
          ),
        ],
      );
      if (!confirmed) return;
      await prefs.setBool('biometric_enabled', true);
      if (!mounted) return;
      setState(() => _biometricEnabled = true);
    } on LocalAuthException catch (e) {
      messenger.showSnackBar(SnackBar(
        content: Text('Биометрия недоступна: ${e.code.name}'),
      ));
    } on Exception {
      messenger.showSnackBar(const SnackBar(
        content: Text('Не удалось включить вход по биометрии'),
      ));
    } finally {
      if (mounted) setState(() => _biometricBusy = false);
    }
  }

  /// Удаляет PIN-код и выключает биометрию (с подтверждением).
  Future<void> _confirmRemovePin() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Удалить PIN-код?'),
        content: const Text(
            'Вход в приложение перестанет запрашивать PIN-код и биометрию.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Отмена')),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Удалить', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('pin_code');
    await prefs.setBool('biometric_enabled', false);
    if (!mounted) return;
    setState(() {
      _pinSet = false;
      _biometricEnabled = false;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('🗑️ PIN-код удалён')),
    );
  }

  /// Задаёт новый PIN-код (4 цифры) и сбрасывает привязку к биометрии.
  Future<void> _setPin() async {
    final pinController = TextEditingController();
    final messenger = ScaffoldMessenger.of(context);

    await showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Установить PIN-код'),
          content: TextField(
            controller: pinController,
            keyboardType: TextInputType.number,
            maxLength: 4,
            decoration: const InputDecoration(labelText: 'PIN-код'),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Отмена')),
            ElevatedButton(
              onPressed: () async {
                final pin = pinController.text.trim();
                if (pin.length != 4) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('PIN-код — 4 цифры')),
                  );
                  return;
                }
                final prefs = await SharedPreferences.getInstance();
                await prefs.setString('pin_code', pin);
                // Новый PIN — биометрию нужно подтвердить заново.
                await prefs.setBool('biometric_enabled', false);
                if (!context.mounted) return;
                Navigator.pop(context);
                messenger.showSnackBar(
                  const SnackBar(content: Text('✅ PIN-код установлен')),
                );
              },
              child: const Text('Сохранить'),
            ),
          ],
        );
      },
    );

    await _loadSecurityState();
  }

  void _enterSyncCode() {
    final codeController = TextEditingController();

    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Код синхронизации'),
          content: TextField(
            controller: codeController,
            decoration: const InputDecoration(
              labelText: 'Введите код',
              hintText: 'XXX-XXX-XXX',
              border: OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Отмена')),
            ElevatedButton(
              onPressed: () async {
                final code = codeController.text.trim().toUpperCase();
                if (code.isEmpty) return;

                Navigator.pop(context);
                setState(() => _isBusy = true);
                final success = await widget.backupService.restoreByCode(code);
                if (!mounted) return;
                setState(() => _isBusy = false);

                ScaffoldMessenger.of(this.context).showSnackBar(
                  SnackBar(
                      content: Text(
                          success ? '✅ Данные загружены!' : '❌ Неверный код')),
                );
              },
              child: const Text('Подключить'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _restoreFromFirebase() async {
    setState(() => _isBusy = true);

    try {
      final success = await widget.backupService.restoreFromFirebase();
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(success
                ? '✅ Данные восстановлены! Перезапустите приложение.'
                : '❌ Ошибка загрузки')),
      );
    } catch (e) {
      debugPrint('❌ Ошибка загрузки из Firebase: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('❌ Ошибка загрузки: $e')),
      );
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  /// Ручная проверка обновлений: показывает диалог обновления либо SnackBar,
  /// если установлена последняя версия (checkForUpdate вернул null).
  Future<void> _checkUpdates() async {
    if (_updateChecking) return;
    setState(() => _updateChecking = true);
    try {
      final update = await UpdateService.checkForUpdate();
      if (!mounted) return;
      if (update != null) {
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
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Установлена последняя версия')),
        );
      }
    } catch (e) {
      debugPrint('❌ Ошибка проверки обновлений: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('❌ Ошибка проверки обновлений: $e')),
      );
    } finally {
      if (mounted) setState(() => _updateChecking = false);
    }
  }

  void _showVersionHistory() async {
    String history = 'История версий:\n\n';
    try {
      history += await rootBundle.loadString('version_history.txt');
    } catch (e) {
      history += 'Нет данных';
    }
    if (!mounted) return;

    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('История версий'),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Text(history, style: const TextStyle(fontSize: 14)),
            ),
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

  void _confirmClearAll() {
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Очистить все данные?'),
          content: const Text(
              'Все счета, операции и категории будут удалены.\nЭто действие нельзя отменить!'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Отмена'),
            ),
            ElevatedButton(
              onPressed: () {
                widget.onClearAll();
                Navigator.pop(context);
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Данные очищены')),
                );
              },
              child: const Text('Удалить', style: TextStyle(color: Colors.red)),
            ),
          ],
        );
      },
    );
  }
}
