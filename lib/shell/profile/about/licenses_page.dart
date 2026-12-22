import 'package:flutter/material.dart';

import '../../../core/app_info.dart';
import '../../../core/layout/windows_detail.dart';

part 'mobile/licenses_page.dart';
part 'windows/licenses_page.dart';

/// 开源许可页：列出 Flutter 自动收集的 Dart 依赖许可证，以及 [registerNativeLicenses]
/// 登记的原生组件。
abstract class _LicensesPageInput extends StatelessWidget {
  const _LicensesPageInput({super.key});
}
