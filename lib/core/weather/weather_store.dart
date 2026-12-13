import 'dart:convert';
import 'dart:io';

import '../app_directories.dart';
import '../logging/app_log.dart';
import 'weather_models.dart';

/// 天气本地存储，位于应用文档目录 `weather/` 下：
/// - `cache.json`：天气数据缓存与 ETag/Last-Modified 校验头；
/// - `dismissed_alerts.json`：用户已在提示条中关闭的预警 ID 集合。
///
/// 所有读写均做 `try/catch`，在无平台通道（如 widget 测试）时退化为无存储。
abstract final class WeatherStore {
  static final _log = AppLog.logger('core.weather.store');
  static Future<void> _writingDismissed = Future.value();

  static Future<File?> _file(String name) async {
    try {
      final base = await AppDirectories.applicationDocuments();
      final dir = Directory('${base.path}${Platform.pathSeparator}weather');
      if (!await dir.exists()) await dir.create(recursive: true);
      return File('${dir.path}${Platform.pathSeparator}$name');
    } catch (error) {
      _log.debug(
        'storage.unavailable',
        fields: {'error_type': error.runtimeType.toString()},
      );
      return null;
    }
  }

  /// 读取本地天气缓存；不存在或损坏时返回 null。
  static Future<WeatherCache?> readCache() async {
    try {
      final file = await _file('cache.json');
      if (file == null || !await file.exists()) return null;
      return WeatherCache.fromJson(jsonDecode(await file.readAsString()));
    } catch (error, stackTrace) {
      _log.warning('cache.read_failed', error: error, stackTrace: stackTrace);
      return null;
    }
  }

  /// 写入本地天气缓存，失败静默降级。
  static Future<void> saveCache(WeatherCache cache) async {
    try {
      final file = await _file('cache.json');
      if (file == null) return;
      await file.writeAsString(jsonEncode(cache.toJson()), flush: true);
    } catch (error, stackTrace) {
      _log.warning('cache.write_failed', error: error, stackTrace: stackTrace);
    }
  }

  /// 读取已关闭的预警 ID 集合；失败返回空集。
  static Future<Set<String>> readDismissedAlertIds() async {
    try {
      final file = await _file('dismissed_alerts.json');
      if (file == null || !await file.exists()) return <String>{};
      final raw = jsonDecode(await file.readAsString());
      if (raw is! List) return <String>{};
      return raw.whereType<String>().toSet();
    } catch (error, stackTrace) {
      _log.warning(
        'dismissed_alerts.read_failed',
        error: error,
        stackTrace: stackTrace,
      );
      return <String>{};
    }
  }

  /// 顺序写入已关闭的预警 ID 集合，避免并发覆盖。
  static Future<void> saveDismissedAlertIds(Set<String> ids) {
    final snapshot = ids.toList();
    return _writingDismissed = _writingDismissed.then((_) async {
      try {
        final file = await _file('dismissed_alerts.json');
        if (file == null) return;
        await file.writeAsString(jsonEncode(snapshot), flush: true);
      } catch (error, stackTrace) {
        _log.warning(
          'dismissed_alerts.write_failed',
          error: error,
          stackTrace: stackTrace,
        );
      }
    });
  }
}
