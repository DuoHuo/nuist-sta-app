import 'dart:io';

import 'package:flutter/foundation.dart';

import '../app_directories.dart';
import '../logging/app_log.dart';

/// 首页天气 Banner 显示开关，默认开启。
///
/// 独立于课表日期天气底纹开关（存放在 `TimetableSettings.showWeather`）。
/// 持久化在应用支持目录的 `settings/home_weather_banner`，内容为 `on` / `off`。
class AppHomeWeatherBanner extends ValueNotifier<bool> {
  AppHomeWeatherBanner._() : super(true);

  /// 全局单例。
  static final instance = AppHomeWeatherBanner._();

  static final _log = AppLog.logger('core.weather.home_banner_setting');
  static const _fileName = 'home_weather_banner';

  static Future<File?> _file() async {
    try {
      final base = await AppDirectories.applicationSupport();
      return File(
        '${base.path}${Platform.pathSeparator}settings${Platform.pathSeparator}$_fileName',
      );
    } catch (error) {
      _log.debug(
        'storage.unavailable',
        fields: {'error_type': error.runtimeType.toString()},
      );
      return null;
    }
  }

  static Future<void> _write(File file, String content) async {
    try {
      await file.writeAsString(content);
    } on PathNotFoundException {
      await file.parent.create(recursive: true);
      await file.writeAsString(content);
    }
  }

  Future<void>? _loading;

  /// 冷启动读取一次本地开关状态；读不到保持默认开启。
  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    final file = await _file();
    if (file == null) return;
    try {
      value = (await file.readAsString()).trim() != 'off';
    } on PathNotFoundException {
      // 尚未落盘过配置，保持默认。
    } catch (error, stackTrace) {
      _log.warning('load_failed', error: error, stackTrace: stackTrace);
    }
  }

  /// 切换并持久化。界面先更新，写盘失败不回滚。
  Future<void> set(bool enabled) async {
    if (enabled == value) return;
    value = enabled;
    final file = await _file();
    if (file == null) return;
    try {
      await _write(file, enabled ? 'on' : 'off');
    } catch (error, stackTrace) {
      _log.warning('save_failed', error: error, stackTrace: stackTrace);
    }
  }

  /// 仅测试用：重置内存状态与加载门控，便于重复验证持久化读取。
  @visibleForTesting
  void resetForTest({bool enabled = true}) {
    _loading = null;
    value = enabled;
  }
}
