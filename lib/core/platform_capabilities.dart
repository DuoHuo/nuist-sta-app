import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// 只在入口判断插件能力，业务层继续使用同一份数据和会话。
abstract final class PlatformCapabilities {
  static bool get _windows =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  /// 当前是否运行在桌面端平台（目前为 Windows）。
  static bool get isDesktop => _windows;

  /// 当前平台是否支持屏幕圆角自适应（仅原生 Android）。
  static bool get supportsAdaptiveCardRadius =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static bool get cameraScan => !_windows;
}

/// 保留原导航栈和返回入口，避免创建没有平台实现的原生视图。
class MobileOnlyPage extends StatelessWidget {
  const MobileOnlyPage(this.label, {super.key});
  final String label;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(label)),
    body: const Center(
      child: Padding(
        padding: EdgeInsets.all(24),
        child: Text('Windows 版暂不支持此功能，请在手机端使用。'),
      ),
    ),
  );
}
