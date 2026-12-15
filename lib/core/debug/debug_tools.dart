import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 手动通知场景，名称同时用于 Android 调试通道。
enum DebugNotification {
  classReminder('上课提醒'),
  tomorrow('明日课表 · 有课'),
  tomorrowFree('明日课表 · 无课'),
  updateProgress('应用更新 · 下载中'),
  updateReady('应用更新 · 下载完成'),
  custom('自定义通知');

  const DebugNotification(this.label);
  final String label;
}

/// 原生端仅由 Android Debug 源集注册。
abstract final class DebugTools {
  static const _channel = MethodChannel('nuist/debug');

  /// 重建持有 Flutter 引擎的 Activity，以新环境初始化全部业务单例。
  static Future<void> restart() async {
    if (kDebugMode) await _channel.invokeMethod<void>('restart');
  }

  /// 检查所选业务渠道及应用通知权限。
  static Future<bool> canNotify(DebugNotification type) async =>
      kDebugMode &&
      await _channel.invokeMethod<bool>('canNotify', {'type': type.name}) ==
          true;

  /// 触发已排定的业务提醒或更新预览，通知内容由原生业务提供。
  static Future<void> trigger(DebugNotification type) async {
    if (!kDebugMode) return;
    await _channel.invokeMethod<void>('notify', {'type': type.name});
  }

  /// 只有自定义通知使用手工输入的标题和正文。
  static Future<void> custom(String title, String body) async {
    if (!kDebugMode) return;
    await _channel.invokeMethod<void>('notify', {
      'type': DebugNotification.custom.name,
      'title': title,
      'body': body,
    });
  }
}
