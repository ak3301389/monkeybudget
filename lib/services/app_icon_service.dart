import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

/// Иконки приложений банков, установленных на устройстве.
///
/// Если у банка в `BankConfig.iconPath` нет локальной картинки, иконку
/// берём у самого приложения через [MethodChannel]: MainActivity
/// (`getAppIcon`) отдаёт PNG 96x96 из `PackageManager.getApplicationIcon`.
/// Результат кэшируется в памяти по packageName, повторных вызовов канала
/// нет. На Web нативной части нет — сервис всегда отдаёт null.
class AppIconService {
  AppIconService._();

  /// Канал MainActivity с методом `getAppIcon`.
  static const MethodChannel _channel =
      MethodChannel('home_budget/app_icons');

  /// Кэш: packageName -> PNG-байты иконки
  /// (null — пакет не установлен / иконка недоступна).
  static final Map<String, Uint8List?> _cache = <String, Uint8List?>{};

  /// Загрузки в процессе: один вызов канала на пакет, даже если виджет
  /// пересобирается несколько раз подряд.
  static final Map<String, Future<Uint8List?>> _pending =
      <String, Future<Uint8List?>>{};

  /// Родная иконка приложения [packageName] (PNG) или null.
  static Future<Uint8List?> iconFor(String packageName) {
    final key = packageName.trim();
    if (key.isEmpty || kIsWeb) return Future<Uint8List?>.value();
    if (_cache.containsKey(key)) {
      return Future<Uint8List?>.value(_cache[key]);
    }
    return _pending[key] ??= _load(key);
  }

  /// Запрашивает иконку у нативной части и кладёт её в кэш.
  static Future<Uint8List?> _load(String packageName) async {
    Uint8List? bytes;
    try {
      bytes = await _channel.invokeMethod<Uint8List>(
        'getAppIcon',
        <String, dynamic>{'packageName': packageName},
      );
    } catch (_) {
      // Канал недоступен (Web, тесты, сбой нативной части) — без иконки.
      bytes = null;
    }
    _pending.remove(packageName);
    _cache[packageName] = bytes;
    return bytes;
  }
}
