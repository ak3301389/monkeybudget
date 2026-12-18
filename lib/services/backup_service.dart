import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:file_selector/file_selector.dart';
import 'package:path_provider/path_provider.dart';
import '../models.dart' as models;
import 'storage_service.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'backup_web_helper_stub.dart'
    if (dart.library.html) 'backup_web_helper_web.dart';

class BackupService {
  final StorageService storageService;
  final _firestore = FirebaseFirestore.instance;

  String get _userId => FirebaseAuth.instance.currentUser?.uid ?? 'anonymous';

  BackupService(this.storageService);

  /// Сохраняет JSON-бэкап.
  ///
  /// Возвращает путь к файлу или `null`, если пользователь отменил
  /// сохранение (диалог выбора файла на Windows).
  Future<String?> saveToPhone() async {
    final data = storageService.exportAllData();
    final fileName = 'backup_${DateTime.now().millisecondsSinceEpoch}.json';

    // Web: dart:io недоступен — скачиваем файл через браузер (Blob + <a download>).
    if (kIsWeb) {
      const webFileName = 'home_budget_backup.json';
      final ok = await downloadBackupInBrowser(data, webFileName);
      if (!ok) {
        throw UnsupportedError('Не удалось скачать файл в браузере');
      }
      return webFileName;
    }

    // Windows Desktop: системный диалог «Сохранить как».
    // Отмена диалога → null, файл не создаётся.
    if (!kIsWeb && Platform.isWindows) {
      final location = await getSaveLocation(
        suggestedName: 'home_budget_backup.json',
        acceptedTypeGroups: [
          const XTypeGroup(label: 'JSON', extensions: ['json']),
        ],
      );
      if (location == null) return null;
      final file = File(location.path);
      await file.writeAsString(data);
      return file.path;
    }

    // Android: общая папка «Загрузки», фолбэк — каталог приложения.
    if (Platform.isAndroid) {
      try {
        final downloadsDir = Directory('/storage/emulated/0/Download');
        if (!await downloadsDir.exists()) {
          await downloadsDir.create(recursive: true);
        }
        final file = File('${downloadsDir.path}/$fileName');
        await file.writeAsString(data);
        return file.path;
      } catch (_) {
        final extDir = await getExternalStorageDirectory();
        final fallbackDir = extDir ?? await getApplicationDocumentsDirectory();
        final file = File('${fallbackDir.path}/$fileName');
        await file.writeAsString(data);
        return file.path;
      }
    }

    // Остальные платформы (iOS и т.п.) — каталог документов приложения.
    final docsDir = await getApplicationDocumentsDirectory();
    final file = File('${docsDir.path}/$fileName');
    await file.writeAsString(data);
    return file.path;
  }

