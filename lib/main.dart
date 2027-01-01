import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'app.dart';
import 'core/adaptive_card_radius_setting.dart';
import 'core/windows_webview.dart';
import 'core/auth/portal_http.dart';
import 'core/config/campus_config.dart';
import 'core/debug/debug_environment.dart';
import 'core/logging/app_log.dart';
import 'core/platform_capabilities.dart';
import 'core/predictive_back_setting.dart';
import 'core/privacy/privacy_consent.dart';
import 'core/theme_mode.dart';
import 'core/ui/system_bars.dart';
import 'mini_apps/campus_bus/campus_bus_fonts.dart';
import 'mini_apps/pu/pu_models.dart';
import 'mini_apps/pu/pu_store.dart';
import 'shell/profile/about/native_licenses.dart';

/// 首帧前并行预加载明暗设置、返回动效、隐私政策选择与系统栏全面屏配置。
/// 仅原生 Android 加载屏幕圆角自适应开关，各项独立限时放行。
@visibleForTesting
Future<void> preloadBeforeFirstFrame({
  Future<void> Function()? loadThemeMode,
  Future<void> Function()? loadPredictiveBack,
  Future<void> Function()? loadBackAnimationSpeed,
  Future<void> Function()? loadAdaptiveCardRadius,
  Future<void> Function()? loadPrivacyConsent,
  Future<void> Function()? initializeSystemBars,
  Duration timeout = const Duration(milliseconds: 300),
}) => Future.wait<void>([
  (loadThemeMode ?? AppThemeMode.instance.load)().timeout(
    timeout,
    onTimeout: () {},
  ),
  (loadPredictiveBack ?? AppPredictiveBack.instance.load)().timeout(
    timeout,
    onTimeout: () {},
  ),
  (loadBackAnimationSpeed ?? AppBackAnimationSpeed.instance.load)().timeout(
    timeout,
    onTimeout: () {},
  ),
  if (PlatformCapabilities.supportsAdaptiveCardRadius)
    (loadAdaptiveCardRadius ?? AppAdaptiveCardRadius.instance.load)().timeout(
      timeout,
      onTimeout: () {},
    ),
  (loadPrivacyConsent ?? PrivacyConsent.instance.load)().timeout(
    timeout,
    onTimeout: () {},
  ),
  (initializeSystemBars ?? AppSystemBars.initialize)().timeout(
    timeout,
    onTimeout: () {},
  ),
]);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  WindowsWebViewPlatform.register();
  portalEventLogger = (event, fields) =>
      AppLog.logger('core.auth.portal').debug(event, fields: fields);
  AppLog.installErrorHandlers();
  if (kDebugMode) {
    await DebugEnvironment.initialize();
    await DebugEnvironment.applyLocalIdentity(
      savePuSession: () => PuStore.saveSession(const PuSession('debug', '1')),
    );
  }
  registerNativeLicenses();
  CampusBusFonts.ensureLicensesRegistered();
  // 配置解码异常会让所有校内地址拼成非法 URL，开发期直接断言拦下。
  assert(kCampusRootDomain.isNotEmpty, '校园根域配置为空');
  // 首帧前并行读入手动选择的明暗与隐私政策选择：
  // 明暗避免先按系统主题绘制一帧再切换造成闪屏，隐私在首个自有服务请求前生效；
  // 系统栏在首帧前开启全面屏，并按系统版本决定导航栏是否透明；
  // 任一项读取异常缓慢时各自独立 300ms 超时放行、互不拖累，
  // 主题读到后仍会切换，隐私读取缓慢时按未选择处理（只发匿名元数据）。
  await preloadBeforeFirstFrame();
  runApp(const NuistApp());
  // 日志轮转和旧附件恢复不阻塞首帧；初始化前事件由日志出口按序暂存。
  unawaited(AppLog.initialize());
}
