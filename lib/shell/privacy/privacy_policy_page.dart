import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/colors.dart';
import '../../core/layout/windows_detail.dart';
import '../../core/logging/app_log.dart';
import '../update/update_markdown.dart';

part 'mobile/privacy_policy_page.dart';
part 'windows/privacy_policy_page.dart';

/// 隐私政策页：渲染随安装包打包的 `PRIVACY.md`，与仓库中的文件保持同一份。
abstract class _PrivacyPolicyPageInput extends StatefulWidget {
  const _PrivacyPolicyPageInput({super.key, this.loader});

  /// 测试可注入正文；默认读取打包的 `PRIVACY.md`。
  final Future<String> Function()? loader;

  /// 打包进安装包的隐私政策资源路径。
  static const assetPath = 'PRIVACY.md';
}

abstract class _PrivacyPolicyPageState<T extends _PrivacyPolicyPageInput>
    extends State<T> {
  static final _log = AppLog.logger('shell.privacy_policy');

  late Future<String> _text = _load();

  Future<String> _load() async {
    try {
      return await (widget.loader ??
          () => rootBundle.loadString(_PrivacyPolicyPageInput.assetPath))();
    } catch (error, stackTrace) {
      _log.warning('load_failed', error: error, stackTrace: stackTrace);
      rethrow;
    }
  }
}
