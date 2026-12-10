import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:local_auth/local_auth.dart';
import 'package:local_auth_android/local_auth_android.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  _SplashScreenState createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  String _version = '';

  /// Плагин локальной аутентификации (биометрия / отпечаток).
  final LocalAuthentication _localAuth = LocalAuthentication();

  @override
  void initState() {
    super.initState();
    _loadVersion();
    _checkAuthAndPin(); // ⬅️ ИЗМЕНЕНО: теперь проверяет и авторизацию, и PIN
  }

  Future<void> _loadVersion() async {
    final info = await PackageInfo.fromPlatform();
    setState(() {
      _version = '${info.version}.${info.buildNumber}';
    });
  }

  Future<void> _checkAuthAndPin() async {
    await Future.delayed(const Duration(seconds: 2));

    final prefs = await SharedPreferences.getInstance();
    final pin = prefs.getString('pin_code') ?? '';
    final biometricEnabled = prefs.getBool('biometric_enabled') ?? false;

    if (!mounted) return;

    // PIN не задан — защита выключена, сразу в приложение.
    if (pin.isEmpty) {
      Navigator.pushReplacementNamed(context, '/home');
      return;
    }

    // Биометрия есть только на мобильных платформах и только если её
    // включили в настройках (там же сбрасывается при смене PIN).
    if (!kIsWeb && biometricEnabled) {
      final authenticated = await _authenticateWithBiometrics();
      if (!mounted) return;
      if (authenticated) {
        Navigator.pushReplacementNamed(context, '/home');
        return;
      }
    }

    // Отказ, отмена или ошибка биометрии — обычный ввод PIN-кода.
    _showPinDialog(pin);
  }

  /// Системный запрос отпечатка/лица.
  ///
  /// false — отказ, отмена пользователем или любая ошибка плагина
  /// ([LocalAuthException] и прочее): вызывающий код показывает PIN-диалог.
  Future<bool> _authenticateWithBiometrics() async {
    try {
      // Сбрасываем возможное зависшее состояние (authInProgress) от прошлой
      // попытки: иначе authenticate() сразу вернёт ошибку.
      await _localAuth.stopAuthentication();
    } catch (_) {
      // Игнорируем: нечего останавливать или плагин недоступен.
    }

    try {
      return await _localAuth.authenticate(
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
    } on LocalAuthException {
      return false;
    } on Exception {
      return false;
    }
  }

  void _showPinDialog(String correctPin) {
    final pinController = TextEditingController();
    final focusNode = FocusNode();

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          focusNode.requestFocus();
        });

        return AlertDialog(
          title: const Text('Введите PIN-код'),
          content: TextField(
            controller: pinController,
            focusNode: focusNode,
            autofocus: true,
            keyboardType: TextInputType.number,
            obscureText: true,
            maxLength: 4,
            decoration: const InputDecoration(
              labelText: 'PIN-код',
              border: OutlineInputBorder(),
            ),
            onChanged: (value) {
              if (value.length == 4) {
                if (value == correctPin) {
                  Navigator.pop(context);
                  Navigator.pushReplacementNamed(context, '/home');
                } else {
                  pinController.clear();
                  focusNode.requestFocus();
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Неверный PIN-код')),
                  );
                }
              }
            },
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.teal,
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.account_balance_wallet, size: 80, color: Colors.white),
            const SizedBox(height: 16),
            const Text(
              'Бухгалтерия',
              style: TextStyle(
                  fontSize: 28,
                  color: Colors.white,
                  fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(
              'Версия $_version',
              style: const TextStyle(fontSize: 14, color: Colors.white70),
            ),
          ],
        ),
      ),
    );
  }
}
