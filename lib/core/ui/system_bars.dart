import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../colors.dart';
import '../logging/app_log.dart';

/// 状态栏与导航栏的全面屏（edge-to-edge）配置。
///
/// 样式对齐 Android 15 的系统默认值：状态栏透明；导航栏透明并开启系统对比度保护，
/// 手势导航的小白条完全透明，三键导航由系统自动加半透明底。
/// Flutter 的 [SystemUiMode.edgeToEdge] 只在 Android 10（API 29）及以上生效，
/// Android 8–9 内容不延伸到导航栏下，导航栏改用页面底部的实心底色。
abstract final class AppSystemBars {
  static const _channel = MethodChannel('nuist/system_bars');
  static final _log = AppLog.logger('core.system_bars');

  /// Flutter 全面屏模式生效的最低 Android 版本。
  static const edgeToEdgeMinSdk = 29;

  static int? _androidSdk;

  /// 当前系统是否让内容延伸到导航栏下。版本未知时按支持处理。
  static bool get edgeToEdge {
    final sdk = _androidSdk;
    return sdk == null || sdk >= edgeToEdgeMinSdk;
  }

  /// 首帧前调用一次：读取 Android 版本并开启全面屏。
  ///
  /// 原生版本读取失败时按支持全面屏处理，不阻断启动。
  static Future<void> initialize() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      _androidSdk = await _channel.invokeMethod<int>('androidSdk');
    } catch (error) {
      // widget 测试没有平台通道，退化成按支持全面屏处理。
      _log.warning('sdk.unavailable', errorKind: AppLog.errorKindFor(error));
    }
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }

  /// 按顶部和底部背景的明暗生成系统栏样式。
  ///
  /// [topBrightness] 和 [bottomBrightness] 是状态栏、导航栏后面内容的明暗，
  /// 深色背景配浅色图标。[bottomColor] 只在不支持全面屏时用作导航栏实心底色；
  /// [edgeToEdge] 缺省取当前系统的支持情况。
  static SystemUiOverlayStyle overlayStyle({
    required Brightness topBrightness,
    required Brightness bottomBrightness,
    required Color bottomColor,
    bool? edgeToEdge,
  }) {
    final immersive = edgeToEdge ?? AppSystemBars.edgeToEdge;
    return SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarBrightness: topBrightness,
      statusBarIconBrightness: _iconBrightness(topBrightness),
      systemStatusBarContrastEnforced: false,
      systemNavigationBarColor: immersive
          ? Colors.transparent
          : bottomColor.withValues(alpha: 1),
      systemNavigationBarDividerColor: Colors.transparent,
      systemNavigationBarIconBrightness: _iconBrightness(bottomBrightness),
      systemNavigationBarContrastEnforced: true,
    );
  }

  /// 应用默认样式：系统栏后面是当前主题的页面底色。
  ///
  /// 明暗取自当前 [Theme]，用户在设置里手动选择的浅色或深色同样生效。
  static SystemUiOverlayStyle of(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return overlayStyle(
      topBrightness: brightness,
      bottomBrightness: brightness,
      bottomColor: AppPalette.of(context).pageBg,
    );
  }

  static Brightness _iconBrightness(Brightness background) =>
      background == Brightness.dark ? Brightness.light : Brightness.dark;
}
