import 'dart:async';

import 'package:flutter/foundation.dart'
    show debugPrint, defaultTargetPlatform, kIsWeb, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'screens/home_screen.dart';
import 'services/storage_service.dart';
import 'services/backup_service.dart';
import 'services/notification_service.dart';
import 'services/bank_registry_service.dart';
import 'services/push_listener_service.dart';
import 'splash_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(
    options: kIsWeb
        ? const FirebaseOptions(
            apiKey: "AIzaSyDC42qrULzPurQADfzGt0C6FBdkEx7M574",
            authDomain: "myhomebuh-cc76a.firebaseapp.com",
            appId: "1:259871148413:web:4353c3569dc210427de414",
            messagingSenderId: "259871148413",
            projectId: "myhomebuh-cc76a",
            storageBucket: "myhomebuh-cc76a.firebasestorage.app",
          )
        : defaultTargetPlatform == TargetPlatform.windows
            // Windows Desktop: отдельного приложения в проекте нет, поэтому
            // используем web-конфигурацию того же проекта Firebase.
            ? const FirebaseOptions(
                apiKey: "AIzaSyDC42qrULzPurQADfzGt0C6FBdkEx7M574",
                authDomain: "myhomebuh-cc76a.firebaseapp.com",
                appId: "1:259871148413:web:4353c3569dc210427de414",
                messagingSenderId: "259871148413",
                projectId: "myhomebuh-cc76a",
                storageBucket: "myhomebuh-cc76a.firebasestorage.app",
              )
            : const FirebaseOptions(
                apiKey: "AIzaSyD2DmbakbCQNhrCVRL2yodJoOqlnmPV9Ls",
                appId: "1:259871148413:android:66431325894da2017de414",
                messagingSenderId: "259871148413",
                projectId: "myhomebuh-cc76a",
                storageBucket: "myhomebuh-cc76a.firebasestorage.app",
              ),
  );

  // Локальные уведомления и перехват push есть только на Android:
  // на Windows/Web плагинов нет → MissingPluginException.
  final bool isAndroid =
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  if (isAndroid) {
    try {
      await NotificationService().init();
    } catch (e) {
      debugPrint('NotificationService.init skipped: $e');
    }
  }

  final prefs = await SharedPreferences.getInstance();
  final storageService = StorageService(prefs);
  final backupService = BackupService(storageService);

  // Одноразовая миграция старого захардкоженного списка банков
  // в настраиваемый реестр (prefs['user_banks']).
  await BankRegistryService.instance.migrateFromOldKBanks();

  // Возобновляем перехват push-уведомлений банков, если он был включён.
  // Не блокируем старт приложения: слушатель поднимается в фоне.
  // Только Android: на остальных платформах сервиса перехвата нет.
  if (isAndroid) {
    unawaited(() async {
      try {
        await PushListenerService.instance.resumeIfEnabled();
      } catch (e) {
        debugPrint('PushListenerService.resumeIfEnabled skipped: $e');
      }
    }());
  }

  runApp(MyApp(
    storageService: storageService,
    backupService: backupService,
  ));
}

class MyApp extends StatefulWidget {
  final StorageService storageService;
  final BackupService backupService;

  const MyApp({
    super.key,
    required this.storageService,
    required this.backupService,
  });

  @override
  _MyAppState createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  bool _isDarkMode = false;

  @override
  void initState() {
    super.initState();
    _isDarkMode = widget.storageService.getIsDarkMode();
  }

  void _updateTheme() {
    setState(() {
      _isDarkMode = widget.storageService.getIsDarkMode();
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Бухгалтерия',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        primarySwatch: Colors.teal,
        useMaterial3: true,
        brightness: Brightness.light,
      ),
      darkTheme: ThemeData(
        primarySwatch: Colors.teal,
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF121212),
        cardColor: const Color(0xFF2A2A2A),
        cardTheme: const CardThemeData(
          color: Color(0xFF2A2A2A),
          elevation: 0,
        ),
        listTileTheme: const ListTileThemeData(
          tileColor: Color(0xFF2A2A2A),
        ),
        dialogTheme: const DialogThemeData(
          backgroundColor: Color(0xFF2A2A2A),
        ),
        bottomSheetTheme: const BottomSheetThemeData(
          backgroundColor: Color(0xFF2A2A2A),
        ),
        dividerColor: Colors.white24,
      ),
      themeMode: _isDarkMode ? ThemeMode.dark : ThemeMode.light,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [
        Locale('ru', 'RU'),
      ],
      locale: const Locale('ru', 'RU'),
      home: const SplashScreen(),
      routes: {
        '/home': (context) => HomeScreen(
              storageService: widget.storageService,
              backupService: widget.backupService,
              onThemeChanged: _updateTheme,
            ),
      },
    );
  }
}
