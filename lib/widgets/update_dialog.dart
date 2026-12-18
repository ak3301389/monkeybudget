import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/update_service.dart';

class UpdateDialog extends StatefulWidget {
  final String version;
  final int buildNumber;
  final String url;
  final String apkUrl;
  final String notes;

  const UpdateDialog({
    super.key,
    required this.version,
    required this.buildNumber,
    required this.url,
    required this.apkUrl,
    required this.notes,
  });

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> {
  /// Канал с нативной частью (Android): закрытие Activity с удалением задачи
  /// из «Недавних» после запуска системного установщика APK.
  static const MethodChannel _updateLifecycleChannel =
      MethodChannel('app.update/lifecycle');

  bool _isDownloading = false;
  bool _installerOpened = false;
  double _progress = 0;
  String _status = '';

  Future<void> _startUpdate() async {
    setState(() {
      _isDownloading = true;
      _progress = 0;
      _status = 'Скачивание...';
    });

    final ok = await UpdateService.downloadAndInstall(
      widget.apkUrl,
      onProgress: (received, total) {
        if (total > 0 && mounted) {
          setState(() {
            _progress = received / total;
          });
        }
      },
    );

    // Планируем закрытие до проверки mounted: установщик уже запущен,
    // и старый экземпляр не должен остаться в фоне, даже если диалог
    // к этому моменту был закрыт пользователем.
    if (ok) {
      _scheduleCloseApp();
    }

    if (!mounted) return;

    if (ok) {
      setState(() {
        // Сбрасываем флаг, иначе диалог «зависает» в состоянии загрузки
        _isDownloading = false;
        // Установщик уже запущен: через ~400 мс приложение закроется
        // и его задача будет удалена из «Недавних» (см. _scheduleCloseApp).
        _installerOpened = true;
        _status = 'Открыт установщик. Приложение закроется…';
      });
    } else {
      setState(() {
        _isDownloading = false;
        _status = 'Ошибка. Попробуйте ещё раз';
      });
    }
  }

  /// Закрывает приложение и удаляет задачу из «Недавних» (Recents).
  ///
  /// `SystemNavigator.pop()` только завершает Activity — окно остаётся
  /// в списке недавних задач. Поэтому вызываем нативный метод
  /// `closeAndRemoveTask` (`finishAndRemoveTask()` + `exitProcess(0)`),
  /// а если его нет — откатываемся на `SystemNavigator.pop()`/`exit(0)`.
  void _scheduleCloseApp() {
    if (kIsWeb) return;
    // Windows: UpdateService.downloadAndInstall сам завершает процесс (exit(0))
    // после запуска установщика — MethodChannel и SystemNavigator.pop не нужны.
    if (Platform.isWindows) return;

    // Задержка нужна, чтобы Intent установщика гарантированно стартовал
    // и система успела вывести его на передний план.
    unawaited(Future<void>.delayed(const Duration(milliseconds: 400), () async {
      if (defaultTargetPlatform == TargetPlatform.android) {
        try {
          await _updateLifecycleChannel
              .invokeMethod<void>('closeAndRemoveTask');
          // Нативный код сам завершит Activity и процесс — выходим.
          return;
        } on MissingPluginException catch (e) {
          debugPrint('⚠️ closeAndRemoveTask недоступен: $e');
        } on PlatformException catch (e) {
          debugPrint('⚠️ Ошибка closeAndRemoveTask: $e');
        }
      }

      // Запасной вариант, если нативного метода нет.
      await SystemNavigator.pop();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      exit(0);
    }));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Row(
        children: [
          Icon(Icons.system_update, color: Colors.teal),
          SizedBox(width: 8),
          Text('Доступно обновление'),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Версия ${widget.version}+${widget.buildNumber}',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
            const SizedBox(height: 8),
            if (widget.notes.isNotEmpty) ...[
              const Text('Что нового:',
                  style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 4),
              Text(widget.notes, style: const TextStyle(fontSize: 13)),
              const SizedBox(height: 12),
            ],
            if (_isDownloading) ...[
              LinearProgressIndicator(value: _progress > 0 ? _progress : null),
              const SizedBox(height: 8),
              Text(
                '$_status ${_progress > 0 ? "${(_progress * 100).toStringAsFixed(0)}%" : ""}',
                style: const TextStyle(fontSize: 12),
              ),
            ] else if (_status.isNotEmpty) ...[
              Text(
                _status,
                style: TextStyle(
                  fontSize: 12,
                  color: _status.startsWith('Ошибка')
                      ? Colors.red
                      : Colors.teal,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        if (!_isDownloading && !_installerOpened)
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Позже'),
          ),
        if (!_isDownloading && !_installerOpened)
          ElevatedButton.icon(
            icon: const Icon(Icons.download),
            label: const Text('Скачать и установить'),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.teal,
              foregroundColor: Colors.white,
            ),
            onPressed: _startUpdate,
          ),
      ],
    );
  }
}
