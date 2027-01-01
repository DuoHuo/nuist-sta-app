import 'dart:convert';
import 'dart:io';

import '../../core/app_directories.dart';
import '../../core/logging/app_log.dart';
import '../../core/refresh/silent_refresh.dart';
import 'academic_monitor_models.dart';

/// 学业监测本地缓存：`academic/monitor_report.json`。
///
/// 读写失败时退化成无缓存，不影响 widget 测试和首次在线查询。
class AcademicMonitorStore {
  AcademicMonitorStore._();
  static final _log = AppLog.logger('academic.monitor.store');

  static Future<File?> _file() async {
    try {
      final base = await AppDirectories.applicationDocuments();
      final dir = Directory('${base.path}${Platform.pathSeparator}academic');
      if (!await dir.exists()) await dir.create(recursive: true);
      return File('${dir.path}${Platform.pathSeparator}monitor_report.json');
    } catch (error) {
      _log.debug(
        'storage.unavailable',
        fields: {'error_type': error.runtimeType.toString()},
      );
      return null;
    }
  }

  static Future<AcademicMonitorReport?> read() => _log.inSpan(() async {
    try {
      final file = await _file();
      if (file == null || !await file.exists()) return null;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('缓存顶层不是对象');
      }
      final report = AcademicMonitorReport.fromJson(decoded);
      if (report.fetchedAt.millisecondsSinceEpoch == 0) return null;
      return report;
    } catch (error, stackTrace) {
      _log.warning('cache.read_failed', error: error, stackTrace: stackTrace);
      return null;
    }
  });

  static Future<void> save(AcademicMonitorReport report) =>
      _log.inSpan(() async {
        final file = await _file();
        if (file == null) {
          SilentRefresh.degradeCurrent(reason: 'storage_unavailable');
          AppLog.reportOutcome('degraded', reason: 'storage_unavailable');
          return;
        }
        try {
          await file.writeAsString(jsonEncode(report.toJson()), flush: true);
        } catch (error, stackTrace) {
          SilentRefresh.degradeCurrent(reason: 'cache_write_failed');
          AppLog.reportOutcome('degraded', reason: 'cache_write_failed');
          _log.warning(
            'cache.write_failed',
            error: error,
            stackTrace: stackTrace,
          );
        }
      });

  /// 门户换绑时清理旧账号残留的监测缓存；失败时静默降级。
  static Future<void> clear() => _log.inSpan(() async {
    try {
      final file = await _file();
      if (file != null && await file.exists()) {
        await file.delete();
      }
    } catch (error, stackTrace) {
      _log.warning('cache.clear_failed', error: error, stackTrace: stackTrace);
    }
  });
}