  // Сохранение в Firebase
  Future<bool> saveToFirebase() async {
    try {
      final isAnonymous = _userId == 'anonymous';
      String? syncCode = storageService.getString('sync_code');
      final hasLocalSyncCode = syncCode != null && syncCode.isNotEmpty;

      // Анонимный пользователь может писать в облако только в зеркало
      // sync_codes/{syncCode}, если код синхронизации уже задан на устройстве
      // (например, на Web после входа по коду с телефона).
      if (isAnonymous && !hasLocalSyncCode) {
        debugPrint('Firebase save skipped: anonymous user without sync_code');
        return false;
      }

      final data = storageService.exportAllData();
      final parsed = jsonDecode(data);

      final accountsFull = (parsed['accounts'] as List? ?? []).toList();
      final transactionsFull = (parsed['transactions'] as List? ?? []).toList();

      // Не перезаписываем облачный бэкап пустыми локальными данными.
      if (accountsFull.isEmpty && transactionsFull.isEmpty) {
        debugPrint('Firebase save skipped: local data is empty');
        return false;
      }

      final expenseCategoriesFull =
          (parsed['expense_categories'] as List? ?? []).toList();
      final incomeCategoriesFull =
          (parsed['income_categories'] as List? ?? []).toList();
      final transferCategoriesFull =
          (parsed['transfer_categories'] as List? ?? []).toList();

      if (!isAnonymous && (syncCode == null || syncCode.isEmpty)) {
        final userDoc = await _firestore
            .collection('users')
            .doc(_userId)
            .collection('data')
            .doc('backup')
            .get();
        if (userDoc.exists && userDoc.data()?['syncCode'] != null) {
          syncCode = userDoc.data()!['syncCode'].toString();
        }
        if (syncCode == null || syncCode.isEmpty) {
          syncCode = _generateSyncCode();
        }
        storageService.setString('sync_code', syncCode);
      }

      final rawSettings = parsed['settings'];
      final settingsMap = rawSettings is Map
          ? Map<String, dynamic>.from(rawSettings)
          : <String, dynamic>{};
      settingsMap['currency'] = storageService.getCurrency();
      settingsMap['showNotifications'] = storageService.getShowNotifications();
      settingsMap['isDarkMode'] = storageService.getIsDarkMode();

      final updatedAt = DateTime.now().toUtc().toIso8601String();

      final Map<String, dynamic> payload = {
        'syncCode': syncCode,
        'ownerId': _userId,
        'transactions': transactionsFull,
        'accounts': accountsFull,
        'expense_categories': expenseCategoriesFull,
        'income_categories': incomeCategoriesFull,
        'transfer_categories': transferCategoriesFull,
        'subcategories': parsed['expense_subcategories'] ?? [],
        'expense_subcategories': parsed['expense_subcategories'] ?? [],
        'income_subcategories': parsed['income_subcategories'] ?? [],
        'transfer_subcategories': parsed['transfer_subcategories'] ?? [],
        'payments': parsed['payments'] ?? [],
        'recurring_payments': parsed['recurring_payments'] ?? [],
        // Банки для перехвата push — настройка, переносится в облако.
        'user_banks': parsed['user_banks'] ?? [],
        'settings': settingsMap,
        'updatedAt': updatedAt,
      };

      // Атомарно: профиль пользователя (если есть вход) и код синхронизации.
      final batch = _firestore.batch();
      if (!isAnonymous) {
        batch.set(
            _firestore
                .collection('users')
                .doc(_userId)
                .collection('data')
                .doc('backup'),
            payload);
      }
      batch.set(_firestore.collection('sync_codes').doc(syncCode), payload);
      await batch.commit();

      storageService.setString('last_sync_at', updatedAt);

      return true;
    } catch (e) {
      debugPrint('Firebase save error: $e');
      return false;
    }
  }

  String _generateSyncCode() {
    const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
    final random = Random();
    final part1 =
        List.generate(3, (_) => chars[random.nextInt(chars.length)]).join();
    final part2 =
        List.generate(3, (_) => chars[random.nextInt(chars.length)]).join();
    final part3 =
        List.generate(3, (_) => chars[random.nextInt(chars.length)]).join();
    return '$part1-$part2-$part3';
  }

  Future<Map<String, dynamic>?> _getLatestCloudDoc() async {
    const serverOnly = GetOptions(source: Source.server);

    if (_userId != 'anonymous') {
      final userDoc = await _firestore
          .collection('users')
          .doc(_userId)
          .collection('data')
          .doc('backup')
          .get(serverOnly);
      if (userDoc.exists && userDoc.data() != null) {
        final userData = userDoc.data()!;
        if (userData['syncCode'] != null) {
          storageService.setString(
              'sync_code', userData['syncCode'].toString());
        }
        return userData;
      }
    }

    final savedCode = storageService.getString('sync_code');
    if (savedCode != null && savedCode.isNotEmpty) {
      final codeDoc = await _firestore
          .collection('sync_codes')
          .doc(savedCode)
          .get(serverOnly);
      if (codeDoc.exists && codeDoc.data() != null) {
        return codeDoc.data()!;
      }
    }

    return null;
  }

  Future<bool> restoreFromFirebase() async {
    try {
      final data = await _getLatestCloudDoc();
      if (data == null) return false;

      // Не затираем локальные правки, которые ещё не улетели в облако.
      if (storageService.getString('has_unsynced_changes') == 'true') {
        debugPrint('Firebase restore skipped: local unsynced changes');
        return false;
      }

      // Загружаем только если облако новее локальной копии.
      final cloudRaw = data['updatedAt'];
      final cloudUpdatedAt =
          cloudRaw != null ? DateTime.tryParse(cloudRaw.toString()) : null;
      if (cloudUpdatedAt != null) {
        final localRaw = storageService.getString('last_sync_at');
        final localAt = localRaw != null ? DateTime.tryParse(localRaw) : null;
        if (localAt != null &&
            !cloudUpdatedAt.toUtc().isAfter(localAt.toUtc())) {
          debugPrint('Firebase restore skipped: cloud is not newer');
          return false;
        }
      }

      await _applyCloudData(data);
      return true;
    } catch (e) {
      debugPrint('Firebase restore error: $e');
      return false;
    }
  }

