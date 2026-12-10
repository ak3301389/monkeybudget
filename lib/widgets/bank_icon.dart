import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../services/app_icon_service.dart';

/// Иконка банка: assets-файл → родная иконка Android-приложения → стандартная.
///
/// Порядок выбора:
/// 1. [iconPath] не пуст — картинка из assets (как было раньше);
/// 2. [iconPath] пуст — иконка приложения [packageName] через
///    [AppIconService] (кэш в памяти);
/// 3. пока иконка грузится или её нет — [Icons.account_balance].
class BankIcon extends StatelessWidget {
  /// Путь к локальной иконке в assets ('' — своей картинки нет).
  final String iconPath;

  /// packageName приложения банка для подгрузки родной иконки.
  final String packageName;

  /// Сторона иконки в логических пикселях.
  final double size;

  const BankIcon({
    super.key,
    required this.iconPath,
    this.packageName = '',
    this.size = 32,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(width: size, height: size, child: _content());
  }

  /// Стандартная иконка банка — запасной вариант во всех случаях.
  Widget get _fallback => Icon(Icons.account_balance, size: size * 0.75);

  /// Родная иконка приложения банка (или [_fallback], если её нет).
  ///
  /// Используется и когда [iconPath] пуст, и когда локальный asset
  /// не открылся ([Image.asset] дал ошибку): битый путь не должен
  /// оставлять пользователя со стандартной иконкой.
  Widget _nativeIcon() {
    final package = packageName.trim();
    if (package.isEmpty) return _fallback;

    return FutureBuilder<Uint8List?>(
      future: AppIconService.iconFor(package),
      builder: (context, snapshot) {
        final bytes = snapshot.data;
        if (bytes == null || bytes.isEmpty) return _fallback;
        return Image.memory(
          bytes,
          fit: BoxFit.contain,
          // Не мигать пустым кадром при пересборке списка.
          gaplessPlayback: true,
          errorBuilder: (_, __, ___) => _fallback,
        );
      },
    );
  }

  Widget _content() {
    if (iconPath.trim().isNotEmpty) {
      return Image.asset(
        iconPath,
        fit: BoxFit.contain,
        // Битый/устаревший путь в assets — пробуем иконку приложения,
        // а не сразу стандартную.
        errorBuilder: (_, __, ___) => _nativeIcon(),
      );
    }

    return _nativeIcon();
  }
}
