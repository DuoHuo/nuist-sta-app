import 'dart:io';

import 'package:flutter/material.dart';

import 'app_directories.dart';
import 'logging/app_log.dart';

/// App 的明暗模式：跟随系统 / 浅色 / 深色。
///
/// 全局单例，[NuistApp] 监听它切换 `MaterialApp.themeMode`。选择存在应用支持
/// 目录的 `settings/theme_mode`，内容就是 [ThemeMode.name]。数据不敏感，不占安全存储。
class AppThemeMode extends ValueNotifier<ThemeMode> {
  AppThemeMode._() : super(ThemeMode.system);

  static final instance = AppThemeMode._();
  static final _log = AppLog.logger('core.theme_mode');

  static const _fileName = 'theme_mode';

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
      // widget 测试等没有平台通道的环境，退化成「没有存储」。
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

  /// 冷启动读一次本地选择；读不到保持跟随系统。重复调用共用同一次读取。
  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    final file = await _file();
    if (file == null) return;
    try {
      final name = (await file.readAsString()).trim();
      value = ThemeMode.values.firstWhere(
        (m) => m.name == name,
        orElse: () => ThemeMode.system,
      );
    } on PathNotFoundException {
      // 尚未落盘过配置，保持默认。
    } catch (error, stackTrace) {
      _log.warning('load_failed', error: error, stackTrace: stackTrace);
      // 文件损坏就当没选过。
    }
  }

  /// 切换并落盘。界面先变，写盘失败不回滚。
  Future<void> set(ThemeMode mode) async {
    if (mode == value) return;
    value = mode;
    final file = await _file();
    if (file == null) return;
    try {
      await _write(file, mode.name);
    } catch (error, stackTrace) {
      _log.warning('save_failed', error: error, stackTrace: stackTrace);
    }
  }

  /// 仅测试用：重置内存状态与加载门控，便于重复验证持久化读取。
  @visibleForTesting
  void resetForTest({ThemeMode mode = ThemeMode.system}) {
    _loading = null;
    value = mode;
  }
}