  Future<void> _applyCloudData(Map<String, dynamic> data) async {
    if (data['updatedAt'] != null) {
      storageService.setString('last_sync_at', data['updatedAt'].toString());
    }

    try {
      if (data['settings'] is Map) {
        final settings = data['settings'] as Map;
        if (settings['currency'] != null) {
          final currency = settings['currency'].toString().trim();
          if (currency.isNotEmpty) {
            storageService.setCurrency(currency);
          }
        }
        if (settings['showNotifications'] is bool) {
          storageService
              .setShowNotifications(settings['showNotifications'] as bool);
        }
        if (settings['isDarkMode'] is bool) {
          storageService.setIsDarkMode(settings['isDarkMode'] as bool);
        }
      }
    } catch (e) {
      debugPrint('Settings error: $e');
    }

    try {
      // Пустой список применяем тоже: удаления должны доезжать до устройств.
      if (data.containsKey('accounts')) {
        final accounts = (data['accounts'] as List? ?? []);
        final list = accounts
            .whereType<Map>()
            .map((a) => models.Account.fromJson(Map<String, dynamic>.from(a)))
            .toList();
        storageService.saveAccounts(list);
      }
    } catch (e) {
      debugPrint('Accounts error: $e');
    }

    try {
      if (data.containsKey('transactions')) {
        final transactions = (data['transactions'] as List? ?? []);
        final list = transactions
            .whereType<Map>()
            .map((t) =>
                models.Transaction.fromJson(Map<String, dynamic>.from(t)))
            .toList();
        storageService.saveTransactions(list);
      }
    } catch (e) {
      debugPrint('Transactions error: $e');
    }

    try {
      if (data['expense_categories'] != null) {
        final list = (data['expense_categories'] as List? ?? [])
            .whereType<Map>()
            .map((c) => models.Category.fromJson(Map<String, dynamic>.from(c)))
            .toList();
        storageService.saveExpenseCategories(list);
      }
      if (data['income_categories'] != null) {
        final list = (data['income_categories'] as List? ?? [])
            .whereType<Map>()
            .map((c) => models.Category.fromJson(Map<String, dynamic>.from(c)))
            .toList();
        storageService.saveIncomeCategories(list);
      }
      if (data['transfer_categories'] != null) {
        final list = (data['transfer_categories'] as List? ?? [])
            .whereType<Map>()
            .map((c) => models.Category.fromJson(Map<String, dynamic>.from(c)))
            .toList();
        storageService.setString('transfer_categories',
            jsonEncode(list.map((c) => c.toJson()).toList()));
      }
      if (data['expense_categories'] == null && data['categories'] != null) {
        final categories = (data['categories'] as List? ?? [])
            .whereType<String>()
            .map((c) => c.toString())
            .toList();
        if (categories.isNotEmpty) {
          final expense = categories
              .where((c) => !['Зарплата', 'Подработка', 'Дежурства', 'Подарок']
                  .contains(c))
              .toList();
          final income = categories
              .where((c) => ['Зарплата', 'Подработка', 'Дежурства', 'Подарок']
                  .contains(c))
              .toList();
          if (expense.isNotEmpty) {
            storageService.saveExpenseCategories(expense
                .map((c) => models.Category(c, 'category', '#607D8B'))
                .toList());
          }
          if (income.isNotEmpty) {
            storageService.saveIncomeCategories(income
                .map((c) => models.Category(c, 'work', '#4CAF50'))
                .toList());
          }
        }
      }
    } catch (e) {
      debugPrint('Categories error: $e');
    }

    try {
      if (data.containsKey('expense_subcategories') ||
          data.containsKey('subcategories')) {
        final expenseSubsRaw =
            (data['expense_subcategories'] ?? data['subcategories']) as List? ??
                [];
        final list = expenseSubsRaw
            .whereType<Map>()
            .map((s) =>
                models.SubCategory.fromJson(Map<String, dynamic>.from(s)))
            .toList();
        storageService.saveExpenseSubCategories(list);
      }

      if (data.containsKey('income_subcategories')) {
        final incomeSubsRaw = (data['income_subcategories'] as List? ?? []);
        final list = incomeSubsRaw
            .whereType<Map>()
            .map((s) =>
                models.SubCategory.fromJson(Map<String, dynamic>.from(s)))
            .toList();
        storageService.saveIncomeSubCategories(list);
      }

      if (data.containsKey('transfer_subcategories')) {
        final transferSubsRaw = (data['transfer_subcategories'] as List? ?? []);
        final list = transferSubsRaw
            .whereType<Map>()
            .map((s) =>
                models.SubCategory.fromJson(Map<String, dynamic>.from(s)))
            .toList();
        storageService.setString('transfer_subcategories',
            jsonEncode(list.map((s) => s.toJson()).toList()));
      }
    } catch (e) {
      debugPrint('Subcategories error: $e');
    }

    try {
      if (data.containsKey('payments')) {
        final payments = (data['payments'] as List? ?? []);
        final list = payments
            .whereType<Map>()
            .map((p) => models.Payment.fromJson(Map<String, dynamic>.from(p)))
            .toList();
        storageService.savePayments(list);
      }
    } catch (e) {
      debugPrint('Payments error: $e');
    }

    try {
      if (data.containsKey('recurring_payments')) {
        final recurring = (data['recurring_payments'] as List? ?? []);
        final list = recurring
            .whereType<Map>()
            .map((p) =>
                models.RecurringPayment.fromJson(Map<String, dynamic>.from(p)))
            .toList();
        storageService.saveRecurringPayments(list);
      }
    } catch (e) {
      debugPrint('Recurring payments error: $e');
    }

    try {
      // Банки для перехвата push (список задаётся в настройках).
      final rawBanks = data['user_banks'];
      if (rawBanks is List) {
        final list = rawBanks
            .whereType<Map>()
            .map((b) => models.BankConfig.fromJson(Map<String, dynamic>.from(b)))
            .where((bank) => bank.packageName.isNotEmpty)
            .toList();
        storageService.setString(
          'user_banks',
          jsonEncode(list.map((bank) => bank.toJson()).toList()),
        );
      }
    } catch (e) {
      debugPrint('User banks error: $e');
    }
  }

