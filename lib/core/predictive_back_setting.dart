import 'dart:io';

import 'package:flutter/foundation.dart';

import 'app_directories.dart';
import 'logging/app_log.dart';

/// Android 预测性返回动画开关，默认开启。
///
/// 全局单例，[NuistApp] 监听它切换页面转场，底部弹层在手势开始时读取它决定是否跟手缩放。
/// 关闭后返回手势不再跟手预览，松手时按普通系统返回处理，返回拦截与顺序不受影响。
/// 选择存在应用支持目录的 `settings/predictive_back`，内容为 `on` / `off`。
class AppPredictiveBack extends ValueNotifier<bool> {
  AppPredictiveBack._() : super(true);

  static final instance = AppPredictiveBack._();
  static final _log = AppLog.logger('core.predictive_back');

  static const _fileName = 'predictive_back';

  static Future<File?> _file() async {
    try {
      final base = await AppDirectories.applicationSupport();
      final dir = Directory('${base.path}${Platform.pathSeparator}settings');
      if (!await dir.exists()) await dir.create(recursive: true);
      return File('${dir.path}${Platform.pathSeparator}$_fileName');
    } catch (error) {
      _log.debug(
        'storage.unavailable',
        fields: {'error_type': error.runtimeType.toString()},
      );
      // widget 测试等没有平台通道的环境，退化成「没有存储」。
      return null;
    }
  }

  Future<void>? _loading;

  /// 冷启动读一次本地选择；读不到保持开启。重复调用共用同一次读取。
  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    final file = await _file();
    if (file == null || !await file.exists()) return;
    try {
      value = (await file.readAsString()).trim() != 'off';
    } catch (error, stackTrace) {
      _log.warning('load_failed', error: error, stackTrace: stackTrace);
      // 文件损坏就当没选过。
    }
  }

  /// 切换并落盘。界面先变，写盘失败不回滚。
  Future<void> set(bool enabled) async {
    if (enabled == value) return;
    value = enabled;
    final file = await _file();
    if (file == null) return;
    try {
      await file.writeAsString(enabled ? 'on' : 'off', flush: true);
    } catch (error, stackTrace) {
      _log.warning('save_failed', error: error, stackTrace: stackTrace);
    }
  }
}
