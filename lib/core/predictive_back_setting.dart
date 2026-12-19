import 'dart:io';

import 'package:flutter/material.dart';

import 'app_directories.dart';
import 'logging/app_log.dart';

/// Android 预测性返回动画开关，默认开启。
///
/// 全局单例，[NuistApp] 监听它切换页面转场；半屏底部弹层不接入预测性返回。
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

  /// 冷启动读一次本地选择；读不到保持开启。重复调用共用同一次读取。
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

/// 页面转场速度，时长取自 Material 3 的时长令牌（Flutter [Durations]）。
///
/// 页面进入、返回、手势松手后的收尾与取消回弹都按 [duration] 播放，系统入口直接打开的
/// 页面返回时同样如此。预测性返回开关不影响它。
enum BackAnimationSpeed {
  /// 页面 800ms（`extralong2`）。
  graceful('优雅', Durations.extralong2),

  /// 页面 600ms（`long4`）。
  balanced('均衡', Durations.long4),

  /// 页面 400ms（`medium4`）。
  swift('快速', Durations.medium4);

  const BackAnimationSpeed(this.label, this.duration);

  final String label;

  /// 页面转场时长。
  final Duration duration;
}

/// 页面转场速度选择，默认 [BackAnimationSpeed.graceful]。
///
/// 全局单例，[NuistApp] 监听它更新页面转场时长。选择存在应用支持目录的
/// `settings/back_animation_speed`，内容就是 [BackAnimationSpeed.name]。
class AppBackAnimationSpeed extends ValueNotifier<BackAnimationSpeed> {
  AppBackAnimationSpeed._() : super(BackAnimationSpeed.graceful);

  static final instance = AppBackAnimationSpeed._();
  static final _log = AppLog.logger('core.back_animation_speed');

  static const _fileName = 'back_animation_speed';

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

  /// 冷启动读一次本地选择；读不到保持默认。重复调用共用同一次读取。
  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    final file = await _file();
    if (file == null) return;
    try {
      final name = (await file.readAsString()).trim();
      value = BackAnimationSpeed.values.firstWhere(
        (s) => s.name == name,
        orElse: () => BackAnimationSpeed.graceful,
      );
    } on PathNotFoundException {
      // 尚未落盘过配置，保持默认。
    } catch (error, stackTrace) {
      _log.warning('load_failed', error: error, stackTrace: stackTrace);
      // 文件损坏就当没选过。
    }
  }

  /// 切换并落盘。界面先变，写盘失败不回滚。
  Future<void> set(BackAnimationSpeed speed) async {
    if (speed == value) return;
    value = speed;
    final file = await _file();
    if (file == null) return;
    try {
      await _write(file, speed.name);
    } catch (error, stackTrace) {
      _log.warning('save_failed', error: error, stackTrace: stackTrace);
    }
  }

  /// 仅测试用：重置内存状态与加载门控，便于重复验证持久化读取。
  @visibleForTesting
  void resetForTest({BackAnimationSpeed speed = BackAnimationSpeed.graceful}) {
    _loading = null;
    value = speed;
  }
}
