import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// 只在入口判断插件能力，业务层继续使用同一份数据和会话。
abstract final class PlatformCapabilities {
  static bool get _windows =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  /// 当前是否运行在桌面端平台（目前为 Windows）。
  static bool get isDesktop => _windows;

  static bool get cameraScan => !_windows;

  /// 嵌套详情使用相同的参数调用平台构造函数，只创建选中平台的视图。
  static T view<T>({required T mobile, required T windows}) =>
      _windows ? windows : mobile;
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
