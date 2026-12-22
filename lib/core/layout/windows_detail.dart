import 'package:flutter/material.dart';

import '../colors.dart';

/// 宽屏 Windows 将原有摘要或筛选器移至右栏；窄窗与其他平台保留单列。
abstract final class WindowsDetail {
  static bool enabled(BuildContext context) =>
      MediaQuery.sizeOf(context).width >= 960 &&
      MediaQuery.textScalerOf(context).scale(14) <= 18;

  /// 阅读型详情页在超宽窗口内限制正文宽度，左右保留主题背景。
  static Widget reading(BuildContext context, Widget page) => ColoredBox(
    color: AppPalette.of(context).pageBg,
    child: Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1040),
        child: page,
      ),
    ),
  );

  /// 两栏分别滚动，右栏不接管主列表的滚动控制器。
  static Widget split(
    BuildContext context, {
    required Widget body,
    required Widget sidebar,
    bool available = true,
  }) {
    if (!available || !enabled(context)) return body;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1392),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(flex: 7, child: body),
            Expanded(
              flex: 4,
              child: SingleChildScrollView(
                primary: false,
                padding: const EdgeInsets.fromLTRB(0, 12, 16, 24),
                child: sidebar,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 小程序没有独立摘要组件时，按统一桌面样式展示指标。
  static Widget summary(BuildContext context, String title, Widget content) {
    final p = AppPalette.of(context);
    return Material(
      color: p.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: p.divider),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: p.titleText,
              ),
            ),
            const SizedBox(height: 14),
            content,
          ],
        ),
      ),
    );
  }
}
