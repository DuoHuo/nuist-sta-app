import 'dart:io';

import 'package:flutter/material.dart';

import 'app_directories.dart';
import 'logging/app_log.dart';

/// Android 屏幕圆角自适应开关，默认开启。
///
/// 选择存在应用支持目录的 `settings/adaptive_card_radius`，内容为 `on` / `off`。
class AppAdaptiveCardRadius extends ValueNotifier<bool> {
  AppAdaptiveCardRadius._() : super(true);

  /// 供应用根节点与设置页共用的开关。
  static final instance = AppAdaptiveCardRadius._();
  static final _log = AppLog.logger('core.adaptive_card_radius');

  static const _fileName = 'adaptive_card_radius';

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

  /// 冷启动读一次本地选择；读不到保持开启。重复调用共用同一次读取。
  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    final file = await _file();
    if (file == null) return;
    try {
      value = (await file.readAsString()).trim() != 'off';
    } on PathNotFoundException {
      return;
    } catch (error, stackTrace) {
      _log.warning('load_failed', error: error, stackTrace: stackTrace);
    }
  }

  /// 切换并落盘。界面先变，写盘失败不回滚。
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