  Future<bool> restoreByCode(String code) async {
    try {
      final cleanCode = code.trim().toUpperCase();
      final doc =
          await _firestore.collection('sync_codes').doc(cleanCode).get();

      if (doc.exists) {
        storageService.setString('sync_code', cleanCode);
        await _applyCloudData(doc.data()!);
        return true;
      }

      return false;
    } catch (e) {
      debugPrint('Restore by code error: $e');
      return false;
    }
  }

  /// Восстановление из содержимого JSON (используется в Web, где нет File).
  Future<bool> restoreFromJsonData(String jsonData) async {
    try {
      storageService.importAllData(jsonData);
      return true;
    } catch (e) {
      debugPrint('Restore from data error: $e');
      return false;
    }
  }

  Future<bool> restoreFromFile(String filePath) async {
    // Web: путь к файлу недоступен (dart:io отсутствует).
    if (kIsWeb) {
      debugPrint('Restore from file path is not supported on web');
      return false;
    }
    try {
      final file = File(filePath);
      if (!await file.exists()) return false;
      final data = await file.readAsString();
      storageService.importAllData(data);
      return true;
    } catch (e) {
      debugPrint('Restore from file error: $e');
      return false;
    }
  }

  Future<String?> getSyncCode() async {
    final localCode = storageService.getString('sync_code');
    if (localCode != null && localCode.isNotEmpty) {
      return localCode;
    }
    try {
      final doc = await _firestore
          .collection('users')
          .doc(_userId)
          .collection('data')
          .doc('backup')
          .get();
      if (doc.exists) {
        final code = doc.data()!['syncCode'] as String?;
        if (code != null && code.isNotEmpty) {
          storageService.setString('sync_code', code);
        }
        return code;
      }
      return null;
    } catch (e) {
      return null;
    }
  }

  Future<DateTime?> getCloudUpdatedAt() async {
    try {
      final data = await _getLatestCloudDoc();
      if (data != null && data['updatedAt'] != null) {
        return DateTime.tryParse(data['updatedAt'].toString());
      }
      return null;
    } catch (_) {
      return null;
    }
  }
}
